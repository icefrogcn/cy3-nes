#cython: language=c++
#cython: language_level=3


from mmu cimport *
from mapper cimport MAPPER 
#from nes cimport NES

#Mapper023  Konami VRC2 type B

cdef class MAPPER023(MAPPER):

    def __init__(self,nes):
        self.nes = nes
        #self.reg = np.zeros(0x10, np.uint8)
        self.irq_enable = 0
        self.irq_counter = 0
        self.irq_latch = 0
        self.irq_clock = 0
        self.irq_occur = 0
        
        self.addrmask = 0xFFFF

        self.RenderMethod = 0#POST_RENDER

    @property
    def Mapper(self):
        return 23

    cpdef void reset(self):
        for i in range(8):
            self.reg[i] = i

        self.reg[8] = 0

        self.reg[9] = 1
        print(f"MAPPER023 PROM_8K_SIZE:{PROM_8K_SIZE}")
        SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )
        #self.MMU.SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )
        SetVROM_8K_Bank0(0)
	



    cdef void Write(self,unsigned short address, unsigned char data):#$8000-$FFFF Memory write
        cdef WORD addr
        addr = address & self.addrmask
        #print 'irq_occur: ',self.irq_occur
        if addr in (0x8000,0x8004,0x8008,0x800C):
            if self.reg[8]:
                SetPROM_8K_Bank( 6, data )
            else:
                SetPROM_8K_Bank( 4, data )
                
        elif addr ==0x9000:
            #print "data",data
            if data != 0xFF:
                
                data &= 0x03
                if data == 0:SetVRAM_Mirror(1)
                elif data == 1:SetVRAM_Mirror(0)
                elif data == 2:SetVRAM_Mirror(3) #VRAM_MIRROR4L
                else:SetVRAM_Mirror(4) #VRAM_MIRROR4H
                
        elif addr == 0x9008:
            self.reg[8] = data & 0x02

        elif addr in (0xA000,0xA004,0xA008,0xA00C):
            SetPROM_8K_Bank( 5, data )

        elif 0xB000 <= addr < 0xF000: 
            if (addr & 0xF) == 0x000:
                page = ((addr >> 12) - 11) * 2
                self.reg[page] = (self.reg[page] & 0xF0) | (data & 0x0F)
                SetVROM_1K_Bank( page, self.reg[page] )
                
            elif (addr & 0xF) in (0x001,0x004):
                page = ((addr >> 12) - 11) * 2
                self.reg[page] = (self.reg[page] & 0x0F) | ((data & 0x0F) << 4)
                SetVROM_1K_Bank( page, self.reg[page])
                            
            elif (addr & 0xF) in (0x002,0x008):
                page = ((addr >> 12) - 11) * 2 + 1
                self.reg[page] = (self.reg[page] & 0xF0) | (data & 0x0F)
                SetVROM_1K_Bank( page, self.reg[page] )

                            
            elif (addr & 0xF) in (0x003,0x00C):
                page = ((addr >> 12) - 11) * 2 + 1
                self.reg[page] = (self.reg[page] & 0x0F) | ((data & 0x0F) << 4);
                SetVROM_1K_Bank( page, self.reg[page] )

        elif addr == 0xF008:
            self.irq_enable = data & 0x03
            if( self.irq_enable & 0x02 ):
                self.irq_counter = self.irq_latch
                self.irq_clock = 0
            self.irq_occur = 0

            
			
        elif addr == 0xF00C:
            self.irq_enable = (self.irq_enable & 0x01) * 3
            self.irq_occur = 0
                    

    cpdef unsigned char Clock(self,unsigned short cycles):
        if( self.irq_enable & 0x02 ):
            self.irq_clock += cycles
            if( self.irq_clock >= 0x72 ):
                    self.irq_clock -= 0x72
                    if(self. irq_counter == 0xFF ):
                        self.irq_occur = 0xFF
                        self.irq_counter = self.irq_latch
                        self.irq_enable = (self.irq_enable & 0x01) * 3
                    else:
                        self.irq_counter += 1
            if( self.irq_occur ):
                return 1
        return 0
            









        
