#cython: language=c++
#cython: language_level=3

from windows cimport *
from mmu cimport *
from nes cimport NES
#from apu_i8l cimport *
# 4018 帧标记回调（模块级全局，见 apu_i8l.pxd 声明）
cdef object frame_tick_sink = None

# 跨模块注入入口：cdef 函数经 cimport 共享同一函数符号，能真正改写
# 本模块内的 frame_tick_sink；直接赋值 cdef object 只会改调用方自己的副本。
cdef void SetFrameTickSink(object sink) except *:
    global frame_tick_sink
    frame_tick_sink = sink

'Dummy'
cdef float APU_CLOCK = 1789772.5
cdef sample_rate = 22050
cdef int nRate = 22050
cdef int cycle_rate = <int>((APU_CLOCK)/nRate) #<< 16


'Lookup table used by nester.'
#fillArray vlengths, half frame
#vbl_lengths = [ 5, 127,  10,   1,  19,   2,  40,  3, 80,   4,  30,   5,   7,   6,  13,  7, 6,   8,  12,   9,  24,  10,  48, 11, 96,  12,  36,  13,   8,  14,  16, 15]


cdef class APU_INTERNAL():
    def __init__(self,nes):
        #self.MMU = nes.MMU
        self.nes = nes
        
        memset(&ch0,0,sizeof(ch0))
        memset(&ch1,0,sizeof(ch1))

        self.FrameIRQ = 0xC0
        self.FrameCycle = 0
        self.FrameIRQoccur = 0
        self.FrameCount = 0
        self.FrameType  = 0
        
        self.sync_reg4015 = 0
        self.Sound = &CPUREG[0]
        
    cdef void update(self, INT data):
        self.UpdateRect(&ch0,data)
        self.UpdateRect(&ch1,data)
        self.UpdateTriangle(data)
        self.UpdateNoise(data)
        #self.UpdateDMC()

    cdef void SyncUpdate(self, INT data):
        self.SyncUpdateRect(&ch0, data)
        self.SyncUpdateRect(&ch1, data)
        self.SyncUpdateTriangle()
        self.SyncUpdateNoise()

        #self.SyncUpdateDPCM()
    cdef inline INT SoundCtrl(self, INT no):
        return CPUREG[0x15] & (1 << no)
    
    #cdef inline INT reg4015(self, INT no):
    #    return CPUREG[0x15] & (1 << no)

    cdef void SyncWrite4017(self, BYTE value):
        self.FrameCycle = 0
        self.FrameIRQ = value
        self.FrameIRQoccur = 0
        #ClrIRQ( IRQ_FRAMEIRQ )
        self.FrameType = 1 if (value & 0x80) else 0

        self.FrameCount = 0
        if (value & 0x80):
            #print('SyncWrite4017:',value)
            self.UpdateFrame()
        self.FrameCount = 1
        self.FrameCycle = 14915
    
    cdef void Write4017(self, BYTE value):
        if (value & 0x80):
            self.update(value)
        
    cdef void Sync(self, long cycles):
        # print('Sync:',cycles)  # 调试打印：每次 APU 同步时钟都会触发，运行时刷屏，已注释
        self.FrameCycle -= cycles * 2
        if( self.FrameCycle <= 0 ):
            self.FrameCycle += 14915
            self.UpdateFrame()

        self.SyncUpdateDPCM( cycles )
            
    cdef void UpdateFrame(self):
        if not self.FrameCount:
            if( not (self.FrameIRQ & 0xC0) and True):#nes->GetFrameIRQmode() ):
                self.FrameIRQoccur = 0xFF
        
        if self.FrameCount == 3:
            if self.FrameIRQ & 0x80:
                self.FrameCycle += 14915
                
        # [4018 帧标记] 原始设计：帧周期到时不直接运算 real 状态，而是把
        # $4018 伪寄存器(值为 FrameCount)写入缓冲清单，等 render 时随寄存器
        # 写入一起按时间戳回放、统一运算，保证 sweep/length/envelope 与
        # $4002/$4003 等写入在同一时间轴上，不被后续回放覆盖。
        # frame_tick_sink 由上层 apu.APU 注入；无注入时回退到直接 update 以兼容。
        if frame_tick_sink is not None:
            frame_tick_sink(self.FrameCount)
        else:
            self.update(self.FrameCount)
        #print('4018',hex(self.FrameCount))
            
        self.FrameCount = (self.FrameCount + 1) & 3

    cdef void Reset(self):
        memset(&ch0, 0, sizeof(RECTANGLE))
        ch0.no = 0
        memset(&ch1, 0, sizeof(RECTANGLE))
        ch1.no = 1
        #reset sweep_inc
        self.Write(0x4001, 0x08)
        self.Write(0x4005, 0x08)
        #// Sweep complement
        ch0.complement = 0x00
        ch1.complement = 0xFF
        memset(&ch2, 0, sizeof(TRIANGLE))
        memset(&ch3, 0, sizeof(NOISE))
        ch3.shift_reg = 0x4000
        memset(&ch4, 0, sizeof(DPCM))
        #print(ch3)

        
    cdef INT process(self,INT no):
        #cdef double output
        if no == 0:
            return self.RenderRectangle2(&ch0)
        elif no == 1:
            return  self.RenderRectangle2(&ch1)
        elif no == 2:
            return self.RenderTriangle()
        elif no == 3:
            return self.RenderNoise()
        elif no == 4:
            return self.RenderDMC()

    cdef BYTE SyncRead(self, WORD address):
        cdef BYTE data = address>>8
        if address == 0x4015:
            data = 0
            if( ch0.sync_enable and ch0.sync_len_count > 0 ): data |= (1<<0)
            if( ch1.sync_enable and ch1.sync_len_count > 0 ): data |= (1<<1)
            if( ch2.sync_enable and ch2.sync_len_count > 0 ): data |= (1<<2)
            if( ch3.sync_enable and ch3.sync_len_count > 0 ): data |= (1<<3)
            if( ch4.sync_enable and ch4.sync_dmalength ):     data |= (1<<4)
            if( self.FrameIRQoccur ) :                        data |= (1<<6)
            if( ch4.sync_irq_enable ) :                       data |= (1<<7)
            self.FrameIRQoccur = 0
        if address == 0x4017:
            if( self.FrameIRQoccur ):
                data = 0
            else:
                data |= (1<<6)
        return data

    cdef void SyncWrite(self, WORD address, BYTE value):
        if 0x4000 <= address <= 0x4007:
            self.SyncWriteRectangle(0 if address<0x4004 else 1, address, value)
        elif 0x4008 <= address <= 0x400B:
            self.SyncWriteTriangle(address, value )
        elif 0x400C <= address <= 0x400F:
            self.SyncWriteNoise(address, value)
        elif 0x4010 <= address <= 0x4013:
            self.SyncWriteDMC(address, value)
        elif address == 0x4015:
            self.sync_reg4015 = value
            if not(value&(1<<0)):
                ch0.sync_enable    = 0
                ch0.sync_len_count = 0

            if not(value&(1<<1)):
                ch1.sync_enable    = 0
                ch1.sync_len_count = 0
       
            if not(value&(1<<2)):
                ch2.sync_enable    = 0
                ch2.sync_len_count = 0
                ch2.sync_lin_count = 0
                ch2.sync_counter_start = 0
    
            if not(value&(1<<3)):
                ch3.sync_enable    = 0
                ch3.sync_len_count = 0
            
            if not(value&(1<<4)):
                ch4.sync_enable    = 0
                ch4.sync_dmalength = 0
                ch4.sync_irq_enable = 0
            else:
                ch4.sync_enable = 0xFF
                if( not ch4.sync_dmalength ):
                    #ch4.address   = ch4.cache_addr
                    ch4.sync_dmalength = ch4.sync_cache_dmalength
                    ch4.sync_cycles  = 0
        elif address == 0x4017:
            self.SyncWrite4017( value )
        #elif address == 0x4018:
        #    self.SyncUpdate(value)
            
    
    cdef void Write(self, WORD addr, BYTE value):
        #if addr>=0x4000:
            #print(addr, value)
        if 0x4000 <= addr <= 0x4007:
            self.WriteRectangle(0 if addr<0x4004 else 1, addr, value)
            
        elif 0x4008 <= addr <= 0x400B:
            self.WriteTriangle(addr, value )

        elif 0x400C <= addr <= 0x400F:
            self.WriteNoise(addr, value)
        
        elif 0x4010 <= addr <= 0x4013:
            self.WriteDMC(addr, value)
            
        elif addr == 0x4015:
            self.reg4015 = value
            #CPUREG[0x15] = value
            if not(value&(1<<0)):
                ch0.enable    = 0
                ch0.len_count = 0

            if not(value&(1<<1)):
                ch1.enable    = 0
                ch1.len_count = 0
       
            if not(value&(1<<2)):
                ch2.enable    = 0
                ch2.len_count = 0
                ch2.lin_count = 0
                ch2.counter_start = 0
    
            if not(value&(1<<3)):
                ch3.enable    = 0
                ch3.len_count = 0
            
            if not(value&(1<<4)):
                ch4.enable    = 0
                ch4.dmalength = 0
            else:
                ch4.enable = 0xFF
                if( not ch4.dmalength ):
                    ch4.address   = ch4.cache_addr
                    ch4.dmalength = ch4.cache_dmalength
                    ch4.phaseacc  = 0
        elif addr == 0x4017:
            self.Write4017( value )
            #if value & 0x80:
            #print('4017',hex(value))
            #self.update()
        elif addr == 0x4018:
            self.update(value)

    cdef void SyncWriteRectangle(self, INT no, WORD address, BYTE data):
        cdef RECTANGLE* ch = &ch1 if no else &ch0
        cdef WORD addr = address&3
        ch.sync_reg[addr] = data
        if addr == 0:
            ch.sync_holdnote     = data & 0x20
        elif addr == 1:
            pass
        elif addr == 2:
            pass
        elif addr == 3:
            ch.sync_len_count = vbl_lengths[data >> 3] * 2
            if(self.sync_reg4015&(1<<no) ):
                ch.sync_enable    = 0xFF

        
    cdef void WriteRectangle(self, INT no, WORD address, BYTE data):
        cdef RECTANGLE* ch = &ch1 if no else &ch0
        cdef WORD addr = address&3
        ch.reg[addr] = data
        if addr == 0:
            ch.holdnote     = data & 0x20
            ch.env_fixed    = data & 0x10
            ch.volume       = data & 0x0F# if ch.env_fixed else 8
            ch.env_decay    = (data & 0x0F) +1
            ch.duty         = duty_lut[data>>6]
        if addr == 1:
            ch.swp_on = data & 0x80
            ch.swp_inc = data & 0x08
            ch.swp_shift = data & 0x07
            ch.swp_decay = ((data>>4)&0x07)+1
            ch.freqlimit = freq_limit[data & 0x07]
            ch.swp_reload = 1
        if addr == 2:
            #ch.freq = (ch.freq&0xFF00) + data
            ch.freq = (ch.freq& ~0xFF) | data
        if addr == 3:
            ch.freq = ((data&0x7) << 8) | (ch.freq&0xFF)#
            ch.len_count = vbl_lengths[data >> 3] * 2
            ch.env_vol   = 0x0F
            ch.env_count = ch.env_decay+1
            ch.adder     = 0

            if(self.reg4015&(1<<no) ):
                ch.enable    = 0xFF
        ChannelWrite[no] = 0
        
    cdef void WriteRect(self, INT no):
        cdef RECTANGLE* ch = &ch1 if no else &ch0
        cdef int offset = no * 4
        cdef BYTE* ptr_SoundWrite = &self.nes.MMU.SoundWrite[offset]
        cdef BYTE* ptr_ChannelWrite = &self.nes.MMU.ChannelWrite[0]
        if SoundWrite[0 + offset] or ChannelWrite[no]:
            SoundWrite[0 + offset] = 0
            ch.reg[0] = self.Sound[0 + offset]
            'addr 0'
            ch.holdnote     = ch.reg[0] & 0x20
            ch.env_fixed    = ch.reg[0] & 0x10
            ch.volume       = ch.reg[0] & 0x0F# if ch.env_fixed else 8
            ch.env_decay    = (ch.reg[0] & 0x0F) +1
            ch.duty         = duty_lut[ch.reg[0]>>6]

        if SoundWrite[1+ offset] or ChannelWrite[no]:
            SoundWrite[1+ offset] = 0
            ch.reg[1] = self.Sound[1 + offset]
            'addr 1'
            ch.swp_on = ch.reg[1] & 0x80
            ch.swp_inc = ch.reg[1] & 0x08
            ch.swp_shift = ch.reg[1] & 0x07
            ch.swp_decay = ((ch.reg[1]>>4)&0x07)+1
            ch.freqlimit = freq_limit[ch.reg[1] & 0x07]
            ch.swp_reload = 1
            
        if SoundWrite[2+ offset] or ChannelWrite[no]:
            SoundWrite[2+ offset] = 0
            ch.reg[2] = self.Sound[2 + offset]
            'addr 2'
            #ch.freq = ((ch.reg[3]&0x7) << 8) | ch.reg[2]
            #print(ch.freq,ch.reg[2])
            #ch.freq = (ch.freq&0xFF00) + ch.reg[2]
            ch.freq = ((ch.freq>>8)<<8) + ch.reg[2]

        if SoundWrite[3+ offset] or ChannelWrite[no]:
            SoundWrite[3+ offset] = 0
            ch.reg[3] = self.Sound[3 + offset]
            'addr 3'
            #ch.freq = ((ch.reg[3]&0x7) << 8) + ch.reg[2]#(ch.freq&0xFF)# + 1
            ch.freq = ((ch.reg[3]&0x7) << 8) | (ch.freq&0xFF)#
            ch.len_count = vbl_lengths[ch.reg[3] >> 3] * 2
            ch.env_vol   = 0x0F
            ch.env_count = ch.env_decay+1
            ch.adder     = 0
            
        #if self.MMU.ChannelWrite[no]:
            
            if(self.SoundCtrl(no) ):
                ch.enable    = 0xFF
            
            #self.ChannelUpdate[no] = 1
        
        ChannelWrite[no] = 0

    cdef void SyncUpdateRect(self, RECTANGLE* ch, INT data):
        if (not ch.sync_enable) or ch.sync_len_count <=0:
            return
        if not (data & 1):
            if ch.sync_len_count and (not ch.sync_holdnote):
                if (ch.sync_len_count):
                    ch.sync_len_count -= 1
                
    cdef void UpdateRect(self, RECTANGLE* ch, INT data):
        #cdef RECTANGLE* ch = &ch1 if no else &ch0
        if (not ch.enable) or ch.len_count <=0:
            return

        if not (data & 1):
            if ch.len_count and (not ch.holdnote):
                if (ch.len_count):
                    ch.len_count -= 1

            #The sweep unit continuously calculates each pulse channel's target period
            if ch.swp_on and ch.swp_shift:
                # writing $4001/$4005 sets the reload flag; the write itself has
                # no immediate effect. On the next half-frame the divider is
                # merely reloaded; the sweep is applied only after it counts down.
                if ch.swp_reload:
                    ch.swp_count = ch.swp_decay
                    ch.swp_reload = 0
                elif ch.swp_count:
                    ch.swp_count -= 1
                    if ch.swp_count == 0:
                        ch.swp_count = ch.swp_decay#(ch.swp_decay + 1)//2 #The divider's period is P + 1 half-frames 
                        #self.ChannelUpdate[no] = 1
                        if ch.swp_inc:
                            if ch.complement:
                                ch.freq -= (ch.freq >> ch.swp_shift) #CH 1
                            else:
                                ch.freq += ~(ch.freq >> ch.swp_shift)#CH 0
                        else:
                            ch.freq += (ch.freq >> ch.swp_shift)
                            #if ch.freq > ch.freqlimit:
                            #    self.ChannelUpdate[ch.no] = 0

        if( ch.env_count ):
            ch.env_count -= 1
        if ch.env_count == 0:
            ch.env_count = ch.env_decay

            if ch.holdnote:
                ch.env_vol = (ch.env_vol-1)&0x0F
            elif ch.env_vol:
                ch.env_count -= 1
        if not ch.env_fixed:
            ch.nowvolume = ch.env_vol
            

        #self.ChannelPluse[no] = self.ChannelUpdate[no]

    cdef INT RenderRectangle(self, RECTANGLE* ch):
        #cdef RECTANGLE* ch = &ch1 if no else &ch0
        if (not ch.enable) or ch.len_count <=0:
            return 0
        if ch.freq < 8 or ((not ch.swp_inc) and ch.freq > ch.freqlimit):
        #if ch.freq < 8 or ch.freq > 0x7FF:
            return 0
        if( ch.env_fixed ):ch.nowvolume = ch.volume

        cdef INT volume = ch.nowvolume 
        
        ch.phaseacc -= (cycle_rate)
        if ch.phaseacc >= 0:
            return volume if (ch.adder < ch.duty) else 0

        cdef INT freq = ch.freq + 1
        if freq > (cycle_rate):
            ch.phaseacc += freq 
            ch.adder += 1
            ch.adder &= 0xF
            return volume if (ch.adder < ch.duty) else -volume
            
        cdef INT num_times = 0
        cdef INT total = 0
        while( ch.phaseacc < 0):
            ch.phaseacc += freq 
            ch.adder += 1
            ch.adder &= 0xF
            total += volume if (ch.adder < ch.duty) else -volume
            num_times += 1
        
        return <INT>(total/num_times)
        
    cdef INT RenderRectangle2(self, RECTANGLE* ch):
        if (not ch.enable) or ch.len_count <=0:
            return 0
        if ch.freq < 8 or ((not ch.swp_inc) and ch.freq > ch.freqlimit):
            return 0
        if( ch.env_fixed ):ch.nowvolume = ch.volume
        
        cdef INT volume = ch.nowvolume

        cdef double total = 0.0
        cdef INT sample_weight = ch.phaseacc
        if( sample_weight > cycle_rate ):
            sample_weight = cycle_rate

        total = sample_weight if (ch.adder < ch.duty) else -sample_weight
        #freq = (ch.freq + 1)<<16 
        cdef INT freq = ch.freq + 1
        ch.phaseacc -= cycle_rate
        while( ch.phaseacc < 0 ):
            ch.phaseacc += freq
            ch.adder = (ch.adder+1)&0x0F

            sample_weight = freq
            if( ch.phaseacc > 0 ):
                sample_weight -= ch.phaseacc

            total += sample_weight if (ch.adder < ch.duty) else -sample_weight

        return <int>floor(volume * total/cycle_rate + 0.5)

    cdef void SyncWriteTriangle(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch2.sync_reg[addr] = data
        if addr == 0:
            ch2.sync_holdnote     = data & 0x80
        #elif addr == 1:    
        #elif addr == 2:
        elif addr == 3:
            ch2.sync_len_count = vbl_lengths[data >> 3] * 2
            ch2.sync_counter_start = 0x80
            
            if(self.sync_reg4015&(1<<2) ):
                ch2.sync_enable    = 0xFF
                
    cdef void WriteTriangle(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch2.reg[addr] = data
        if addr == 0:
            ch2.holdnote     = data & 0x80
           
        #elif addr == 1:    
            
        elif addr == 2:
            ch2.freq = ((ch2.reg[3]&0x7) << 8) + data + 1
            
        elif addr == 3:
            ch2.freq = ((data&0x7) << 8) + ch2.reg[2] + 1
            ch2.len_count = vbl_lengths[data >> 3] * 2
            ch2.counter_start = 0x80
            
            if(self.reg4015&(1<<2) ):
                ch2.enable    = 0xFF

    cdef void SyncUpdateTriangle(self):
        if not ch2.sync_enable:
            return
        if not ch2.sync_holdnote:
            if ch2.sync_len_count:
                ch2.sync_len_count -= 1
            
        if ch2.sync_counter_start:
            ch2.sync_lin_count = ch2.sync_reg[0] & 0x7F
        elif ch2.sync_lin_count:
            ch2.sync_lin_count -= 1
            
        if (not ch2.sync_holdnote) and ch2.sync_lin_count:
            ch2.sync_counter_start = 0
            
    cdef void UpdateTriangle(self, INT data):
        if not ch2.enable:
            return
        if (not (data & 1)) and (not ch2.holdnote):
            if ch2.len_count:
                ch2.len_count -= 1
            
        if ch2.counter_start:
            ch2.lin_count = ch2.reg[0] & 0x7F
        elif ch2.lin_count:
            ch2.lin_count -= 1
            
        if (not ch2.holdnote) and ch2.lin_count:
            ch2.counter_start = 0

    cdef INT RenderTriangle(self):
        cdef INT vol
        vol = 256 - <INT>((ch4.reg[1]&0x01)+ch4.dpcm_value*2)
        
        if (not ch2.enable) or (ch2.len_count <= 0) or (ch2.lin_count <= 0):
            return <INT>(ch2.nowvolume*vol/256)
        if (ch2.freq < 8):
            return <INT>(ch2.nowvolume*vol/256)
        
        ch2.phaseacc -= cycle_rate
        if ch2.phaseacc >= 0:
            return <INT>(ch2.nowvolume*vol/256)
        
        #freq = ch2.freq #+ 1
        if ch2.freq > cycle_rate:
            ch2.phaseacc += ch2.freq 
            if( ch2.adder < 0x10 ):
                #ch2.nowvolume = (ch2.adder^0x0F)
                ch2.nowvolume = (ch2.adder&0x0F)
            else:
                #ch2.nowvolume = (ch2.adder&0x0F)
                ch2.nowvolume = (0x0F-(ch2.adder&0x0F))
            ch2.adder += 1
            ch2.adder &= 0x1F
            return <INT>(ch2.nowvolume*vol/256)
        
        cdef INT num_times = 0
        cdef INT total = 0
        while( ch2.phaseacc < 0):
            ch2.phaseacc += ch2.freq 
            if( ch2.adder < 0x10 ):
                #ch2.nowvolume = (ch2.adder^0x0F)
                ch2.nowvolume = (ch2.adder&0x0F)
            else:
                #ch2.nowvolume = (ch2.adder&0x0F)
                ch2.nowvolume = (0x0F-(ch2.adder&0x0F))
            ch2.adder += 1
            ch2.adder &= 0x1F
            total += ch2.nowvolume
            num_times += 1
        
        return <INT>((total/num_times)*vol/256)

    cdef void SyncWriteNoise(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch3.sync_reg[addr] = data
        if addr == 0:
            ch3.sync_holdnote    = data&0x20
        elif addr == 2:
            pass
        elif  addr == 3:
            ch3.sync_len_count = vbl_lengths[data >> 3] * 2
            
            if(self.sync_reg4015&(1<<3) ):
                ch3.sync_enable    = 0xFF
                
    cdef void WriteNoise(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch3.reg[addr] = data
        if addr == 0:
            ch3.holdnote    = data&0x20
            ch3.volume      = data&0x0F
            ch3.env_fixed   = data&0x10
            ch3.env_decay   = (data&0x0F)+1
            
        elif addr == 2:
            ch3.freq = noise_freq[data & 0xF]
            ch3.xor_tap = 0x40 if data&0x80 else 0x02
            
        elif  addr == 3:
            ch3.len_count = vbl_lengths[data >> 3] * 2
            ch3.env_vol = 0xF
            ch3.env_count = ch3.env_decay+1
            
            if(self.reg4015&(1<<3) ):
                ch3.enable    = 0xFF
            
    cdef void SyncUpdateNoise(self):
        if (not ch3.sync_enable) or ch3.sync_len_count <= 0:
            return
        if not ch3.sync_holdnote:
            if ch3.sync_len_count:
                ch3.sync_len_count -= 1
                
    cdef void UpdateNoise(self, INT data):
        if (not ch3.enable) or ch3.len_count <= 0:
            return
        if not ch3.holdnote:
            if ( not (data & 1)) and ch3.len_count:
                ch3.len_count -= 1
        if ch3.env_count:
            ch3.env_count -= 1
        if ch3.env_count == 0:
            ch3.env_count = ch3.env_decay
            # [ENVELOPE FIX] 标准 2A03: divider 到 0 时无条件衰减 env_vol；
            # bit5 是 length halt，仅当 env_vol 已到 0 且 loop(bit5) 时重载 15。
            # 原逻辑把 env_vol-- 放进 if holdnote 分支，导致 $400C=0(holdnote=0)
            # 时 env_vol 永不衰减，噪声卡在满幅——ROM#30 开场多余噪声的根因。
            if ch3.env_vol:
                ch3.env_vol = (ch3.env_vol-1)&0x0F
            elif ch3.holdnote:
                ch3.env_vol = 0x0F
        if not ch3.env_fixed: 
            ch3.nowvolume = ch3.env_vol

    cdef INT NoiseShiftreg(self):
        cdef INT bit0 = ch3.shift_reg & 1
        cdef INT bit14
        if( ch3.shift_reg & ch3.xor_tap ):
            bit14 = bit0^1
        else:
            bit14 = bit0^0
        ch3.shift_reg >>= 1
        ch3.shift_reg |= (bit14<<14)
        return bit0^1

    cdef INT RenderNoise(self):
        if (not ch3.enable) or ch3.len_count <= 0:
            return 0
        if ch3.env_fixed: 
            ch3.nowvolume = ch3.volume
        cdef WORD vol
        vol = 256 - <INT>((ch4.reg[1]&0x01) + ch4.dpcm_value * 2)
        # [死循环修复] 噪声通道被 $400F 使能(len_count>0)但 $400E 尚未回放时，
        # ch3.freq 仍为 0（模块级全局初值）。此时 while(phaseacc<0) +=0 会永久死循环。
        # 矩形/三角通道已有 freq<8 守卫，噪声通道原先遗漏，此处补上。
        # freq<=0 时静音返回并清零相位，待 $400E 生效后自然恢复。
        if ch3.freq <= 0:
            ch3.phaseacc = 0
            return 0
        ch3.phaseacc -= cycle_rate
        if( ch3.phaseacc >= 0 ):
            return  ch3.output
        if( ch3.freq > cycle_rate ):
            ch3.phaseacc += ch3.freq
            ch3.output = ch3.nowvolume if( self.NoiseShiftreg()) else -ch3.nowvolume
            return  <INT>(ch3.output*vol/256)

        cdef INT num_times = 0
        cdef INT total = 0
        while( ch3.phaseacc < 0 ):
            ch3.phaseacc += ch3.freq
            ch3.output = ch3.nowvolume if( self.NoiseShiftreg()) else -ch3.nowvolume
            total += ch3.output
            num_times += 1

        return  <INT>((total/num_times)*vol/256)

    cdef void WriteDMC(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch4.reg[addr] = data
        if addr == 0:
            ch4.freq = dpcm_cycles[(data & 0xF)] #<< 1
            ch4.looping = data&0x40

        elif addr == 1:
            ch4.dpcm_value = (data&0x7F)#>>1

        elif addr == 2:
            'Sample address = %11AAAAAA.AA000000 = $C000 + (A * 64)'
            ch4.cache_addr = 0xC000+(data<<6)

        elif addr == 3:
            'Sample length = %LLLL.LLLL0001 = (L * 16) + 1 bytes'
            ch4.cache_dmalength = ((data<<4)+1)#<<3

    cdef void SyncWriteDMC(self, WORD address, BYTE data):
        cdef unsigned short addr = address&3
        ch4.reg[addr] = data
        if addr == 0:
            ch4.sync_cache_cycles = dpcm_cycles[(data & 0xF)] #<< 1
            ch4.sync_looping = data&0x40
            ch4.sync_irq_gen      = data&0x80
            if( not ch4.sync_irq_gen ):
                ch4.sync_irq_enable = 0
        elif addr == 1:
            pass
        elif addr == 2:
            pass
        elif addr == 3:
            ch4.sync_cache_dmalength = ((data<<4)+1)#<<3  
            
    cdef void SyncUpdateDPCM(self,long cycles):
        if( ch4.sync_enable ):
            ch4.sync_cycles -= cycles
            while( ch4.sync_cycles < 0 ):
                ch4.sync_cycles += ch4.sync_cache_cycles
                if( ch4.sync_dmalength ):
                    ch4.sync_dmalength -= 1
                    if( ch4.sync_dmalength < 2 ) :
                        if( ch4.sync_looping ):
                            ch4.sync_dmalength = ch4.sync_cache_dmalength
                        else:
                            ch4.sync_dmalength = 0

                            if( ch4.sync_irq_gen ):
                                ch4.sync_irq_enable = 0xFF
                                
    cdef INT RenderDMC(self):
        if ch4.dmalength:
            ch4.phaseacc -= cycle_rate

            #if ch4.phaseacc >= 0:
            #    pass

            #if ch4.freq > cycle_rate:
                #ch4.phaseacc += ch4.freq
            
            while ch4.phaseacc < 0:
                ch4.phaseacc += ch4.freq
                if( not (ch4.dmalength&7) ):
                    ch4.cur_byte = self.nes.Read( ch4.address )
                    if( 0xFFFF == ch4.address ):
                        ch4.address = 0x8000
                    else:
                        ch4.address += 1
                ch4.dmalength -= 1
                if ch4.dmalength == 0:
                    if ch4.looping:
                        ch4.address = ch4.cache_addr
                        ch4.dmalength = ch4.cache_dmalength
                    else:
                        ch4.enable = 0
                        break

                if( ch4.cur_byte&(1<<((ch4.dmalength&7)^7)) ):
                    if ( ch4.dpcm_value < 0x7E ):
                        ch4.dpcm_value += 2
                else:
                    if ( ch4.dpcm_value >1 ):
                        ch4.dpcm_value -= 2
                        
        #ch4.dpcm_output_real = ch4.dpcm_value#int((ch4.reg[1]&0x01)+ch4.dpcm_value)#-0x40
        ch4.dpcm_output_real = <INT>((ch4.reg[1]&0x01)+ch4.dpcm_value)#-0x40
        if( abs(ch4.dpcm_output_real-ch4.dpcm_output_fake) <= 8 ):
            ch4.dpcm_output_fake = ch4.dpcm_output_real
            ch4.output = <INT>ch4.dpcm_output_real
        else:
            if( ch4.dpcm_output_real > ch4.dpcm_output_fake ):
                ch4.dpcm_output_fake += 8
            else:
                ch4.dpcm_output_fake -= 8
            ch4.output = <INT>ch4.dpcm_output_fake
            
        #return  int((ch4.reg[1]&0x01)+ch4.dpcm_value*2)
        return  ch4.output
