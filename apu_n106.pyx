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
cdef int cycle_rate_n106 = <int>(APU_CLOCK*12.0*(1<<20)/(45.0*22050.0))  #*(1<<20)




cdef class APU_N106():
    def __init__(self,nes):
        #self.MMU = nes.MMU
        self.nes = nes
        
        
    cdef void Reset(self, float fClock, INT nRate):
        cdef BYTE i
        for i in range(8):
            op[i].tonelen = 0x10 << 18

        self.address = 0
        self.addrinc = 1
        self.channel_use = 8
        
            
    cdef void Setup(self, float fClock, INT nRate):
        pass
    
    cdef void Write(self,WORD addr, BYTE data):
        cdef INT no
        cdef DWORD tonelen
        cdef CHANNEL* ch
        if addr == 0x4800:
            self.tone[self.address*2+0] = data & 0x0F
            self.tone[self.address*2+1] = data >> 4

            if self.address >= 0x40:
                no = (self.address-0x40)>>3
                ch = &(op[no])
                self.addr = self.address & 7
                if self.addr == 0x00:
                    ch.freq = (ch.freq&0xFFFFFF00)|<DWORD>data   #~0x000000FF
                elif self.addr == 0x02:
                    ch.freq = (ch.freq&0xFFFF00FF)|(<DWORD>data<<8) #~0x0000FF00
                elif self.addr == 0x04:
                    ch.freq = (ch.freq&0xFFFCFFFF)|((<DWORD>data&0x03)<<16)  #~0x00030000
                    tonelen = (0x20-(data&0x1c))<<18
                    ch.databuf = (data&0x1c)>>2
                    if( ch.tonelen != tonelen ):
                        ch.tonelen = tonelen
                        ch.phase = 0
                elif self.addr == 0x06:
                    ch.toneadr = data
                elif self.addr == 0x07:
                    ch.vol = data&0x0f
                    ch.volupdate = 0xFF
                    if( no == 7 ):
                        channel_use = ((data>>4)&0x07)+1
            if( self.addrinc ):
                self.address = (self.address+1)&0x7f
        elif addr == 0xF800:
            self.address = data&0x7F
            self.addrinc = data&0x80
    
    cdef void Read(self,WORD addr):
        pass
    
    cdef INT process(self,INT channel):
        if( channel >= (8-self.channel_use) and channel < 8 ):
            return self.ChannelRender( channel )
    
    cdef INT GetFreq(self,INT channel):
        cdef CHANNEL* ch
        cdef INT temp
        
        if ( channel < 8 ):
            channel &= 7
            if ( channel < (8-self.channel_use) ):
                return 0
            ch = &op[channel&0x07]
            if ( not ch.freq) or (not ch.vol ):
                return 0
            temp = self.channel_use*(8-ch.databuf)*4*45
            if not temp:
                return 0
            return <INT>(256.0*<double>APU_CLOCK*12.0*ch.freq/(<double>0x40000*temp))
        return 0
            
    cdef INT ChannelRender(self, INT channel ):
        cdef CHANNEL* ch = &(op[channel])
        cdef DWORD phasespd = self.channel_use<<20
        ch.phaseacc -= cycle_rate_n106
        if ch.phaseacc >=0:
            if  ch.volupdate:
                ch.output = (<INT>self.tone[((ch.phase>>18)+ch.toneadr)&0xFF]*ch.vol) #>>18
                ch.volupdate = 0
            return ch.output
        while ch.phaseacc <0:
            ch.phaseacc += phasespd
            ch.phase += ch.freq
        while( ch.tonelen and (ch.phase >= ch.tonelen)):
            ch.phase -= ch.tonelen

        ch.output = (<INT>self.tone[((ch.phase>>18)+ch.toneadr)&0xFF]*ch.vol)
        return ch.output