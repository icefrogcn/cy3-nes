#cython: language_level=3

from mmu cimport *
from mapper cimport MAPPER 
from nes cimport NES

#cdef BYTE[4] reg
cdef class MAPPER001(MAPPER):
    #MMU:MMU
    cdef:
        NES nes
        short last_addr
    
        BYTE patch
        BYTE wram_patch
        BYTE wram_bank
        BYTE wram_count
    
        BYTE[4] reg
        BYTE shift   
        BYTE regbuf
    
        BYTE RenderMethod  

    def __init__(self,nes):
        self.nes = nes

        #self.reg = np.zeros(0x4, np.uint8)
        self.last_addr = 0
        self.patch = 0
        self.wram_patch = 0
        self.wram_bank = 0
        self.wram_count = 0
        
        self.shift = 0
        self.regbuf = 0

        self.RenderMethod = 0

    @property
    def Mapper(self):
        return 1

    cpdef void reset(self):
        self.reg[0] = 0x0C
        self.reg[1] = self.reg[2] = self.reg[3] = 0
        #shift = regbuf = 0

        print(f"MAPPER001 PROM_8K_SIZE:{PROM_8K_SIZE}")
        if( PROM_16K_SIZE < 32 ):
            
            SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1)
        else:
            SetPROM_16K_Bank( 4, 0 )
            SetPROM_16K_Bank( 6, 16-1 )

            self.patch = 1
    
    cdef void Write(self, unsigned short addr, unsigned char data):#$8000-$FFFF Memory write
        cdef unsigned short PROM_BASE
        if( self.patch != 1 ):
            if((addr & 0x6000) != (self.last_addr & 0x6000)):
                self.shift = 0
                self.regbuf = 0
            self.last_addr = addr
        
        if( data & 0x80 ):
            self.shift = 0
            self.regbuf = 0
            self.reg[0] |= 0x0C
            return
            
        if( data & 0x01 ):
            self.regbuf |= (1 << self.shift)
            #self.regbuf = self.regbuf 
            
        self.shift += 1
        if( self.shift < 5 ):return

        addr = (addr & 0x7FFF) >> 13
        self.reg[addr] = self.regbuf

        self.shift = 0
        self.regbuf = 0

        if self.patch != 1:
            #print "#For Normal Cartridge"
            if addr == 0:
                if( self.reg[0] & 0x02 ):
                    SetVRAM_Mirror(0 if( self.reg[0] & 0x01 ) else 1)
                else:
                    SetVRAM_Mirror(4 if( self.reg[0] & 0x01 ) else 3)
                #self.MMC.MirrorXor_W(((self.MMC.Mirroring + 1) % 3) * 0x400)
            elif addr == 1:
                if VROM_1K_SIZE:
                    if( self.reg[0] & 0x10 ):
                        SetVROM_4K_Bank( 0, self.reg[1] )
                    else:
                        SetVROM_8K_Bank0(self.reg[1] >> 1 )
            elif addr == 2:
                if VROM_1K_SIZE:
                    if( self.reg[0] & 0x10 ):
                        SetVROM_4K_Bank(4, self.reg[2] )
                        
            elif addr == 3:
                if (self.reg[0] & 0x08):
                    if( self.reg[0] & 0x04 ):
                        SetPROM_16K_Bank( 4, self.reg[3] )
                        SetPROM_16K_Bank( 6, PROM_16K_SIZE - 1 )
                    else:
                        SetPROM_16K_Bank( 6, self.reg[3] )
                        SetPROM_16K_Bank( 4, 0)
                else:
                    SetPROM_32K_Bank0( self.reg[3]>>1 )


        else:
            print("For 512K/1M byte Cartridge")
            if addr == 0:
                if( self.reg[0] & 0x02 ):
                    SetVRAM_Mirror(0 if( self.reg[0] & 0x01 ) else 1)
                else:
                    SetVRAM_Mirror(4 if( self.reg[0] & 0x01 ) else 3)
                #self.MMC.MirrorXor_W(((self.MMC.Mirroring + 1) % 3) * 0x400)
            if VROM_1K_SIZE:
                    if( self.reg[0] & 0x10 ):
                        SetVROM_4K_Bank(0, self.reg[1] )
                        SetVROM_4K_Bank(4, self.reg[2] )
                    else:
                        SetVROM_8K_Bank0(self.reg[1] >> 1 )
            else:
                print("Romancia")

            
            PROM_BASE = (self.reg[1] & 0x10) if( PROM_16K_SIZE >= 32 ) else 0

            if(self.reg[0] & 0x08):
                if( self.reg[0] & 0x04 ):
                    SetPROM_16K_Bank(4, PROM_BASE + ((self.reg[3] & 0x0F)) )
                    if( PROM_16K_SIZE >= 32 ):
                        SetPROM_16K_Bank( 6, PROM_BASE + 16 - 1 )
                else:
                    SetPROM_16K_Bank( 6, PROM_BASE + ((self.reg[3] & 0x0F)) )
                    if( PROM_16K_SIZE >= 32 ):
                        SetPROM_16K_Bank( 4, PROM_BASE )
            else:
                SetPROM_32K_Bank0((self.reg[3] & (0xF + PROM_BASE))>>1)
                        
		
                        










        
