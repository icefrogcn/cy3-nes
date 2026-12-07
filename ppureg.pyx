# -*- coding: UTF-8 -*-
import time

from libc.string cimport memcpy, memset

from mmu cimport *
from ppureg cimport *

#PPU Control Register #1	PPU #0
cdef unsigned char PPU_VBLANK_BIT = 0x80
cdef unsigned char PPU_SPHIT_BIT = 0x40
cdef unsigned char PPU_SP16_BIT = 0x20
cdef unsigned char PPU_BGTBL_BIT = 0x10
cdef unsigned char PPU_SPTBL_BIT = 0x08
cdef unsigned char PPU_INC32_BIT = 0x04
cdef unsigned char PPU_NAMETBL_BIT = 0x03

#PPU Control Register #2	PPU #1
cdef unsigned char PPU_BGCOLOR_BIT=0xE0
cdef unsigned char PPU_SPDISP_BIT=0x10
cdef unsigned char PPU_BGDISP_BIT=0x08
cdef unsigned char PPU_SPCLIP_BIT=0x04
cdef unsigned char PPU_BGCLIP_BIT=0x02
cdef unsigned char PPU_COLORMODE_BIT=0x01

#PPU Status Register		PPU #2
cdef unsigned char PPU_VBLANK_FLAG=0x80
cdef unsigned char PPU_SPHIT_FLAG=0x40
cdef unsigned char PPU_SPMAX_FLAG=0x20
cdef unsigned char PPU_WENABLE_FLAG=0x10

#SPRITE Attribute
cdef unsigned char SP_VMIRROR_BIT=0x80
cdef unsigned char SP_HMIRROR_BIT=0x40
cdef unsigned char SP_PRIORITY_BIT=0x20
cdef unsigned char SP_COLOR_BIT=0x03

ctypedef struct LOOPY:
    unsigned short x
    unsigned short v
    unsigned short t
    unsigned short y
    unsigned short shift

cdef LOOPY loopy

cdef class PPUR(object):
    
    def __init__(self,nes):
        self.nes = nes
        self.reg = nes.MMU.PPUREG
        self.PPU56Toggle = 0
       
        #self.PPU_ADDR_INC = 0

        self.PPU7_Temp = 0xFF

        self.HScroll = 0
        self.vScroll = 0
        
    def LOOPY(self):
        return loopy
    @property
    def VRAM(self):
        return VRAM 

    @property
    def SpriteRAM(self):
        return SpriteRAM
    @property
    def Palettes(self):
        return Palettes 

    @property
    def PPU_MEM_BANK(self):
        return PPU_MEM_BANK
    def DumpBank(self, int bi, int start, int count):
        cdef int i
        return [PPU_MEM_BANK[bi][start+i] for i in range(count)]
    @property
    def PPU_MEM_TYPE(self):
        return PPU_MEM_TYPE
    
    cpdef reset(self):
        memset(&PPUREG,0,4)
        memset(&loopy,0x00,sizeof(loopy))
        self.PPU56Toggle = 0
        self.PPU7_Temp = 0x00

        
    cdef BYTE read(self,WORD address):
        cdef BYTE addr
        addr = address & 0xFF
        cdef BYTE data
        if addr == 0x02:
            #print(( "2002 RD L:%3d C:%8d\n", ScanlineNo, nes->cpu->GetTotalCycles() ))
            data = PPUREG[2] 
            self.PPU56Toggle = 0   # clear toggle
            PPUREG[2] &= 0x7F     # cleared vblank after reading $2002  ~self.bit.PPU_VBLANK_FLAG
        
        elif addr == 0x04:
            data = SpriteRAM[PPUREG[3]]
            PPUREG[3] += 1
            #PPUREG[3] &= 0xFF
        
        elif addr == 0x07:
            data = self.PPUDATA()
            #return self.PPUDATA()
        else:
            '2000,2001,2003,2005,2006'
            data = self.PPU7_Temp
        
        return data
        
    cdef void write(self, WORD address, BYTE value):
        #print( "PPU w", hex(address), value)
        addr = address & 0xFF
        if addr == 0:               
            ' NT t:0001100 00000000 = d:00000011  '
            loopy.t = (loopy.t & 0xF3FF)|((value & 0x03)<<10)
            #self.PPUCTRL = value
            if((value & 0x80) and (not (PPUREG[0] & 0x80)) and (PPUREG[2] & 0x80) ):
                self.nes.CPU.NMI()
            
            PPUREG[0] = value
            
        elif addr == 0x01:
            #self.PPUMASK = value
            PPUREG[1] = value
            
        elif addr == 0x02:
            pass
        elif addr == 0x03:
            #self.OAMADDR = value
            PPUREG[3] = value
            
        elif addr == 0x04:
            SpriteRAM[PPUREG[3]] = value
            PPUREG[3] = (PPUREG[3] + 1) #& 0xFF
        elif addr == 0x05:
            self.PPUSCROLL_W(value)
        elif addr == 0x06:
            self.PPUADDR_W(value)
        elif addr == 0x07:
            self.PPUDATA_W(value)
        elif addr == 0x14:
            self.OAMDMA_W(value)

       
    @property       #2000
    def PPUCTRL(self):
        return PPUREG[0]

    @property       #2001
    def PPUMASK(self):
        return PPUREG[1]
    
    @property
    def PPUSTATUS(self):        #2002
        #ret = self.reg[2] # Only Read
        return PPUREG[2]
       
    'SPR-RAM Address Register(W)'
    @property
    def OAMADDR(self):          #2003
        return PPUREG[3]
    
    cdef BYTE ScrollToggle(self): #AddressIsHi #$2005-$2006 Toggle PPU56Toggle
        temp = self.PPU56Toggle
        self.PPU56Toggle = 0 if self.PPU56Toggle else 1
        return temp
       

    cdef void PPUSCROLL_W(self,BYTE value):#2005
        if self.ScrollToggle():       #w2
            self.vScroll = value
            'tile Y t: 00000011 11100000 = d:11111000'
            loopy.t = (loopy.t & 0xFC1F)|(((<WORD>value) & 0xF8) << 2)
            'scroll offset Y t:01110000 00000000 = d:00000111'
            loopy.t = (loopy.t & 0x8FFF)|(((<WORD>value) & 0x07) << 12)            
        else:                       #w1
            self.HScroll = value
            'tile X t: 00000000 00011111 = d:11111000'
            loopy.t = (loopy.t & 0xFFE0)|((<WORD>value) >> 3)
            'scroll offset X x = d:00000111'
            loopy.x = value & 0x07
    
    cdef void PPUADDR_W(self, BYTE value):  #2006 W
        if self.ScrollToggle():   #w2
            't:00000000 11111111 = d:11111111'
            loopy.t = (loopy.t & 0xFF00) | <WORD>value
            'v = t'
            loopy.v = loopy.t
        else:                   #w1
            't:00111111 00000000 = d:00111111'
            't:11000000 00000000 = 0'
            loopy.t = (loopy.t & 0x00FF)|(((<WORD>value) & 0x3F) << 8)
        
    #@property
    cdef BYTE PPUDATA(self):          #2007 R
        cdef BYTE data
        data = self.PPU7_Temp
        cdef WORD addr 
        addr = loopy.v & 0x3FFF
        loopy.v += self.PPU_ADDR_INC()
        if(addr >= 0x3000):
            if addr >= 0x3F00:
                data &= 0x3F
                return Palettes[addr & 0x1F]
            addr &= 0xEFFF


        self.PPU7_Temp = PPU_MEM_BANK[addr>>10][addr&0x03FF]
        
        return data
    
    cdef void PPUDATA_W(self, BYTE value):  #2007 W
        cdef WORD vaddr
        vaddr = loopy.v & 0x3FFF

        loopy.v += self.PPU_ADDR_INC()
        if vaddr >= 0x3000:
            if vaddr >= 0x3F00:
                value &= 0x3F
                if vaddr & 0xF == 0:
                    Palettes[0x0] = Palettes[0x10] = value
                elif vaddr & 0x10 == 0:
                    Palettes[vaddr & 0xF] = value #BG
                else:
                    Palettes[vaddr & 0x1F] = value #SP
                Palettes[0x04] = Palettes[0x08] = Palettes[0x0C] = Palettes[0x00]
                Palettes[0x10] = Palettes[0x14] = Palettes[0x18] = Palettes[0x1C] = Palettes[0x00]
                return
            vaddr &=0xEFFF
        
        
        if PPU_MEM_TYPE[vaddr>>10] > 0x00: #VRAM/CRAM
           PPU_MEM_BANK[vaddr>>10][vaddr&0x03FF] = value
            

    #@property
    cdef void OAMDMA_W(self, BYTE value):
        #print('Batch Sprite copy')
        cdef WORD addr = value << 8
        addr &= 0x7FF
        cdef BYTE i
        memcpy(&SpriteRAM[0], &RAM[addr],0x100)
        #for i in range(0x100):
         #   SpriteRAM[i] = self.nes.Read(addr+i)
        #SpriteRAM[0:0x100] = RAM[0][value * 0x100:value * 0x100 + 0x100]


    
    

    
    
    
    








        
