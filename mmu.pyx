#cython: language=c++
#cython: language_level=3

cdef BYTE VRAM_HMIRROR = 0x00	#Horizontal
cdef BYTE VRAM_VMIRROR = 0x01	# Virtical
cdef BYTE VRAM_MIRROR4 = 0x02	# All screen
cdef BYTE VRAM_MIRROR4L = 0x03	# PA10 L屌掕 $2000-$23FF偺儈儔乕
cdef BYTE VRAM_MIRROR4H = 0x04	# PA10 H屌掕 $2400-$27FF偺儈儔乕

import numpy as np

import cython
import array
from libc.stdlib cimport malloc, free
from libc.string cimport memcpy, memset

from mmu cimport *
from rom cimport ROM

cpdef ROM LoadROM(str filename):
    rom = ROM(filename)

    global PROM 
    PROM = rom.GetPROM()
    #print("PROM",PROM)
    global VROM 
    VROM = rom.GetVROM()

    #memset(PROM_8K_SIZE, rom.PROM_8K_SIZE, sizeof(PROM_8K_SIZE))
    global PROM_8K_SIZE,PROM_16K_SIZE,PROM_32K_SIZE
    PROM_8K_SIZE  = rom.GetPROM_SIZE() * 2
    PROM_16K_SIZE = rom.GetPROM_SIZE()
    PROM_32K_SIZE = <unsigned char>(rom.GetPROM_SIZE() / 2)

    global VROM_1K_SIZE,VROM_2K_SIZE,VROM_4K_SIZE,VROM_8K_SIZE
    VROM_1K_SIZE = rom.GetVROM_SIZE() * 8
    VROM_2K_SIZE = rom.GetVROM_SIZE() * 4
    VROM_4K_SIZE = rom.GetVROM_SIZE() * 2
    VROM_8K_SIZE = rom.GetVROM_SIZE()
    
    global Mapper
    Mapper = rom.Mapper
    
    showGlobal()
    return rom
   
def showGlobal():
    #print(f"PROM:{PROM}")
    #print(f"VROM:{VROM}")
    print(f"PROM_8K_SIZE:{PROM_8K_SIZE}")

def showRAM():
    print(RAM)
def RAMsize():
    print(sizeof(RAM))

cpdef void MemoryInitial():
    NesSub_MemoryInitial()

cdef void MMUreset():
    memset(&RAM[0],0,sizeof(RAM))
    memset(&CRAM[0],0,sizeof(CRAM))
    memset(&VRAM[0],0,sizeof(VRAM))
    
    memset(&SpriteRAM[0],0,sizeof(SpriteRAM))
    memset(&Palettes[0],0,sizeof(Palettes))
    
    memset(&CPUREG[0],0,sizeof(CPUREG))
    memset(&PPUREG[0],0,sizeof(PPUREG))

    memset(&ChannelWrite[0],0,sizeof(ChannelWrite))
    memset(&SoundWrite[0],0,sizeof(SoundWrite))
    
cdef void NesSub_MemoryInitial():
    MMUreset()
    
    global PROM_8K_SIZE,PROM_16K_SIZE,PROM_32K_SIZE
    PROM_8K_SIZE = PROM_16K_SIZE = PROM_32K_SIZE = 1
    
    global VROM_1K_SIZE,VROM_2K_SIZE,VROM_4K_SIZE,VROM_8K_SIZE
    VROM_1K_SIZE = VROM_2K_SIZE = VROM_4K_SIZE = VROM_8K_SIZE = 1
    
    cdef int i
    for i in range(8):
        CPU_MEM_BANK[i] = NULL#&RAM[i][0]
        CPU_MEM_TYPE[i] = 0 #BANKTYPE_ROM
        CPU_MEM_PAGE[i] = 0

    SetPROM_Bank( 0, &RAM[0], 0xFF ) #BANKTYPE_RAM
    SetPROM_Bank( 3, &WRAM[0], 0xFF ) #BANKTYPE_RAM
    
    SetPROM_Bank( 1, &XRAM[0], 0 ) #BANKTYPE_ROM
    SetPROM_Bank( 2, &XRAM[0], 0 ) #BANKTYPE_ROM

cdef void SetPROM_Bank(unsigned char page, unsigned char* ptr, unsigned char mem_type ):
    CPU_MEM_BANK[page] = ptr
    CPU_MEM_TYPE[page] = mem_type
    CPU_MEM_PAGE[page] = 0

    
cdef void SetPROM_8K_Bank(char page, int bank):
    #print(f"SetPROM PROM_8K_SIZE:{PROM_8K_SIZE}",page)
    if PROM_8K_SIZE>0:
        bank %= PROM_8K_SIZE
        #memcpy(&RAM[page][0], PROM + 0x2000*bank, 0x2000)
        CPU_MEM_BANK[page] = PROM + 0x2000*bank
        CPU_MEM_TYPE[page] = 0 #BANKTYPE_ROM
        CPU_MEM_PAGE[page] = bank

    
cdef void SetPROM_16K_Bank(char page, int bank):
    SetPROM_8K_Bank( page+0, bank*2+0 )
    SetPROM_8K_Bank( page+1, bank*2+1 )
    
cdef void SetPROM_32K_Bank0(int bank):
    SetPROM_8K_Bank( 4, bank*4+0 )
    SetPROM_8K_Bank( 5, bank*4+1 )
    SetPROM_8K_Bank( 6, bank*4+2 )
    SetPROM_8K_Bank( 7, bank*4+3 )
    
cdef void SetPROM_32K_Bank( int bank0, int bank1, int bank2, int bank3 ):
    #print(f"SetPROM PROM_32K_SIZE:{PROM_8K_SIZE}")
    SetPROM_8K_Bank( 4, bank0 )
    SetPROM_8K_Bank( 5, bank1 )
    SetPROM_8K_Bank( 6, bank2 )
    SetPROM_8K_Bank( 7, bank3 )    

cdef void SetCRAM_8K_Bank(INT bank):
    cdef int i
    for i in range(8):
        SetCRAM_1K_Bank( i, bank * 8 + i )
        


cdef void SetCRAM_1K_Bank(BYTE page, INT bank):
    #print("Set PPU bank CRAM",page)
    bank &= 0x1F
    ptr = 0x0400 * bank
    PPU_MEM_BANK[page] = &CRAM[ptr]
    PPU_MEM_TYPE[page] = 0x01
    #print(self.PPU_MEM_BANK[page],bank)

cdef void SetVROM_1K_Bank( unsigned char page, INT bank ):
    #print("Set PPU bank VROM",page)
    bank %= VROM_1K_SIZE
    PPU_MEM_BANK[page] = VROM+0x0400*bank
    PPU_MEM_TYPE[page] = 0x00  #BANKTYPE_VROM
    PPU_MEM_PAGE[page] = bank


cdef void SetVROM_8K_Bank0(INT bank):
    cdef int i
    for i in range(8):
        SetVROM_1K_Bank( i, bank * 8 + i )

cdef void SetVROM_8K_Bank(INT bank0, INT bank1, INT bank2, INT bank3, INT bank4, INT bank5, INT bank6, INT bank7 ):
    #print(f"SetVROM VROM_8K_SIZE:{PROM_8K_SIZE}")
    SetVROM_1K_Bank( 0, bank0)
    SetVROM_1K_Bank( 1, bank1)
    SetVROM_1K_Bank( 2, bank2)
    SetVROM_1K_Bank( 3, bank3)
    SetVROM_1K_Bank( 4, bank4)
    SetVROM_1K_Bank( 5, bank5)
    SetVROM_1K_Bank( 6, bank6)
    SetVROM_1K_Bank( 7, bank7)

        

cdef void SetVROM_4K_Bank(BYTE page, INT bank):
        SetVROM_1K_Bank( page+0, bank*4+0 );
        SetVROM_1K_Bank( page+1, bank*4+1 );
        SetVROM_1K_Bank( page+2, bank*4+2 );
        SetVROM_1K_Bank( page+3, bank*4+3 );

cdef void SetVROM_2K_Bank(BYTE page, INT bank):
        SetVROM_1K_Bank( page+0, bank*2+0 )
        SetVROM_1K_Bank( page+1, bank*2+1 )

cdef void SetVRAM_1K_Bank(BYTE page, INT bank):
        #print("Set PPU bank VRAM",page)
        bank &= 0x3
        ptr = 0x0400 * bank
        PPU_MEM_BANK[page] = &VRAM[ptr]
        PPU_MEM_TYPE[page] = 0x80


cdef void SetVRAM_Bank(INT bank0, INT bank1, INT bank2, INT bank3 ):
        SetVRAM_1K_Bank(  8, bank0 )
        SetVRAM_1K_Bank(  9, bank1 )
        SetVRAM_1K_Bank( 10, bank2 )
        SetVRAM_1K_Bank( 11, bank3 )
        
cdef void SetVRAM_Mirror(INT Mirror):
        if Mirror == 0:#VRAM_HMIRROR:
            SetVRAM_Bank( 0, 0, 1, 1 )
			
        elif Mirror == 1:#VRAM_VMIRROR:
            SetVRAM_Bank( 0, 1, 0, 1 )
			
        elif Mirror == 3:#VRAM_MIRROR4L:
            SetVRAM_Bank( 0, 0, 0, 0 )
			
        elif Mirror == 4:#VRAM_MIRROR4H:
            SetVRAM_Bank( 1, 1, 1, 1 )
			
        elif Mirror == 2:#VRAM_MIRROR4:
            SetVRAM_Bank( 0, 1, 2, 3 )
#RAM =  <unsigned char *>malloc(sizeof(RAM))



cdef class MMU(object):
    def __init__(self):
        self.RAM = RAM
        self.WRAM = WRAM
        self.CRAM = CRAM
        self.VRAM = VRAM
        self.CPU_MEM_BANK = CPU_MEM_BANK
        
        self.PPU_MEM_BANK = PPU_MEM_BANK
        self.PPU_MEM_TYPE = PPU_MEM_TYPE
        
        self.SpriteRAM = SpriteRAM
        self.Palettes = Palettes

        self.CPUREG = CPUREG
        self.PPUREG = PPUREG
        
        self.NTArray = np.zeros((720, 768),np.uint8)
        #mmu.NT_BANK = List([np.zeros((240, 256),np.uint8) for i in range(4)])
        #mmu.NT_BANK = List.empty_list(u1[:,::1])

        self.ChannelWrite = ChannelWrite
        self.SoundWrite = SoundWrite
        self.APUbuffer = np.zeros((0x40, 3),np.uint16)
        self.APUoffset = 0
        self.exsound_select = 0

    def MMU(self,filename):
        self.ROM = LoadROM(filename)

    def Mapper(self):
        return Mapper
        
    def showRAM(self):
        print(self.RAM)

    #def reset(self):

    cpdef unsigned char read(self,unsigned short addr):
        #print("MMU read", hex(addr))
        return CPU_MEM_BANK[addr>>13][addr & 0x1FFF]
        #return RAM[addr>>13][addr & 0x1FFF]
        #return self.RAM[addr>>13][addr & 0x1FFF]
    
    

