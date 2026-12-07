#cython: language=c++
#cython: language_level=3

from libc.string cimport memcpy, memset
from mmu cimport *
from mapper cimport * 
from nes cimport NES
# Interrupt
ctypedef enum INTERRUPT:
    NMI_FLAG = 0x01
    IRQ_FLAG = 0x02
    IRQ_MASK = (~(NMI_FLAG|IRQ_FLAG))
    IRQ_FRAMEIRQ = 0x04
    IRQ_DPCM = 0x08
    IRQ_MAPPER = 0x10
cdef class MAPPER019(MAPPER):
    cdef:
        NES nes
        BYTE reg[3]
        BYTE exram[128]
    
        BYTE irq_enable
        WORD irq_counter
    
        BYTE exsound_enable
        BYTE patch
    
        BYTE RenderMethod
    
    def __init__(self,nes):
        self.nes = nes
        self.patch = 0
        self.exsound_enable = 0
    
        #self.reg = np.zeros(0x3, np.uint8)
        #self.exram = np.zeros(128, np.uint8)
        self.irq_enable = 0
        self.irq_counter = 0

        self.RenderMethod = 4#POST_RENDER

    @property
    def Mapper(self):
        return 19    

    cpdef void reset(self):
        
        self.exsound_enable = 0xFF
        

        self.reg[0] = self.reg[1] = self.reg[2] = 0 
        memset(&self.exram[0], 0x00, 128)
        self.irq_enable = 0
        self.irq_counter = 0
        #self.nes.SetRenderMethod( 4 )
        SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )

        if( VROM_1K_SIZE >= 8 ):
            SetVROM_8K_Bank0( VROM_8K_SIZE - 1 )
            
        if self.exsound_enable:
            self.nes.APU.SelectExSound(0x10)



    cpdef unsigned char ReadLow(self, unsigned short address):
        #print "ReadLow 19"
        addr = address & 0xF800
        if addr in (0x6000,0x6800,0x7000,0x7800):
            return ReadLow(address)
        
        elif addr == 0x4800:
            if self.exsound_enable:
                print("apu_ExRead")
                self.nes.APU.ExRead(address)
                data = self.exram[self.reg[2]&0x7F]
            else:
                data = WRAM[self.reg[2]&0x7F]
            if self.reg[2]&0x80:
                self.reg[2] = (self.reg[2] + 1 )|0x80
            return data
        elif addr == 0x5000:
            return <BYTE>(self.irq_counter & 0x00FF)
        elif addr == 0x5800:
            return <BYTE>((self.irq_counter >> 8 ) & 0x7F)
        elif addr in (0x6000,0x6800,0x7000,0x7800):
            return ReadLow(addr)
        return <BYTE>(addr>>8)
            
    cpdef void WriteLow(self, unsigned short address, unsigned char data):
        #print "WriteLow 19"
        addr = address & 0xF800
        
        if addr == 0x4800:
            if self.exsound_enable:
                #print("apu_ExWrite")
                self.nes.APU.ExWrite(address, data )
                self.exram[self.reg[2]&0x7F] = data
            else:
                WRAM[self.reg[2]&0x7F] = data
            if self.reg[2]&0x80:
                self.reg[2] = (self.reg[2] + 1 )|0x80
                
        elif addr == 0x5000:
            self.irq_counter = (self.irq_counter & 0xFF00) | <WORD>(data)
            #if self.irq_enable:            #----- remove
                #self.irq_counter += 1
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )
                
        elif addr == 0x5800:
            #print "irq_enable try"
            self.irq_counter = (self.irq_counter & 0x00FF) | <WORD>((data & 0x7F) << 8)
            self.irq_enable  = data & 0x80
            #if self.irq_enable:             #----- remove
                #self.irq_counter += 1
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )    
            
        elif addr in (0x6000,0x6800,0x7000,0x7800):
            WriteLow(address,data)
        
    cdef void Write(self,unsigned short address, unsigned char data):#$8000-$FFFF Memory write
        addr = address & 0xF800

        if addr == 0x8000:
            if ( (data < 0xE0) or (self.reg[0] != 0) ):
                SetVROM_1K_Bank( 0, data )
            else:
                SetCRAM_1K_Bank( 0, data&0x1F )
                
        elif addr == 0x8800:
            if ( (data < 0xE0) or (self.reg[0] != 0) ):
                SetVROM_1K_Bank( 1, data )
            else:
                SetCRAM_1K_Bank( 1, data&0x1F )
                
        elif addr == 0x9000:
            if ( (data < 0xE0) or (self.reg[0] != 0) ):
                SetVROM_1K_Bank( 2, data )
            else:
                SetCRAM_1K_Bank( 2, data&0x1F )
                
        elif addr == 0x9800:
            if ( (data < 0xE0) or (self.reg[0] != 0) ):
                SetVROM_1K_Bank( 3, data )
            else:
                SetCRAM_1K_Bank( 3, data&0x1F )
                
        elif addr == 0xA000:
            if ( (data < 0xE0) or (self.reg[1] != 0) ):
                SetVROM_1K_Bank( 4, data )
            else:
                SetCRAM_1K_Bank( 4, data&0x1F )
                
        elif addr == 0xA800:
            if ( (data < 0xE0) or (self.reg[1] != 0) ):
                SetVROM_1K_Bank( 5, data )
            else:
                SetCRAM_1K_Bank( 5, 5 )
                
        elif addr == 0xB000:
            if ( (data < 0xE0) or (self.reg[1] != 0) ):
                SetVROM_1K_Bank( 6, data )
            else:
                SetCRAM_1K_Bank( 6, data&0x1F )
        elif addr == 0xB800:
            if ( (data < 0xE0) or (self.reg[1] != 0) ):
                SetVROM_1K_Bank( 7, data )
            else:
                SetCRAM_1K_Bank( 7, data&0x1F )

        elif addr == 0xC000:
            if not self.patch:
                if ( (data <= 0xDF)):
                    SetVROM_1K_Bank( 8, data )
                else:
                    SetVRAM_1K_Bank( 8, data&0x01 )

        elif addr == 0xC800:
            if not self.patch:
                if ( (data <= 0xDF)):
                    SetVROM_1K_Bank( 9, data )
                else:
                    SetVRAM_1K_Bank( 9, data&0x01 )

        elif addr == 0xD000:
            if not self.patch:
                if ( (data <= 0xDF)):
                    SetVROM_1K_Bank( 10, data )
                else:
                    SetVRAM_1K_Bank( 10, data&0x01 )

        elif addr == 0xD800:
            if not self.patch:
                if ( (data <= 0xDF)):
                    SetVROM_1K_Bank( 11, data )
                else:
                    SetVRAM_1K_Bank( 11, data&0x01 )

        elif addr == 0xE000:
            SetPROM_8K_Bank( 4, data & 0x3F )
            #patch
            
        elif addr == 0xE800:
            self.reg[0] = data & 0x40
            self.reg[1] = data & 0x80
            SetPROM_8K_Bank( 5, data & 0x3F )
                
        elif addr == 0xF000:
            SetPROM_8K_Bank( 6, data & 0x3F )

        elif addr == 0xF800:
            if address == 0xF800:
                if self.exsound_enable:
                    #print("apu_ExWrite")
                    self.nes.APU.ExWrite(address,data)   
                #return 1
                self.reg[2] = data
            

    cpdef unsigned char Clock(self,unsigned short cycles):
        if( self.irq_enable):
            self.irq_counter += cycles
            if(self.irq_counter >= 0x7FFF ):
                self.irq_counter = 0x7FFF
                self.irq_enable = 0  #------------- 
                self.nes.CPU.SetIRQ( IRQ_MAPPER )
                return 0xFF
        return 0













        
