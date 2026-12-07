#cython: language=c++
#cython: language_level=3

from windows cimport *
from mmu cimport *
from nes cimport NES
#from apu_i8l cimport *
'Dummy'
cdef float APU_CLOCK = 1789772.5
cdef sample_rate = 22050
cdef int nRate = 22050
# 每个采样点对应的 CPU 周期数（约 81）。原来乘了 65536，得到 ~5319479，
# 而 ch.freq 是 1..4096 的原始分频值，导致 RectangleRender/SawtoothRender
# 的 while(phaseacc<0) 每采样要跑上千次 → 开声音后帧率掉到 13~20 FPS。
# 与 apu_i8l.pyx 的 cycle_rate = APU_CLOCK/nRate 保持一致。
cdef int cycle_rate_VRC6 = <INT>(APU_CLOCK/22050.0)




cdef class APU_VRC6():
    def __init__(self,nes):
        #self.MMU = nes.MMU
        self.nes = nes
        
        
    cdef void Reset(self, float fClock, INT nRate):

        self.address = 0
        self.addrinc = 1
        self.channel_use = 8
        
            
    cdef void Setup(self, float fClock, INT nRate):
        pass
    
    cdef void Write(self, WORD addr, BYTE data):
        cdef INT no
        cdef DWORD tonelen
        if addr == 0x9000:
            ch0_VRC6.reg[0] = data
            ch0_VRC6.gate = data&0x80
            ch0_VRC6.volume = data&0x0F
            ch0_VRC6.duty_pos = (data>>4)&0x07
        elif addr == 0x9001:
            ch0_VRC6.reg[1] = data
            ch0_VRC6.freq = (((ch0_VRC6.reg[2]&0x0F)<<8)|data)+1
        elif addr == 0x9002:
            ch0_VRC6.reg[2] = data
            ch0_VRC6.enable = data&0x80
            ch0_VRC6.freq = (((data&0x0F)<<8)|ch0_VRC6.reg[1])+1
        elif addr == 0xA000:
            ch1_VRC6.reg[0] = data
            ch1_VRC6.gate = data&0x80
            ch1_VRC6.volume = data&0x0F
            ch1_VRC6.duty_pos = (data>>4)&0x07
        elif addr == 0xA001:
            ch1_VRC6.reg[1] = data
            ch1_VRC6.freq = (((ch1_VRC6.reg[2]&0x0F)<<8)|data)+1
        elif addr == 0xA002:
            ch1_VRC6.reg[2] = data
            ch1_VRC6.enable = data&0x80
            ch1_VRC6.freq = (((data&0x0F)<<8)|ch1_VRC6.reg[1])+1
        elif addr == 0xB000:
            ch2_VRC6.reg[0] = data
            ch2_VRC6.phaseaccum = data&0x3F
            
        elif addr == 0xB001:
            ch2_VRC6.reg[1] = data
            ch2_VRC6.freq = (((ch2_VRC6.reg[2]&0x0F)<<8)|data)+1
        elif addr == 0xB002:
            ch2_VRC6.reg[2] = data
            ch2_VRC6.enable = data&0x80
            ch2_VRC6.freq = (((data&0x0F)<<8)|ch1_VRC6.reg[1])+1
                
    cdef void Read(self,WORD addr):
        pass
    
    cdef INT process(self,INT channel):
        if channel == 0:
            return RectangleRender( &ch0_VRC6 )
        elif channel == 1:
            return RectangleRender( &ch1_VRC6 )
        elif channel == 2:
            return SawtoothRender( &ch2_VRC6 )
        return 0
         
    cdef INT GetFreq(self,INT channel):
        return 0
            
cdef INT RectangleRender(RECTANGLE_VRC6* ch):
    if not ch.enable:
        ch.output_vol = 0
        ch.adder = 0
        return ch.output_vol 
    if ch.gate:
        ch.output_vol = ch.volume
    if ch.freq < 8:
        ch.output_vol = 0
        return ch.output_vol 

    ch.phaseacc -= cycle_rate_VRC6
    if( ch.phaseacc >= 0 ):
        return ch.output_vol 
    
    cdef INT output = ch.volume
    cdef INT num_times, total
    if( ch.freq > cycle_rate_VRC6 ):
        ch.phaseacc += ch.freq
        ch.adder = (ch.adder+1)&0x0F
        if( ch.adder <= ch.duty_pos ):
            ch.output_vol = output
        else:
            ch.output_vol = -output
    else:
        num_times = total = 0
        while( ch.phaseacc < 0 ):
            ch.phaseacc += ch.freq
            ch.adder = (ch.adder+1)&0x0F
            if( ch.adder <= ch.duty_pos ):
                total = output
            else:
                total = -output
            num_times += 1
        ch.output_vol = <INT>(total/num_times)
    return	ch.output_vol

cdef INT SawtoothRender(SAWTOOTH* ch):
    if( not ch.enable ):
        ch.output_vol = 0
        return	ch.output_vol
    
    if( ch.freq <  9  ):
        return	ch.output_vol
    
    ch.phaseacc -= <INT>(cycle_rate_VRC6/2)
    if( ch.phaseacc >= 0 ):
        return	ch.output_vol

    cdef INT num_times, total
    if( ch.freq > <INT>(cycle_rate_VRC6/2) ) :
        ch.phaseacc += ch.freq
        ch.adder += 1
        if( ch.adder >= 7 ):
            ch.adder = 0
            ch.accum = 0
        
        ch.accum += ch.phaseaccum
        ch.output_vol = ch.accum
    else:
        num_times = total = 0
        while( ch.phaseacc < 0 ):
            ch.phaseacc += ch.freq
            ch.adder += 1
            if( ch.adder >=7 ):
                ch.adder = 0
                ch.accum = 0
            
            ch.accum += ch.phaseaccum
            total += ch.accum
            num_times += 1
        ch.output_vol = <INT>(total/num_times)
    return	ch.output_vol
    