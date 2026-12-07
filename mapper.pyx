# -*- coding: UTF-8 -*-

''' Functions for emulating MAPPER. 
'''
from mmu cimport *
cdef class MAPPER(object):
    
    
    
    def __init__(self):
        #self.MMU = MMU
        print('mapper father')

        
    @property
    def ROM(self):
        return 0

    @property
    def Mapper(self):
        return Mapper

    @property
    def RenderMethod(self):
        return 0

    cpdef void reset(self):

        print('reset mapper',self.Mapper)

    cdef void Write(self, unsigned short address, unsigned char data):#$8000-$FFFF Memory write
        print('Write mapper',self.Mapper)
        pass
            
    cpdef unsigned char Read(self, unsigned short address):#$8000-$FFFF Memory read(Dummy)
        print(f'Read mapper {self.Mapper}',hex(address))
        return CPU_MEM_BANK[address>>13][address&0x1FFF]
        

    cpdef unsigned char ReadLow(self, unsigned short address):#$4100-$7FFF Lower Memory read
        #print('ReadLow mapper')
        # $4100-$5FFF maps to XRAM (page 2, set in NesSub_MemoryInitial).
        # Games such as tun2fix.nes (mapper 4) keep variables and uploaded
        # code there; reading must come from the same backing store as writes.
        if address >= 0x4100 and address <= 0x7FFF:
            return CPU_MEM_BANK[address>>13][address&0x1FFF]
        return <BYTE>(address>>8)
        
    cpdef void WriteLow(self, unsigned short address, unsigned char data): #$4100-$7FFF Lower Memory write
        #print('WriteLow mapper')
        # $4100-$5FFF is writable XRAM, not open bus / ROM.
        if address >= 0x4100 and address <= 0x7FFF:
            CPU_MEM_BANK[address>>13][address&0x1FFF] = data
    
    cpdef unsigned char ExRead(self, unsigned short address): #$4018-$40FF Extention register read/write
        print('ExRead mapper')
        return 0
        
    cpdef void ExWrite(self, unsigned short address, unsigned char data ):
        print('ExWrite mapper')
        
    cpdef unsigned char Clock(self,unsigned short cycles):
        return 0

    # 【已移除】曾在这里添加 cpdef void A12Clock(BYTE a12) 空实现，与 mapper.pxd 的声明配套。
    # 因 MAPPER 是 cdef class，新增 cpdef 方法会改变基类 vtable / 对象布局，导致未同步
    # 重编的 mapper000/001/002/019/023/073 等 .pyd 运行时 SIGSEGV，故连同声明一并移除。
    # 修改前：无此方法；修改后：仍无此方法（A12 等效边沿由 mapper004.HSync 自行处理）。

    
    cpdef unsigned char HSync(self, WORD scanline, BYTE ppuShow ):
        return 0

cdef unsigned char ReadLow(unsigned short address):#$4100-$7FFF Lower Memory read
    # $4100-$5FFF maps to XRAM (page 2); keep in sync with MAPPER.ReadLow.
    if address >= 0x4100 and address <= 0x7FFF:
        return CPU_MEM_BANK[address>>13][address&0x1FFF]
    return <BYTE>(address>>8)
        
cdef void WriteLow(unsigned short address, unsigned char data): #$4100-$7FFF Lower Memory write
    #print('WriteLow mapper')
    # $4100-$5FFF maps to writable XRAM; keep in sync with MAPPER.WriteLow.
    if address >= 0x4100 and address <= 0x7FFF:
        CPU_MEM_BANK[address>>13][address&0x1FFF] = data
    



        
