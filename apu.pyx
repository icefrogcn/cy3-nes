#cython: language=c++
#cython: language_level=3
import time
import rtmidi
import math
#import array

import numpy as np

from libc.string cimport memcpy, memset
from cpython.array cimport array,clone
from libc.stdlib cimport malloc, free


from apu_i8l cimport *
from apu_n106 cimport *
from apu_vrc6 cimport *
from apu cimport *

from mmu cimport *


SMF_EVENT_CONTROL =0xB0

'Dummy'
cdef float APU_CLOCK = 1789772.5
cdef WORD sample_rate = 22050
cdef int nRate = 22050
#cdef double cycle_rate = <double>((APU_CLOCK/12.0)/nRate) #<< 16

#cdef double FrameCycles = 29829.52
#cdef double cycle_rate = (<double>FrameCycles*60.0/12.0)/<double>nRate

nSamplesPerFrame = int(sample_rate/60)


nVolumeChannel = 0x10
#cdef unsigned char[::1] RAMview = RAM
cdef LPBYTE Sound = &CPUREG[0]

cdef unsigned char[::1] CW = ChannelWrite
'Lookup table used by nester.'
#fillArray vlengths, half frame
cdef BYTE[32] vbl_lengths = [ 5, 127,  10,   1,  19,   2,  40,  3, 80,   4,  30,   5,   7,   6,  13,  7, 6,   8,  12,   9,  24,  10,  48, 11, 96,  12,  36,  13,   8,  14,  16, 15]


cdef WORD[8] freq_limit = [0x03FF, 0x0555, 0x0666, 0x071C, 0x0787, 0x07C1, 0x07E0, 0x07F0]

cdef BYTE[4] duty_lut = [2,  4,  8, 12]

cdef WORD[16] noise_freq = [4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068]
cdef BYTE[16] noise_note = [110, 98, 86, 74, 62, 55, 50, 46, 42, 38, 31, 26, 19, 14, 2, 0]

'DF: powers of 2'
#cdef long[32] pow2 = [2**i for i in range(31)] + [-2147483648]

cdef WORD[16] dpcm_cycles = [428, 380, 340, 320, 286, 254, 226, 214, 190, 160, 142, 128, 106,  85,  72,  54]

cdef float[32] pulse_table = [95.52 / (8128.0 / _ + 100) if _ else 0 for _ in range(32)]
cdef float[204] tnd_table = [163.67 / (24329.0 / _ + 100) if _ else 0 for _ in range(204)]

#cdef double* lphpf_tmp = <double*>malloc(1)            
cdef double cutofftemp = 2.0*3.141592653579*40.0
cdef double cutoff = cutofftemp/sample_rate#/0x7FFF
cdef double hpftmp = 0.0

cdef BYTE[16] m_bMute# = <BYTE[:16]>lp_bMute
cdef BYTE* lp_bMute = &m_bMute[0]



cdef class APU():

    
    def __init__(self, nes):
        self.exsound_select = 0
        
        self.nes = nes
        self.MMU = nes.MMU
        self.internal = APU_INTERNAL(nes)
        # [4018 帧标记] 注入帧 tick 回调：把 FrameCount 作为 $4018 伪寄存器
        # 以当前 CPU 周期时间戳写入缓冲队列，使 sweep/length/envelope 的
        # 运算在 render 回放时与 $4002/$4003 等寄存器写入处于同一时间轴。
        # 通过 cdef setter 注入（跨模块 cdef object 直接赋值只会改本模块副本）
        SetFrameTickSink(self._frame_tick)
        self.n106 = APU_N106(nes)
        self.vrc6 = APU_VRC6(nes)
        
        
        self.tones = np.zeros(nVolumeChannel,np.uint8)
        self.volume = np.zeros(nVolumeChannel,np.uint16)

        self.lastFrame = np.zeros(nVolumeChannel,np.uint16)
        self.stopTones = np.zeros(nVolumeChannel,np.uint8)

        self.ChannelStatus = np.zeros(nVolumeChannel,np.uint8)
        self.SoundStatus = np.zeros(0x18,np.uint8)
        
        self.ChannelPluse = np.zeros(nVolumeChannel,np.uint8)
        self.ChannelUpdate = np.zeros(nVolumeChannel,np.uint8)

        self.notes_on = np.zeros((nVolumeChannel,4),np.uint8)
        self.notes_off = np.zeros((nVolumeChannel,4),np.uint8)


        self.ch2wave = np.zeros(int(sample_rate * self.FramesSize/60), dtype = np.uint8)
        self.CurrentPosition = 0
        self.interval = 0.0

        
        self.Frames = 0

        self.doSound = 1
        self.m_bMute = <BYTE[:16]>lp_bMute

        
        m_SampleRate.Rate = 22050
        m_SampleRate.Bits = 16
        (&m_BufferSize)[0] = 2
        InitialDSound()
        InitialBuffer()
        

    def insertCARD(self,filename):
        self.MMU.insertCARD(filename)

    #def m_bMute(self):
        
    @property
    def FramesSize(self):
        return 4
    #@property
    #def BufferSize(self):
        #return sizeof(SoundBuffer)

    @property
    def Sound(self):
        return self.MMU.CPUREG
    @Sound.setter
    def Sound(self, BYTE[::1] data):
        self.MMU.CPUREG = data
    @property
    def SoundWrite(self):
        return self.MMU.SoundWrite
    @SoundWrite.setter
    def SoundWrite(self, BYTE[::1] data):
        self.MMU.SoundWrite = data
        for i in range(0x10):
            SoundWrite[i] = data[i]
    @property
    def ChannelWrite(self):
        return self.MMU.ChannelWrite
    @ChannelWrite.setter
    def ChannelWrite(self, BYTE[::1] data):
        self.MMU.ChannelWrite = data
        for i in range(0x10):
            ChannelWrite[i] = data[i]


                
    #@property
    def SoundCtrl(self,ch):
        return self.Sound[0x15] & (1 << ch)
    
    @property
    def Reg4015(self):
        if self.SoundWrite[0x15]:
            self.SoundWrite[0x15] = 0
            return 1
        else:
            return 0

        #self.MMU.SoundWrite[0x15] = 0
        #return temp

    '''
    def SoundChannel_ZERO(self,ch):
        self.SoundChannel[ch] = 0
    def SoundChannel_ONE(self,ch):
        self.SoundChannel[ch] = 1'''

    def frameBuffer_decrement(self,ch):
        self.frameBuffer[ch] -= 1

    def set_FRAMES(self,frame):
        self.Frames  = frame

    cpdef void reset(self):
        print(f"APU nescfg: {nescfg[0]}")
        self.Bufferoffset = 0
        #self.bufferSize = self.FramesSize *  <INT>(sample_rate /60)
        
        self.internal.Reset()
        self.n106.Reset( 0, 0 )
        self.vrc6.Reset( 0, 0 )
        
        memset(lp_bMute, 1, sizeof(m_bMute))
        
        # 播放声音
        (&m_dwDSLastBlock)[0] = 0xFFFFFFFF
        hr = m_lpDSStream.Play(0, 0, 1)
        if hr != 0:
            StopDSound()
            raise RuntimeError(f"Failed to start playback. HRESULT: {hr}")

    cdef void SelectExSound(self, BYTE data ):
        self.exsound_select = data
        

    cpdef void _frame_tick(self, BYTE fc):
        # [4018 帧标记] 由 APU_INTERNAL.UpdateFrame 在 CPU 侧帧周期到时回调。
        # 不直接运算 real 状态，而是把 $4018 伪寄存器(值=FrameCount)按当前
        # CPU 周期写入缓冲清单；render 时 GetQueue 回放命中 Write(0x4018)，
        # 再由 internal.update(fc) 运算 sweep/length/envelope。
        # 这样帧运算与 $4002/$4003 写入在同一时间轴按序执行，避免 sweep 结果
        # 被随后回放的寄存器写入覆盖（滑音方向/幅度错乱的根因）。
        SetQueue(self.nes.CPU.GetTotalCycles(), 0x4018, fc)

    def writeRegs(self):
        for address,value in self.MMU.APUbuffer:
            if address:
                self.Sound[address & 0xFF] = value
                self.SoundWrite[address & 0xFF] = 1
                self.ChannelWrite[(address & 0xFF)>>2] = 1
                self.write(address,np.uint8(value))
                self.update()
                
    cdef void SyncDPCM(self,long cycles):
        self.internal.Sync(cycles)
    
    cdef BYTE Read(self, WORD address):
        return self.internal.SyncRead(address)

    cdef void Write(self, WORD address, BYTE value):
        if address >= 0x4000 and address <= 0x401F:
            SetQueue(self.nes.CPU.GetTotalCycles(), address, value)
            self.internal.SyncWrite(address, value)
            
    cdef BYTE ExRead(self,WORD address):
        cdef BYTE data = 0
        if self.exsound_select & 0x10:
            if address == 0x4800:
                SetQueue(self.nes.CPU.GetTotalCycles(), 0, 0)
        return data
    
    cdef void ExWrite(self, WORD address, BYTE value):
        SetExQueue(self.nes.CPU.GetTotalCycles(), address, value)
    
    def update(self):
        self.UpdateRect(self.ch0)
        self.UpdateRect(self.ch1)
        self.UpdateTriangle(self.ch2)
        self.ch3.update()
    
    
    def updateSounds(self):
        memcpy(&self.ChannelStatus[0], &ChannelWrite[0], sizeof(ChannelWrite))
        memcpy(&self.SoundStatus[0], &SoundWrite[0], sizeof(ChannelWrite))
        
        
        #self.set_FRAMES(Frames)
        
        if self.doSound :
            #print 'playing'
            self.ReallyStopTones()
            self.PlayRect(0)
            self.PlayRect(1)
            self.PlayTriangle()
            self.PlayNoise()
            self.PlayDMC()
            #self.internal.update()
            #self.updateReg4015()
            
            
            
        else:
            self.stopTone(0)
            self.stopTone(1)
            self.stopTone(2)
            self.stopTone(3)
            self.stopTone(4)
            self.ReallyStopTones()

    
    def playTone(self,channel, tone, v):
        if tone != self.tones[channel]  or v == 0 or v < self.volume[channel] - 3 or v > self.volume[channel]:
            if self.tones[channel] != 0:
                self.ToneOff(channel, self.tones[channel])
                self.tones[channel] = 0
                self.volume[channel] = 0
            if self.doSound and tone > 0 and tone <= 127 and v > 0 :
                self.volume[channel] = v
                self.tones[channel] = tone
                self.ToneOn(channel, tone, v * 8)

        #else:
            #self.SoundChannel[channel] = 0



    def stopTone(self,channel):
        if self.tones[channel] != 0:
            #self.ToneOff(channel, self.tones[channel])
            self.stopTones[channel] = self.tones[channel]
            self.tones[channel] = 0
            self.volume[channel] = 0
            



    def ReallyStopTones(self):
        for channel in range(nVolumeChannel):
            if self.stopTones[channel] !=0 and self.stopTones[channel] != self.tones[channel]:
                self.ToneOff(channel, self.stopTones[channel])
                self.stopTones[channel] = 0
            #self.stopTone(channel)



            
    def PulseFreq(self, t):
        return 1789772.5/(16.0 * (t + 1))        
            
    def pulse_generator(self, ch: RECTANGLE, duty_cycle: float = 50.0):
        duty_cycle = [12.5,25,50,75][ch.reg[0]>>6]
        period_length = int(sample_rate / self.PulseFreq(ch.freq)) #<< 1
        duty_cycle = int(duty_cycle * period_length / 100)
        volume = ch.nowvolume if ch.env_fixed else ch.volume
        if (not ch.enable) or ch.len_count <=0:volume = 0
        if ch.len_count <= 0: volume = 0
        if ch.freq < 8 or ((not ch.swp_inc) and ch.freq > ch.freqlimit): volume = 0
        
        i = 0
        while True:
            output = (int(i % period_length < duty_cycle) * 2.0 - 1.0) if period_length else 0
            yield output * volume
            i += 1
            
        
    def midiRect(self,ch):
        no = ch.no
        
        if self.SoundCtrl(no):
            if ch.volume > 0 :
                if ch.freq < 8 or ((not (ch.swp_inc)) and ch.freq > ch.freqlimit) :
                    self.stopTone(no)
                else:
                    if self.ChannelWrite[no]:
                        #Ensures that a note doesn't replay unless memory written
                        self.ChannelWrite[no] = 0
                        self.playTone(no, self.getRectTone(ch.freq), ch.nowvolume )
                    elif self.ChannelUpdate[no]:
                        self.ChannelUpdate[no] = 0
                        self.playTone(no, self.getRectTone(ch.freq), ch.nowvolume )
                    
            else:
                self.stopTone(no)
        else:
            self.ChannelWrite[no] = 1
            self.stopTone(no)

        if ch.len_count <= 0: 
            self.stopTone(no)
        



    @property
    def TriangleFreq(self):
        return int(1789772.5/(32.0 * (self.ch2.freq + 1)))
    
    def triangle_generator(self):
        ch2 = self.ch2
        frequency = self.TriangleFreq
        step = 4.0 * frequency / sample_rate
        value = 0.0#ch2.nowvolume
        volume = 0xF
        vol = 1#(256 - int((self.ch4.reg[1]&0x01) + self.ch4.dpcm_value * 2))/256
        if (not self.ch2.enable) or (self.ch2.len_count <= 0) or (self.ch2.lin_count <= 0) or (self.ch2.freq < 8):
           value = 0.0
           volume = 0
        volume *= vol
        while True:
            if value > 1.0:
                value = 2.0 - value
                step = -step
            if value < -1.0:
                value = -2.0 - value
                step = -step
            ch2.nowvolume = value
            yield value * volume
            value += step

    def playMidiTriangle(self, ch):
        no = ch.no
        if self.SoundCtrl(no)  or ch.enable:
            if ch.volume > 0 :
                if ch.freq > 0 :
                    if self.ChannelWrite[no] : #Ensures that a note doesn't replay unless memory written
                        self.ChannelWrite[no] = 0
                        self.lastFrame[no] = ch.len_count #self.Frames + length
                        self.playTone(no, self.getTriangleTone(ch.freq), ch.volume )
                else:
                    self.stopTone(no)
                
            else:
                self.stopTone(no)
            
        else:
            self.ChannelWrite[no] = 1
            self.stopTone(no)

        if ch.len_count <= 0: #self.Frames >= self.lastFrame[ch]:
            self.stopTone(no)
        #if self.lastFrame[no] == 0: #self.Frames >= self.lastFrame[ch]:
        #    self.stopTone(no)
        #self.lastFrame[no] -= 0 if ch.holdnote else 1
        
        
    def playMidiNoise(self, ch):
        no = ch.no
        if self.SoundCtrl(no)  or ch.enable:
            if ch.nowvolume > 0 :
                if ch.freq > 1 :
                    if self.ChannelWrite[no] : #Ensures that a note doesn't replay unless memory written
                        self.ChannelWrite[no] = 0
                        #self.lastFrame[no] = ch.len_count #self.Frames + length
                        self.playTone(no, noise_note[ch.reg[2] & 0xF], ch.nowvolume )
                else:
                    self.stopTone(no)
                
            else:
                self.stopTone(no)
            
        else:
            self.ChannelWrite[no] = 1
            self.stopTone(no)

        #if self.lastFrame[no] == 0: #self.Frames >= self.lastFrame[ch]:
        if ch.len_count <= 0: #self.Frames >= self.lastFrame[ch]:
            self.stopTone(no)
        #self.lastFrame[no] -= 0 if ch.holdnote else 1
        
            

    @property
    def DMCfreq(self):
        
        return int(1789772.5 / self.ch4.freq) if self.ch4.freq else int(1789772.5 / 428)
    
    def playfun(self, ch):
        no = ch.no
        if self.SoundCtrl(no)  or ch.enable:
            if ch.nowvolume > 0 :
                if ch.freq > 1 :
                    if self.ChannelWrite[no] : #Ensures that a note doesn't replay unless memory written
                        self.ChannelWrite[no] = 0
                        self.lastFrame[no] = ch.len_count #self.Frames + length
                        self.playTone(no, self.getTone(ch.freq), ch.nowvolume )
                else:
                    self.stopTone(no)
                
            else:
                self.stopTone(no)
            
        else:
            self.ChannelWrite[no] = 1
            self.stopTone(no)

        if self.lastFrame[no] == 0:
            self.stopTone(no)
        self.lastFrame[no] -= 0 if ch.holdnote else 1
        
    


    def ToneOn(self, channel, tone, volume):
        if tone < 0:tone = 0 
        if tone > 255:tone = 255 
        #tone = 127 if tone > 127 else 127
        note_on = [0x90 + channel, tone, volume] 
        self.notes_on[channel][0] = 1
        self.notes_on[channel][1:] = note_on
            


    def ToneOff(self, channel,tone):
        if tone < 0:tone = 0 
        if tone > 255:tone = 255 
        #tone = 127 if tone > 127 else 127
        note_off = [0x80 + channel, tone, 0]
        self.notes_off[channel][0] = 1
        self.notes_off[channel][1:] = note_off
            

    



    
    def getRectTone(self, Pulsetimer) -> cython.uchar:
        if Pulsetimer < 8:
            return 0

        f = self.PulseFreq(Pulsetimer + 1)
        t = round(np.log2(f/440.0) * 12.0 + 69.0)
        
        if t < 0:t = 0 
        if t > 127:t = 127 

        return t

    def getTriangleTone(self, freq) -> cython.uchar: 
        if freq < 8:
            return 0
        
        f = 1789772.5/(32.0 * (freq + 1 + 1))
        t = round(np.log2(f/440.0) * 12.0 + 69.0)
        
        if t < 0:t = 0 
        if t > 127:t = 127 

        return t

    def getTone(self, freq) -> cython.uchar: 
        if freq < 8:
            return 0
        
        #freq = 65536 / freq
        #freq = 111861 / (freq + 1)
        f = 1789772.5/(16.0 * (freq + 1))
        t = round(np.log2(f/440.0) * 12.0 + 69.0)
        #t = math.log(freq / 8.176) / math.log(1.059463)# = 17.31236
        
        if t < 0:t = 0 
        if t > 127:t = 127 

        return t

    def APU_TO_FIXED(self,x):
        return x<<16
    
    # Waveform generators
    def silence_generator(self):# -> Generator[float]:
        while True:
            yield 0.0
            
    cdef void WriteProcess(self, WORD address, BYTE value):
        if address >= 0x4000 and address <= 0x401F:
            self.internal.Write(address, value)

    cdef void WriteExProcess(self, WORD address, BYTE value):
        if self.exsound_select & 0x01:
            self.vrc6.Write(address, value)   
        elif self.exsound_select & 0x10:
            if address == 0x0000:
                print("N106 0000 WR")
                self.n106.Read(address)
            else:
                self.n106.Write(address, value)    
    def SoundStop(self):
        """停止 DirectSound 流并释放缓冲；关闭游戏窗口时调用。"""
        StopDSound()
        print('APU SoundStop')

    def SoundPlay(self):
        self.StreamProcess()
        
    cdef void StreamProcess(self):
        cdef DWORD dwWrite, dwSize
        cdef LPVOID lpLockPtr
        cdef DWORD dwLockSize
        if GetStreamLockPosition(&dwWrite, &dwSize):
            if m_lpDSStream.Lock(dwWrite, dwSize, &lpLockPtr, &dwLockSize, NULL, NULL, 0) == 0:
                self.Process( <LPBYTE>lpLockPtr, dwLockSize )
                m_lpDSStream.Unlock(lpLockPtr, dwLockSize, NULL, 0)
        
    cdef void Process(self, LPBYTE lpBuffer, DWORD dwSize):
        cdef INT nBits = m_SampleRate.Bits
        cdef DWORD dwLength = dwSize // (nBits//8)
        #print('dwLength',dwLength)

        cdef WORD[24] vol
        vol[0] = RECTANGLE_VOL if lp_bMute[1] else SILENCE_VOL
        vol[1] = RECTANGLE_VOL if lp_bMute[2] else SILENCE_VOL
        vol[2] = TRIANGLE_VOL if lp_bMute[3] else SILENCE_VOL
        vol[3] = NOISE_VOL if lp_bMute[4] else SILENCE_VOL
        vol[4] = DPCM_VOL if lp_bMute[5] else SILENCE_VOL

        #VRC6
        vol[5] = VRC6_VOL if lp_bMute[6] else SILENCE_VOL
        vol[6] = VRC6_VOL if lp_bMute[7] else SILENCE_VOL
        vol[7] = VRC6_VOL if lp_bMute[8] else SILENCE_VOL

        #N106
        vol[13] = N106_VOL if lp_bMute[6] else SILENCE_VOL
        vol[14] = N106_VOL if lp_bMute[7] else SILENCE_VOL
        vol[15] = N106_VOL if lp_bMute[8] else SILENCE_VOL
        vol[16] = N106_VOL if lp_bMute[9] else SILENCE_VOL
        vol[17] = N106_VOL if lp_bMute[10] else SILENCE_VOL
        vol[18] = N106_VOL if lp_bMute[11] else SILENCE_VOL
        vol[19] = N106_VOL if lp_bMute[12] else SILENCE_VOL
        vol[20] = N106_VOL if lp_bMute[13] else SILENCE_VOL
        
        cdef DWORD writetime

        cdef QUEUEDATA q
        #out = self.MixerGeneratorRender()
        #cdef short* ptr_SoundBuffer = &SoundBuffer[0]
        offset = 0
        cdef INT rect0
        cdef INT rect1
        cdef INT tri
        cdef INT noise
        cdef INT pcm
        cdef double pulse_out,tnd_out,f_out

        cdef INT Ex_out = 0
        cdef INT mix_out
        #global cutofftemp
        #cutofftemp = 2.0*3.141592653579*40.0 #Cut-off angular frequency
        #global hpftmp
        #hpf_tmp = 0.0
        cdef double hpf_in,hpf_out

        cdef double cycle_rate = (nescfg[0].FrameCycles*60/12)/22050
        
        if self.elapsed_time > self.nes.CPU.GetTotalCycles():
            self.QueueFlush()
            
        #while self.bufferSize>=1:
        while dwLength:
            self.bufferSize -=1
            dwLength -= 1
            writetime = <DWORD>self.elapsed_time
            #print(writetime)
            while GetQueue(writetime, q):
                #print(q)
                self.WriteProcess( q.addr, q.data )
                
            while GetExQueue(writetime, q):
                #print(q)
                self.WriteExProcess( q.addr, q.data )
            #
            #if self.bufferSize < 1: #or dwLength < <DWORD>(self.interval * sample_rate)/2 
            #    self.internal.update()
            #    self.internal.update()

            rect0 = (self.internal.process(0)<<RECTANGLE_VOL_SHIFT) * vol[0]
            rect1 = (self.internal.process(1)<<RECTANGLE_VOL_SHIFT) * vol[1]
            tri = (self.internal.process(2)<<TRIANGLE_VOL_SHIFT) * vol[2]
            noise = (self.internal.process(3)<<NOISE_VOL_SHIFT) * vol[3]
            pcm = (self.internal.process(4)<<DPCM_VOL_SHIFT) * vol[4]

            Ex_out = 0
            if self.exsound_select & 0x1:
                Ex_out += (self.vrc6.process( 0 )<<RECTANGLE_VOL_SHIFT)*vol[5]
                Ex_out += (self.vrc6.process( 1 )<<RECTANGLE_VOL_SHIFT)*vol[6]
                Ex_out += (self.vrc6.process( 2 )<<SAWTOOTH_VOL_SHIFT)*vol[7]
            if self.exsound_select & 0x10:
                Ex_out += self.n106.process( 0 )*vol[13]
                Ex_out += self.n106.process( 1 )*vol[14]
                Ex_out += self.n106.process( 2 )*vol[15]
                Ex_out += self.n106.process( 3 )*vol[16]
                Ex_out += self.n106.process( 4 )*vol[17]
                Ex_out += self.n106.process( 5 )*vol[18]
                Ex_out += self.n106.process( 6 )*vol[19]
                Ex_out += self.n106.process( 7 )*vol[20]
                Ex_out <<= 6 #CHANNEL_VOL_SHIFT
                
            mix_out = rect0 + rect1 +tri + noise + pcm + Ex_out
            mix_out >>= 8
            
            'HPF TEST'
            hpf_in = <double>mix_out
            hpf_out = (hpf_in - hpftmp)
            (&hpftmp)[0] = hpftmp + cutoff * hpf_out
            #mix_out = <INT>hpf_out
            
            if mix_out > 0x7FFF: mix_out = 0x7FFF
            if mix_out <-0x8000: mix_out = -0x8000

            if nBits != 8:
                (<short*>lpBuffer)[0] = <short>mix_out
                lpBuffer += sizeof(short)
            else:
                lpBuffer[0] = (mix_out>>8)^0x80
                lpBuffer += 1
            
                        
            self.elapsed_time += cycle_rate

        if( self.elapsed_time > ((nescfg[0].FrameCycles/24)+self.nes.CPU.GetTotalCycles()) ):
            self.elapsed_time = self.nes.CPU.GetTotalCycles()
        if( self.elapsed_time + (nescfg[0].FrameCycles/6)) < self.nes.CPU.GetTotalCycles() :
            self.elapsed_time = self.nes.CPU.GetTotalCycles()
        
        self.bufferSize += dwLength
                    
    cdef void QueueFlush(self):
        while( queue.wrptr != queue.rdptr ):
            self.WriteProcess( queue.data[queue.rdptr].addr, queue.data[queue.rdptr].data )
            queue.rdptr += 1
            queue.rdptr &=8192-1
        while( exqueue.wrptr != exqueue.rdptr ):
            self.WriteExProcess( exqueue.data[exqueue.rdptr].addr, exqueue.data[exqueue.rdptr].data )
            exqueue.rdptr += 1
            exqueue.rdptr &=8192-1
            
    def HPF(self,v_in):
        cutofftemp = 251.32741228632 #(2.0*3.141592653579*40.0)#/0x7FFF
        cutoff = 251.32741228632/22050
        
    def LPF(self,v_in):
        output = (self.lowpass_filter[0] + v_in)/2
        self.lowpass_filter[0] = output
        return output

    def OutputGenerator(self,INT no):
        pass 
    
    def MixerGeneratorRender(self):
        cdef int rect0
        cdef int rect1
        cdef int tri
        cdef int noise
        cdef int pcm
 
        
        'LOWPASS TEST'
        next_sample = 0
        prev_sample = 0

        'Cancel DC offset'
        ave = 0.0
        DCmax=0.0
        DCmin=0.0
        delta = 0.0
        
        'HPF TEST'
        cdef double cutofftemp = 2.0*3.141592653579*40.0 #Cut-off angular frequency
        cdef double cutoff = cutofftemp/sample_rate/0x7FFF
        #samples = int(sample_rate * self.BufferSize/60)
        cdef double lpf_out = 0.0
        #def i = 0
        cdef float mix_out,pulse_out,tnd_out,f_out
        while True:
            rect0 = self.internal.process(0) if lp_bMute[1] else 0
            rect1 = self.internal.process(1) if lp_bMute[2] else 0
            tri = self.internal.process(2) if lp_bMute[3] else 0
            noise = self.internal.process(3) if lp_bMute[4] else 0
            pcm = self.internal.process(4) if lp_bMute[5] else 0
            
            pulse_out = pulse_table[rect0 + rect1]
            tnd_out = tnd_table[3 * tri + 2 * noise + pcm]

            mix_out = pulse_out + tnd_out
            
            '''
            next_sample = mix_out
            mix_out += prev_sample
            mix_out /= 2
            #next_sample = mix_out = (mix_out * 3 + prev_sample)/4
            prev_sample = next_sample
            
            #mix_out = self.LPF(mix_out)

            delta = (DCmax-DCmin)#/32768.0
            DCmax -= delta
            DCmin += delta
            if( mix_out > DCmax ): DCmax = mix_out
            if( mix_out < DCmin ): DCmin = mix_out
            ave -= ave /1024.0
            ave += (DCmax+DCmin) /2048.0
            #mix_out -= ave

        '''
            mix_out -= lpf_out
            lpf_out += mix_out * cutoff
            
            

            f_out = mix_out * 2 - 1
            if f_out > 1:
                f_out = 1
            elif f_out < -1:
                f_out = -1
            
            yield <float>f_out
            #yield m_in
            #i += 1

    
    #@property
    def MixerRenderData(self):
        #samples = int(sample_rate /60)
        #samples = nSamplesPerFrame
        out = self.MixerGeneratorRender()
        f = 0
        temp = 0.0
        end = 0
        cdef short samples = 1024#sample_rate * 2
        cdef short offset = 0
        #cdef short* ptr_SoundBuffer = &SoundBuffer[0]
        while True:
            while samples > 0:
                #SoundBuffer[offset] = <short>(next(out))
                offset += 1 
                samples -= 1
                if offset >= 1024:#sizeof(SoundBuffer):
                    offset = 0
            samples += <short>(self.interval * sample_rate)
            
            #self.SoundBuffer[f*nSamplesPerFrame:f*nSamplesPerFrame + nSamplesPerFrame] = np.array([int(0x7FFF * next(out)) for _ in range(nSamplesPerFrame)], dtype = np.int16)
            #self.SoundBuffer[f] = np.array([int(0x7FFF * next(out)) for _ in range(samples)], dtype = np.int16)
            

            f += 1
            if f == self.FramesSize:
                f = 0
            #self.SoundBuffer
            yield 1

    def MixerAPIData(self):
        while True:
            samples = int(sample_rate * self.BufferSize/60)
            out = self.MixerGeneratorAPI()
            yield np.array([int(0x7FFF * next(out)) for _ in range(samples)], dtype = np.int16)



cdef void SetQueue(long writetime, WORD addr, BYTE data ):
        queue.data[queue.wrptr].time = writetime
        queue.data[queue.wrptr].addr = addr
        queue.data[queue.wrptr].data = data
        queue.wrptr += 1
        queue.wrptr &= 8192-1
        if ( queue.wrptr == queue.rdptr ):
            print( "queue overflow." )
        #print('SetQueue',queue.data[queue.wrptr])
        
cdef BYTE GetQueue( long writetime, QUEUEDATA &ret ):
    if( queue.wrptr == queue.rdptr ):
        return 0x0
    if( queue.data[queue.rdptr].time <= writetime ):
        ret = queue.data[queue.rdptr]
        #print('GetQueue',ret)
        queue.rdptr += 1
        queue.rdptr &= 8192-1
        return 0xFF
    return 0x0
    
cdef void SetExQueue(long writetime, WORD addr, BYTE data ):
    exqueue.data[exqueue.wrptr].time = writetime
    exqueue.data[exqueue.wrptr].addr = addr
    exqueue.data[exqueue.wrptr].data = data
    exqueue.wrptr += 1
    exqueue.wrptr &= 8192-1
    if ( exqueue.wrptr == exqueue.rdptr ):
        print( "exqueue overflow." )
        
cdef BYTE GetExQueue(long writetime, QUEUEDATA &ret ) :
    if( exqueue.wrptr == exqueue.rdptr ):
        return 0x0
    if( exqueue.data[exqueue.rdptr].time <= writetime ):
        ret = exqueue.data[exqueue.rdptr]
        #print('GetQueue',ret)
        exqueue.rdptr += 1
        exqueue.rdptr &= 8192-1
        return 0xFF
    return 0x0

            
# Waveform generators

def silence_generator():# -> Generator[float]:
    while True:
        yield 0.0





def triangle_generator(frequency: float, sample_rate: float):# -> Generator[float]:
    step = 4.0 * frequency / sample_rate
    value = 0.0
    while True:
        if value > 1.0:
            value = 1.0 - (value - 1.0)
            step = -step
        if value < -1.0:
            value = -1.0 - (value - -1.0)
            step = -step
        yield value
        value += step


def sawtooth_generator(frequency: float, sample_rate: float):# -> Generator[float]:
    period_length = int(sample_rate / frequency)
    step = 2.0 * frequency / sample_rate
    i = 0.0
    while True:
        yield step * (i % period_length) - 1.0
        i += 1.0


def pulse_generator(frequency: float, sample_rate: float, duty_cycle: float = 50.0):# -> Generator[float]:
    period_length = int(sample_rate / frequency)
    duty_cycle = int(duty_cycle * period_length / 100)
    i = 0.0
    while True:
        yield int(i % period_length < duty_cycle) * 2.0 - 1.0
        i += 1.0

def pulse_generatorT(frequency: float, sample_rate: float, duty_cycle: float = 50.0):# -> Generator[float]:
    period_length = int(sample_rate / frequency)
    duty_cycle = int(duty_cycle * period_length / 100)
    i = 0.0
    while True:
        yield int(i % period_length < duty_cycle) * 1.0
        i += 1.0
        

          
      

'Calculates a midi tone given an nes frequency.'

def getTone(freq): 
        if freq <= 0:
            return 0
        
        #freq = 65536 / freq
        #freq = 111861 / (freq + 1)
        f = (1789772.5/(16.0 * (freq + 1)))
        #t = math.log(freq / 8.176) * 17.31236   # 1 / math.log(1.059463) = 17.31236
        
        t = np.log2(f/440.0) * 12.0 + 69.0
        if t < 0:t = 0 
        if t > 127:t = 127 

        return t



    

def initMidi():
    global midiout
    midiout = rtmidi.MidiOut()
    available_ports = midiout.get_ports()
    print(available_ports)
    #print self.midiout.getportcount()
        
    if available_ports:
        midiout.open_port(0)
    else:
        midiout.open_virtual_port("My virtual output")

    midiout.send_message([0xC0,80]) #'Square wave'
    midiout.send_message([0xC1,80]) #'Square wave'
    midiout.send_message([0xC2,81]) #Triangle wave
    midiout.send_message([0xC3,127]) #Noise. Used gunshot. Poor but sometimes works.'
    midiout.send_message([0xC4,87]) #DPCM.'
    return midiout
    
def playmidi(APU):
    for ch in range(5):
        #print(apu.notes[note])
        if APU.notes_off[ch][0]:
            APU.notes_off[ch][0] = 0
            midiout.send_message(APU.notes_off[ch][1:])
                    
        if APU.notes_on[ch][0]:
            APU.notes_on[ch][0] = 0
            midiout.send_message(APU.notes_on[ch][1:])

def playsound(APU,event):
    for ch in [0,1,2,4]:
        #print(apu.notes[note])
        if APU.notes_off[ch][0]:
            APU.notes_off[ch][0] = 0
            midiout.send_message(APU.notes_off[ch][1:])
                    
        if APU.notes_on[ch][0]:
            APU.notes_on[ch][0] = 0
            midiout.send_message(APU.notes_on[ch][1:])




def stopmidi(APU):
    APU.notes_on[0][3] = 0
    APU.notes_on[1][3] = 0
    APU.notes_on[2][3] = 0
    APU.notes_on[3][3] = 0
    APU.notes_on[4][3] = 0
    midiout.send_message(APU.notes_on[0][1:])
    midiout.send_message(APU.notes_on[1][1:])
    midiout.send_message(APU.notes_on[2][1:])
    midiout.send_message(APU.notes_on[3][1:])
    midiout.send_message(APU.notes_on[4][1:])


def SaveSounds(NES):
    fn = 'sounddata-%s.txt' %bytes(NES.ROM.name).decode('utf8')
    fn = 'sounddata-%s.b.txt' %bytes(NES.ROM.name).decode('utf8')
    #if os.exists(fn):
    #    os.remove(fn)
    with open(fn,'ab') as f:
            f.write(bytes(NES.MMU.APUbuffer))
    
if __name__ == '__main__':
    print(getTone(300))
    #apu=APU()

    
    

