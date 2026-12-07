#cython: language=c++
#cython: language_level=3

from mmu cimport *#SetPROM_32K_Bank,PROM_8K_SIZE
from mapper cimport MAPPER 
from nes cimport NES

#Mapper002 UNROM


cdef class MAPPER002(MAPPER):
    cdef NES nes
    cdef unsigned char RenderMethod

    
    def __init__(self,nes):
        self.nes = nes
        self.RenderMethod = 0

    @property
    def Mapper(self):
        return 2
    
    cpdef void reset(self):
        SetPROM_32K_Bank(0, 1, PROM_8K_SIZE - 2, PROM_8K_SIZE - 1)

        patch = 0
    cdef void Write(self, WORD addr,BYTE data):#$8000-$FFFF Memory write
        SetPROM_16K_Bank(4, data )













        
