#cython: language=c++
#cython: language_level=3
from mmu cimport *
from mapper cimport MAPPER 
from nes cimport NES

cdef class MAPPER000(MAPPER):
    cdef BYTE RenderMethod
    cdef NES nes

    def __init__(self,nes):
        self.nes=nes
        self.RenderMethod = 0
    
    
    @property
    def Mapper(self):
        return 0
    
    cpdef void reset(self):
        #self.MMC.SetVROM_8K_Bank(0)
        print(f"MAPPER000 PROM_16K_SIZE:{PROM_16K_SIZE}")
        if PROM_16K_SIZE == 1: # 16K only
            SetPROM_16K_Bank( 4, 0 )
            SetPROM_16K_Bank( 6, 0 )
            
        elif PROM_16K_SIZE == 2:	#// 32K
            SetPROM_32K_Bank( 0,1,2,3 )
        #print "RESET SUCCESS MAPPER ", self.Mapper










        
