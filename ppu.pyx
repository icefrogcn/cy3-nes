#cython: language=c++
#cython: language_level=3

cimport cython
from libc.string cimport memcpy,memset
from cpython.array cimport array,clone
from cython.parallel import prange,parallel

import numpy as np
#cimport numpy as np

#自定义类
from deco import *

from mmu cimport *
from ppureg cimport *
from ppu cimport *
# 修改前/修改后：本文件最终无有效改动。插桩期曾在此 import MAPPER 并在 BG/SPR 取址处
# 调用 MAPPER.A12Clock()，验证发现 IRQ 会晚约 100 行、产生乱码横带，已整段回退并删除该 import。
# （A12Clock 接口本身也已从 MAPPER 基类移除：新增 cpdef 会改变 vtable，使其他 mapper 段错误。）

#from pal import BGRpal



    
cdef BYTE[192] m_Pal_VNES = [
	0x7F, 0x7F, 0x7F, 0x20, 0x00, 0xB0, 0x28, 0x00, 0xB8, 0x60, 0x10, 0xA0, 0x98, 0x20, 0x78, 0xB0,
	0x10, 0x30, 0xA0, 0x30, 0x00, 0x78, 0x40, 0x00, 0x48, 0x58, 0x00, 0x38, 0x68, 0x00, 0x38, 0x6C,
	0x00, 0x30, 0x60, 0x40, 0x30, 0x50, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,

	0xBC, 0xBC, 0xBC, 0x40, 0x60, 0xF8, 0x40, 0x40, 0xFF, 0x90, 0x40, 0xF0, 0xD8, 0x40, 0xC0, 0xD8,
	0x40, 0x60, 0xE0, 0x50, 0x00, 0xC0, 0x70, 0x00, 0x88, 0x88, 0x00, 0x50, 0xA0, 0x00, 0x48, 0xA8,
	0x10, 0x48, 0xA0, 0x68, 0x40, 0x90, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,

	0xFF, 0xFF, 0xFF, 0x60, 0xA0, 0xFF, 0x50, 0x80, 0xFF, 0xA0, 0x70, 0xFF, 0xF0, 0x60, 0xFF, 0xFF,
	0x60, 0xB0, 0xFF, 0x78, 0x30, 0xFF, 0xA0, 0x00, 0xE8, 0xD0, 0x20, 0x98, 0xE8, 0x00, 0x70, 0xF0,
	0x40, 0x70, 0xE0, 0x90, 0x60, 0xD0, 0xE0, 0x60, 0x60, 0x60, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,

	0xFF, 0xFF, 0xFF, 0x90, 0xD0, 0xFF, 0xA0, 0xB8, 0xFF, 0xC0, 0xB0, 0xFF, 0xE0, 0xB0, 0xFF, 0xFF,
	0xB8, 0xE8, 0xFF, 0xC8, 0xB8, 0xFF, 0xD8, 0xA0, 0xFF, 0xF0, 0x90, 0xC8, 0xF0, 0x80, 0xA0, 0xF0,
	0xA0, 0xA0, 0xFF, 0xC8, 0xA0, 0xFF, 0xF0, 0xA0, 0xA0, 0xA0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]

cdef LPBYTE lpPal_VNES = &m_Pal_VNES[0]
ctypedef struct RGB:
    BYTE r
    BYTE g
    BYTE b

cdef RGB[64] m_PaletteBuf

memcpy(&m_PaletteBuf[0], m_Pal_VNES, sizeof(m_Pal_VNES))
cdef RGB* lpPALBUF = &m_PaletteBuf[0]

#cdef BYTE* lpPal
#if not lpPal:
#    lpPal = <BYTE*>malloc(64*3)
#    if lpPal:
#        memset(<BYTE*>lpPal, 0, 64*3)   
#    else:
#        print('lpPal Fail')
cdef BYTE[64][3] Pal
cdef BYTE[:,::1] m_lpPal = Pal
#memcpy(&m_Pal[0][0], m_Pal_VNES, sizeof(m_Pal_VNES))

cdef enum:
    SCREEN_WIDTH = 256 + 16
    SCREEN_HEIGHT = 240

cdef enum:
    RENDER_WIDTH = 256
    RENDER_HEIGHT = SCREEN_HEIGHT

cdef LPBYTE lpScanline

cdef BYTE* lpScreen
cdef BYTE[::1] m_lpScreen
if not lpScreen:
    lpScreen = <BYTE*>malloc(SCREEN_WIDTH * SCREEN_HEIGHT)
    if lpScreen:
        memset(lpScreen, 0x0, SCREEN_WIDTH * SCREEN_HEIGHT) 
        m_lpScreen = <BYTE[:SCREEN_HEIGHT * SCREEN_WIDTH]>lpScreen
    else:
        print('lpScreen Fail')
    

#RGBpal = np.array([[m_Pal_VNES[i],m_Pal_VNES[i+1],m_Pal_VNES[i+2]] for i in range(0,len(m_Pal_VNES),3)],dtype=np.uint8)

cdef BYTE* lpScreenblit
cdef BYTE[::1] m_lpScreenblit
if not lpScreenblit:
    lpScreenblit = <BYTE*>malloc(RENDER_WIDTH * RENDER_HEIGHT * 3)
    if lpScreenblit:
        memset(<BYTE*>lpScreenblit, 0x40, RENDER_WIDTH * RENDER_HEIGHT * 3)   
        m_lpScreenblit = <BYTE[:RENDER_WIDTH * RENDER_HEIGHT * 3]>lpScreenblit
    else:
        print('lpScreenblit Fail')

cdef BYTE* lpBit2Rev
cdef BYTE[::1] m_Bit2Rev
if not lpBit2Rev:
    lpBit2Rev = <BYTE*>malloc(256)
    m_Bit2Rev = <BYTE[:256]>lpBit2Rev
    memset(lpBit2Rev, 0x00, 256) 

cdef BYTE* lpBGwrite
cdef BYTE[::1] m_BGwrite
if not lpBGwrite:
    lpBGwrite = <BYTE*>malloc(33+1)
    m_BGwrite = <BYTE[:34]>lpBGwrite
    memset(lpBGwrite, 0x00, 34) 
    
cdef BYTE* lpSPwrite
cdef BYTE[::1] m_SPwrite
if not lpSPwrite:
    lpSPwrite = <BYTE*>malloc(33+1)
    m_SPwrite = <BYTE[:34]>lpSPwrite
    memset(lpSPwrite, 0x00, 34) 
    
cdef BYTE* lpNameTable
cdef BYTE[::1] m_lpNameTable
if not lpNameTable:
    lpNameTable = <BYTE*>malloc(RENDER_WIDTH * SCREEN_HEIGHT * 4)
    if lpNameTable:
        memset(lpNameTable, 0x0, RENDER_WIDTH * SCREEN_HEIGHT * 4) 
        m_lpNameTable = <BYTE[:SCREEN_HEIGHT * RENDER_WIDTH * 4]>lpNameTable
    else:
        print('lpNameTable Fail')

cdef BYTE* lpNTwrite
cdef BYTE[::1] m_NTwrite
if not lpNTwrite:
    lpNTwrite = <BYTE*>malloc(64+1)
    m_NTwrite = <BYTE[:65]>lpNTwrite
    memset(lpNTwrite, 0x00, 65)         

from renderer import lookup_l,lookup_h,lookup_NtAt
     

#PPU Control Register #1	PPU #0
cdef BYTE PPU_VBLANK_BIT = 0x80
cdef BYTE PPU_SPHIT_BIT = 0x40
cdef BYTE PPU_SP16_BIT = 0x20
cdef BYTE PPU_BGTBL_BIT = 0x10
cdef BYTE PPU_SPTBL_BIT = 0x08
cdef BYTE PPU_INC32_BIT = 0x04
cdef BYTE PPU_NAMETBL_BIT = 0x03

#PPU Control Register #2	PPU #1
cdef BYTE PPU_BGCOLOR_BIT=0xE0
cdef BYTE PPU_SPDISP_BIT=0x10
cdef BYTE PPU_BGDISP_BIT=0x08
cdef BYTE PPU_SPCLIP_BIT=0x04
cdef BYTE PPU_BGCLIP_BIT=0x02
cdef BYTE PPU_COLORMODE_BIT=0x01

#PPU Status Register		PPU #2
cdef BYTE PPU_VBLANK_FLAG=0x80
cdef BYTE PPU_SPHIT_FLAG=0x40
cdef BYTE PPU_SPMAX_FLAG=0x20
cdef BYTE PPU_WENABLE_FLAG=0x10

#SPRITE Attribute
cdef BYTE SP_VMIRROR_BIT=0x80
cdef BYTE SP_HMIRROR_BIT=0x40
cdef BYTE SP_PRIORITY_BIT=0x20
cdef BYTE SP_COLOR_BIT=0x03

#@jitclass
cdef class PPU(object):


    def __init__(self, ppureg):
        self.reg = ppureg

        
        self.CurrentLine = 0 
        
        self.scX = 0
        self.scY = 0

        for i in range(0x100):
            m= 0x80
            c=0
            for j in range(8):
                if i&(1<<j):
                    c |= m
                m >>= 1
            lpBit2Rev[i] = c
        #self.lpScreen = &m_lpScreen[0]
        
        print('m_lpScreen', m_lpScreen, m_lpScreen.shape[0])
        #print('lpScreenblit', lpScreenblit, lpScreenblit.shape[0])
        self.PatternTableTiles = np.zeros((0x2000 >> 4, 8, 8),np.uint8)
        #self.Pal        = np.array([[m_Pal_VNES[i],m_Pal_VNES[i+1],m_Pal_VNES[i+2]] for i in range(0,len(m_Pal_VNES),3)],dtype=np.uint8)
        #memset(#)

        self.ScreenArray = &ScreenArray[0][0]
        self.ScreenBuffer = &ScreenBuffer[0][0][0]#np.zeros((240, 256, 3),np.uint8)
        self.gletBuffer = np.zeros((240, 256, 3),np.uint8)
        self.ATarray = np.zeros((256, 256),np.uint8)
        #self.NT_BANK = List([np.zeros((240, 256),np.uint8) for i in range(4)])

        self.PalBuffer = np.zeros((0x1,0x20, 3),np.uint8)
        self.SPBuffer = np.zeros((0x10,0x8*64, 3),np.uint8)
        #self.PTBuffer = np.zeros((128, 384, 3),np.uint8)
        self.NTBuffer = np.zeros((480, 512, 3),np.uint8)
        
        #self.BGPAL = [0] * 0x10
        #self.SPRPAL = [0] * 0x10
        
        self.Running = 1
        
        self.render = 1

        self.tilebased = 0
        
        self.ScanlineSPHit = np.zeros(257, np.uint8)

        self.showNT = self.showPT = 0

    #def ScreenBuffer(self):
    #    return ScreenBuffer
    def lpScreen(self):
        return &lpScreen[0]
    def m_lpScreen(self):
        return m_lpScreen
    
    def lpScreenblit(self):
        return lpScreenblit
    def m_lpScreenblit(self):
        return m_lpScreenblit
    #def m_Screenblit(self):
    #    return m_Screenblit
    
    def m_PaletteBuf(self):
        return m_PaletteBuf
    def m_Palette(self, BYTE index):
        cdef long ret
        memcpy(&ret,&m_PaletteBuf[index],sizeof(m_PaletteBuf[index]))
        #memcpy(ret,Pal[index*3],3)
        return ret
    
    def Palettes(self):
        return Palettes
    def m_lpPal(self):
        return m_lpPal
    def Pal(self):
        return Pal
    #def Palettes(self):
    #    return Palettes
    @property
    def bit(self):
        return 0
    @property
    def MMU(self):
        return self.reg.MMU
    @property
    def VRAM(self):
        return self.reg.VRAM
    @property
    def SpriteRAM(self):
        return SpriteRAM
    @property
    def SPRAM(self):
        return SpriteRAM
    
    
    @property
    def NTArray(self):
        return self.MMU.NTArray
    @property
    def NT_BANK(self):
        return self.MMU.NT_BANK


    @property
    def PPU_MEM_BANK(self):
        return self.reg.PPU_MEM_BANK
    @property
    def PPU_MEM_TYPE(self):
        return self.reg.PPU_MEM_TYPE

        
    @property
    def Mirroring(self):
        return 0 #self.ROM.Mirroring

    
    def pPPUinit(self,Running = 1,render = 1,debug = 0):
        self.Running = Running
        self.render = render
        #self.debug = debug
        
    def reset(self):
        #memset(&NTBuffer[0], 0, sizeof(NTBuffer))
        #memset(&PTBuffer[0], 0, sizeof(PTBuffer))
        memset(&m_lpScreen[0], 0x00, sizeof(m_lpScreen))
        memset(lpScreen, 0x00, sizeof(m_lpScreen))
        #memset(&lpScreenblit[0], 0x0, sizeof(lpScreenblit))
        
        memcpy(&m_lpPal[0][0], &m_Pal_VNES[0], sizeof(m_Pal_VNES))
        print(m_lpPal)
        self.reg.reset()
        



    @property
    def sp16(self):
        return self.reg.PPUCTRL & PPU_SP16_BIT

    @property
    def spH(self):
        return 0x10 if self.sp16 else 0x8

    
    cdef BYTE Read(self,WORD addr):
        return self.reg.read(addr)
        
    cdef void Write(self, WORD address, BYTE value):
        self.reg.write(address,value)

    cdef void VBlankStart(self):
        PPUREG[2] |= 0x80     #PPU_VBLANK_FLAG
        
    cdef void VBlankEnd(self):
        #PPUREG[2] = 0
        #self.reg.PPUSTATUS = 0
        PPUREG[2] &= ~0x80
        PPUREG[2] &= ~0x40    #PPU_SPHIT_FLAG
        


    @property
    def NTnum(self):
        #0 0yy NN YY YYY XXXXX
        return (loopy.v & 0b0000110000000000) >> 10

    @property
    def vScroll(self):
        return self.reg.vScroll
    @property
    def vRow(self):
        return (loopy.v & 0b0000001111100000) >> 5 
        #return (self.vScroll + self.CurrentLine - 1) >> 3
    @property
    def vCol(self):
        return loopy.v & 0b0000000000011111
        #return self.reg.vScroll
    @property
    def TileY(self):
        return loopy.y#(loopy.t >> 12) & 0x7
        #return (self.vScroll + self.CurrentLine - 1) & 0x7
    @property
    def TileX(self):
        return loopy.x  & 0x7
    @property
    def ATX(self):
        return self.TileX + ((self.vCol & 0x3) << 3)
        

    @property
    def NT_addr(self):
        return loopy.v & 0b0000001111111111

    @property
    def VRAM_BANK(self):
        return 8 | self.NTnum#((loopy.v & 0b0000110000000000) >> 10) ^ self.NTnum
        #return 8 | (self.NTnum ^ (0x2 if self.vRow > 30 else 0))

    @property
    def AT_addr(self):
        return 0x3C0 | ((loopy.v >> 4) & 0x38) | ((loopy.v >> 2) & 0x07)
        

    @property
    def RowNT(self):
        ptr = self.NT_addr
        drift = self.vCol
        return np.hstack((self.PPU_MEM_BANK[self.VRAM_BANK][ptr:ptr + 32 - drift],
                          self.PPU_MEM_BANK[self.VRAM_BANK ^ 1][ptr - drift:ptr + 1]))
        

    def GetPT_Tile_data(self,ptr):
        return self.PPU_MEM_BANK[(ptr>>6)][(ptr<<4) & 0x3F0 : ((ptr<<4)&0x3F0)+0x10]


    def NTTile(self,data):
        Tile = np.zeros((8, 8),np.uint8)
        for TileY in range(8):
            Tile[TileY] = lookup_l[data[TileY]] + lookup_h[data[TileY + 8]]
        return Tile

    @property
    def RowNTTiles(self):
        Tiles = np.zeros((8, 264),np.uint8)

        for i,ptr in enumerate(self.RowNT):
            Tiles[0:8, i<<3: (i<<3) + 8] = self.NTTile(self.GetPT_Tile_data(ptr | self.PPU_BGTBL_TILE_OFFSET))
        return Tiles

    def NTline(self,data,TileY):
        return np.add(lookup_l[data[TileY]],lookup_h[data[TileY + 8]])

    @property
    def RowNTline(self):
        line = np.zeros(264,np.uint8)
        TileY = self.TileY
        for i,ptr in enumerate(self.RowNT):
            line[i<<3: (i<<3) + 8] = self.NTline(self.GetPT_Tile_data(ptr | self.PPU_BGTBL_TILE_OFFSET),TileY)
            
        return line[self.TileX:self.TileX+256]
        #return [for i,ptr in enumerate(self.RowNT)][self.TileX:self.TileX+256]
        
    
    @property
    def RowAT(self):
        ptr = self.AT_addr
        drift = ptr & 7
        if drift:
            pass
        return np.hstack((self.PPU_MEM_BANK[self.VRAM_BANK][ptr:ptr + 8 - drift],
                        self.PPU_MEM_BANK[self.VRAM_BANK ^ 1][ptr - drift:ptr + 1]))
        
    
    def ATTile(self,data):
        Tile = np.zeros((8, 32),np.uint8)
        if self.vRow & 0b10:
            Tile[0:8,16:32] = (data & 0b11000000) >> 4
            Tile[0:8,0 :16] = (data & 0b00110000) >> 2
        else:
            Tile[0:8,16:32] = (data & 0b00001100)
            Tile[0:8,0 :16] = (data & 0b00000011) << 2

        return Tile

    @property        
    def RowATTiles(self):
        Tiles = np.zeros((8, 288),np.uint8)
        for i,data in enumerate(self.RowAT):
            if data:
                Tiles[0:8, i<<5: (i<<5) + 32] = self.ATTile(data)
        return Tiles

    def ATline(self,data):
        line = np.zeros(32,np.uint8)
        if self.vRow & 0b10:
            line[16:32] = (data & 0b11000000) >> 4
            line[0 :16] = (data & 0b00110000) >> 2
        else:
            line[16:32] = (data & 0b00001100)
            line[0 :16] = (data & 0b00000011) << 2

        return line

    @property        
    def RowATline(self):
        line = np.zeros(288,np.uint8)
        for i,data in enumerate(self.RowAT):
            if data:
                line[i<<5: (i<<5) + 32] = self.ATline(data)
        return line[self.ATX:self.ATX+256]
        
    cdef void RenderScanline(self,WORD scanline):
        self.CurrentLine = scanline
       
        if scanline == 0:
            pass
            
        elif self.render and scanline < 240:
            self.RenderBG(scanline)
            self.RenderSprites(scanline)

            
            

    cdef void RenderBG(self, WORD scanline):
        #cdef long blitoffset = scanline * SCREEN_WIDTH * 3
        cdef WORD offset = (240 - scanline) * SCREEN_WIDTH
        cdef LPBYTE	pScn #= lpScreen + offset+(8-loopy.shift)
        cdef LPBYTE	pNTBL
        cdef LPBYTE pBGw = lpBGwrite
        memset(pBGw, 0x00, 34) 
        
        cdef INT tileadr,attradr,attrsft
        cdef INT cache_tile = 0xFFFF0000
        cdef BYTE cache_attr = 0xFF
        cdef long ptr
        cdef long drift
        cdef long NTnum
        cdef long tileofs
        cdef BYTE c1,c2,chr_l,chr_h,attr

        cdef LPBYTE	pBGPAL #= &BGPAL[attr]
        
        cdef long x
        if not self.IsBGON():#  and (scanline & 7 == 1 or ):
            memset(lpScanline, Palettes[0x00], SCREEN_WIDTH)

        else:
            pScn = lpScanline+(8-loopy.shift)
            pBGw = lpBGwrite
            attradr = 0x23C0+(loopy.v&0x0C00)+((loopy.v&0x0380)>>4)
            
            ptr =    loopy.v & 0b0000001111111111 #&0x3FF
            drift =  loopy.v & 0b0000000000011111 #0x1F  ntbl_x
            NTnum = (loopy.v & 0b0000110000000000) >> 10
            ATaddr = 0x3C0 | ((loopy.v >> 4) & 0x38) | ((loopy.v >> 2) & 0x07)
            tileofs = (PPUREG[0]&PPU_BGTBL_BIT)<<8
            attrsft = (loopy.v&0x0040)>>4  #ntbladr = 0x2000+(loopy_v&0x0FFF)
            pNTBL = PPU_MEM_BANK[8 | NTnum]
            attradr &= 0x3FF
        
            for x in range(33):
                tileadr = tileofs + pNTBL[ptr&0x3FF] * 0x10 + loopy.y
                attr = (( pNTBL[attradr+(drift>>2)]>>((drift&2)+attrsft))&3)<<2
                
                if cache_tile == tileadr and cache_attr == attr:
                    (<DWORD*>&pScn[0])[0] = (<DWORD*>&(pScn-8)[0])[0]
                    (<DWORD*>&pScn[4])[0] = (<DWORD*>&(pScn-4)[0])[0]
                    (&pBGw[0])[0] =  (&pBGw[0-1])[0]
                    #pBGw[0] = (pBGw-1)[0]
                else:
                    cache_tile = tileadr
                    cache_attr = attr
                    #chr_l = lookup_l[PPU_MEM_BANK[tileadr>>10][ tileadr&0x03FF   ]]
                    #chr_h = lookup_h[PPU_MEM_BANK[tileadr>>10][(tileadr&0x03FF)+8]]
                    chr_l = PPU_MEM_BANK[tileadr>>10][ tileadr&0x03FF   ]
                    chr_h = PPU_MEM_BANK[tileadr>>10][(tileadr&0x03FF)+8]
                    pBGw[0] = chr_l|chr_h

                    pBGPAL = &Palettes[attr]
                    c1 = ((chr_l>>1)&0x55)|(chr_h&0xAA)
                    c2 = (chr_l&0x55)|((chr_h<<1)&0xAA)
                    
                    pScn[0]= pBGPAL[c1>>6]
                    pScn[1]= pBGPAL[c2>>6]
                    pScn[2]= pBGPAL[(c1>>4)&3]
                    pScn[3]= pBGPAL[(c2>>4)&3]
                    pScn[4]= pBGPAL[(c1>>2)&3]
                    pScn[5]= pBGPAL[(c2>>2)&3]
                    pScn[6]= pBGPAL[c1&3]
                    pScn[7]= pBGPAL[c2&3]

                    #pBGw[0]= c1>>6
                    #pBGw[1]= c2>>6
                    #pBGw[2]= (c1>>4)&3
                    #pBGw[3]= (c2>>4)&3
                    #pBGw[4]= (c1>>2)&3
                    #pBGw[5]= (c2>>2)&3
                    #pBGw[6]= c1&3
                    #pBGw[7]= c2&3
                    
                pScn += 8
                pBGw += 1
                
                drift += 1
                if drift == 32:
                    drift = 0
                    NTnum ^= 1
                    ptr ^= 0x41F
                    attradr = 0x03C0+((ptr&0x0380)>>4)
                    pNTBL = PPU_MEM_BANK[8 | NTnum]
                else:
                    ptr += 1
            '''   
            if 0 or not (PPUREG[1]&PPU_BGCLIP_BIT):
                pScn = lpScanline + 8
                pScn[0] = Palettes[0]
                pScn[1] = Palettes[0]
                pScn[2] = Palettes[0]
                pScn[3] = Palettes[0]
                pScn[4] = Palettes[0]
                pScn[5] = Palettes[0]
                pScn[6] = Palettes[0]
                pScn[7] = Palettes[0]'''
               
    cdef BYTE RenderSprites(self,WORD scanline):
        PPUREG[2] &=  ~0x20 #PPU_SPMAX_FLAG
        if not self.IsSPON():
            return 0
        #return
        
        cdef BYTE spmax = 0
        cdef short sp_Y,sp_X
        cdef WORD chr_index
        cdef BYTE c1,c2,chr_l,chr_h,attr
        cdef SPRITE* sp
        sp = <SPRITE*>&SpriteRAM[0]

        cdef LPBYTE	pSPPAL
        cdef LPBYTE	pScn
        cdef LPBYTE pBGw = lpBGwrite
        cdef LPBYTE pSPw = lpSPwrite
        cdef LPBYTE pBit2Rev = lpBit2Rev
        memset(pSPw, 0x00, 34) 

        cdef WORD BGpos,BGsft
        cdef BYTE BGmsk
        cdef BYTE SPpat
        
        if not (PPUREG[1]&PPU_SPCLIP_BIT):
            pSPw[0] = 0xFF

        cdef BYTE spH = 0x10 if PPUREG[0] & PPU_SP16_BIT else 0x8 #self.spH

        cdef BYTE sp_inx
        for sp_inx in range(63,-1,-1):
            #if spmax > 7:continue
            #if sp[sp_inx].y <= spH:continue
            sp_Y = scanline - sp[sp_inx].y - 1
            sp_X = sp[sp_inx].x
            #tileY = scanline - sp_Y
            if not(0 <= sp_Y < spH):continue
            
            if PPUREG[0] & PPU_SP16_BIT:
                chr_index = ((sp[sp_inx].tile & 1)<< 8) | ((sp[sp_inx].tile & 0xFE))
                if sp[sp_inx].attr & 0x80:     #垂直翻转
                    sp_Y ^= 7;chr_index ^= 1
                if (sp_Y & 8):chr_index ^= 1
            else:
                chr_index = sp[sp_inx].tile | <WORD>(PPUREG[0]&PPU_SPTBL_BIT)<<5
                if sp[sp_inx].attr & 0x80:     #垂直翻转
                    sp_Y ^= 7
            
            chr_index <<= 4
            chr_index += (sp_Y & 7)
            chr_l = PPU_MEM_BANK[(chr_index>>10)][ chr_index & 0x3FF]
            chr_h = PPU_MEM_BANK[(chr_index>>10)][(chr_index & 0x3FF)+8]
                                   
            if sp[sp_inx].attr & 0x40:         #左右翻转
                chr_l = lpBit2Rev[chr_l]
                chr_h = lpBit2Rev[chr_h]
            
            SPpat = chr_l|chr_h
                
            if sp_inx == 0 and (not (PPUREG[2] &  0x40)):#PPU_SPHIT_FLAG
                BGpos = ((sp_X &0xF8) + ((loopy.shift + (sp_X&7))&8))>>3
                BGsft = 8 - ((loopy.shift + sp_X)&7)
                BGmsk = ((<WORD>pBGw[BGpos+0]<<8)|<WORD>pBGw[BGpos+1])>>BGsft

                if(SPpat & BGmsk):
                    PPUREG[2] |= 0x40 #PPU_SPHIT_FLAG
            
            pSPPAL = &Palettes[(sp[sp_inx].attr & 0x03) << 2]+ 0x10

            pScn = lpScanline + sp_X + 8
                                          
            c1 = ((chr_l>>1)&0x55)|(chr_h&0xAA)
            c2 = (chr_l&0x55)|((chr_h<<1)&0xAA)
            if sp[sp_inx].attr & 0x20: #SP_PRIORITY_BIT:
                BGpos = ((sp_X &0xF8) + ((loopy.shift + (sp_X&7))&8))>>3
                BGsft = 8 - ((loopy.shift + sp_X)&7)
                BGmsk = ((<WORD>pBGw[BGpos+0]<<8)|<WORD>pBGw[BGpos+1])>>BGsft
                BGmsk ^= 0xFF
                
                if BGmsk & 0x80 :pScn[0] = pSPPAL[c1>>6]
                if BGmsk & 0x40 :pScn[1] = pSPPAL[c2>>6]
                if BGmsk & 0x20 :pScn[2] = pSPPAL[(c1>>4)&3]
                if BGmsk & 0x10 :pScn[3] = pSPPAL[(c2>>4)&3]
                if BGmsk & 0x8 :pScn[4] = pSPPAL[(c1>>2)&3]
                if BGmsk & 0x4 :pScn[5] = pSPPAL[(c2>>2)&3]
                if BGmsk & 0x2 :pScn[6] = pSPPAL[c1&3]
                if BGmsk & 0x1 :pScn[7] = pSPPAL[c2&3]
            
            else:
                if c1 & 0xC0 :pScn[0]= pSPPAL[c1>>6]
                if c2 & 0xC0 :pScn[1]= pSPPAL[c2>>6]
                if c1 & 0x30 :pScn[2]= pSPPAL[(c1>>4)&3]
                if c2 & 0x30 :pScn[3]= pSPPAL[(c2>>4)&3]
                if c1 & 0xC :pScn[4]= pSPPAL[(c1>>2)&3]
                if c2 & 0xC :pScn[5]= pSPPAL[(c2>>2)&3]
                if c1 & 0x3 :pScn[6]= pSPPAL[c1&3]
                if c2 & 0x3 :pScn[7]= pSPPAL[c2&3]
            spmax += 1
            

        if spmax > 7:
            PPUREG[2] |= 0x20 #PPU_SPMAX_FLAG
        return 1

    cdef void RenderNameTable(self, WORD scanline):
        #cdef long blitoffset = scanline * SCREEN_WIDTH * 3
        cdef DWORD offset = scanline * RENDER_WIDTH * 2
        cdef LPBYTE	pScn = lpNameTable + offset
        cdef LPBYTE	pNTBL
        cdef LPBYTE pNTw = lpNTwrite
        memset(pNTw, 0x00, 34) 
        
        cdef INT tileadr,attradr,attrsft
        cdef INT cache_tile = 0xFFFF0000
        cdef BYTE cache_attr = 0xFF
        cdef long ptr
        cdef long drift
        cdef long NTnum
        cdef long tileofs
        cdef BYTE c1,c2,chr_l,chr_h,attr

        cdef LPBYTE	pBGPAL #= &BGPAL[attr]
        
        cdef long x
        if not self.IsBGON():#  and (scanline & 7 == 1 or ):
            memset(pScn, Palettes[0x00], RENDER_WIDTH * 2)

        else:
            pNTw = lpNTwrite
            
            NTnum = 2 if (scanline % 240) else 0 #(loopy.v & 0b0000 1100 0000 0000) >> 10
            ptr =    ((scanline % 240) >> 3 << 5) | (NTnum << 10)  #loopy.v & 0b0000 0011 1111 1111 #&0x3FF
            drift =  0#loopy.v & 0b0000 0000 0001 1111 #0x1F  ntbl_x
            #ATaddr = 0x3C0 | ((ptr >> 4) & 0x38) | ((ptr >> 2) & 0x07)
            tileofs = (PPUREG[0]&PPU_BGTBL_BIT)<<8
            
            attradr = 0x23C0+(ptr&0x0C00)+((ptr&0x0380)>>4)
            
            attrsft = (ptr&0x0040)>>4  #ntbladr = 0x2000+(loopy_v&0x0FFF)
            pNTBL = PPU_MEM_BANK[8 | NTnum]
            attradr &= 0x3FF
        
            for x in range(64):
                tileadr = tileofs + pNTBL[ptr&0x3FF] * 0x10 + ((scanline & 0x7))#loopy.y
                attr = (( pNTBL[attradr+(drift>>2)]>>((drift&2)+attrsft))&3)<<2
                
                if cache_tile == tileadr and cache_attr == attr:
                    (<DWORD*>&pScn[0])[0] = (<DWORD*>&(pScn-8)[0])[0]
                    (<DWORD*>&pScn[4])[0] = (<DWORD*>&(pScn-4)[0])[0]
                    (&pNTw[0])[0] =  (&pNTw[0-1])[0]
                    #pBGw[0] = (pBGw-1)[0]
                else:
                    cache_tile = tileadr
                    cache_attr = attr
                    #chr_l = lookup_l[PPU_MEM_BANK[tileadr>>10][ tileadr&0x03FF   ]]
                    #chr_h = lookup_h[PPU_MEM_BANK[tileadr>>10][(tileadr&0x03FF)+8]]
                    chr_l = PPU_MEM_BANK[tileadr>>10][ tileadr&0x03FF   ]
                    chr_h = PPU_MEM_BANK[tileadr>>10][(tileadr&0x03FF)+8]
                    pNTw[0] = chr_l|chr_h

                    pBGPAL = &Palettes[attr]
                    c1 = ((chr_l>>1)&0x55)|(chr_h&0xAA)
                    c2 = (chr_l&0x55)|((chr_h<<1)&0xAA)
                    
                    pScn[0]= pBGPAL[c1>>6]
                    pScn[1]= pBGPAL[c2>>6]
                    pScn[2]= pBGPAL[(c1>>4)&3]
                    pScn[3]= pBGPAL[(c2>>4)&3]
                    pScn[4]= pBGPAL[(c1>>2)&3]
                    pScn[5]= pBGPAL[(c2>>2)&3]
                    pScn[6]= pBGPAL[c1&3]
                    pScn[7]= pBGPAL[c2&3]
                    
                pScn += 8
                pNTw += 1
                
                drift += 1
                if drift == 32:
                    drift = 0
                    NTnum ^= 1
                    ptr ^= 0x41F
                    attradr = 0x03C0+((ptr&0x0380)>>4)
                    pNTBL = PPU_MEM_BANK[8 | NTnum]
                else:
                    ptr += 1

    
    def DummyScanline(self,scanline):
        self.reg.reg[2] &= ~0x20 #PPU_SPMAX_FLAG
           
    @property
    def loopy_v(self):
        return self.reg.loopy_v
    @loopy_v.setter
    def loopy_v(self,value):
        self.reg.loopy_v = value
    @property
    def loopy_x(self):
        return self.reg.loopy_x
    @loopy_x.setter
    def loopy_x(self,value):
        self.reg.loopy_x = value
    @property
    def loopy_t(self):
        return self.reg.loopy_t
    @loopy_t.setter
    def loopy_t(self,value):
        self.reg.loopy_t = value
                
    cdef void FrameStart(self):
        if self.isDispON():
            loopy.v = loopy.t
            loopy.shift = loopy.x
            loopy.y = (loopy.v & 0x7000)>>12

    cdef void SetRenderScanline(self, WORD scanline ):
        if ( scanline < 240 ):
            global lpScanline
            lpScanline = lpScreen + ((240 - scanline) * SCREEN_WIDTH)
            
    cdef void ScanlineStart(self):
        if self.isDispON():
            loopy.v = (loopy.v & 0xFBE0)|(loopy.t & 0x041F)  
            loopy.shift = loopy.x
            loopy.y = (loopy.v&0x7000)>>12
            #nes->mapper->PPU_Latch( 0x2000 + (loopy_v & 0x0FFF) );
                
    cdef void ScanlineNext(self):
        if self.isDispON():
            if( (loopy.v & 0x7000) == 0x7000 ):            #FineY = 7
                loopy.v &= 0x8FFF                          #FineY = 0
                if( (loopy.v & 0x03E0) == 0x03A0 ):        #Row = 29 
                    loopy.v ^= 0x0800                      #nt chg
                    loopy.v &= 0xFC1F
                else:
                    if( (loopy.v & 0x03E0) == 0x03E0 ):    #Row = 31
                        loopy.v &= 0xFC1F
                    else:
                        loopy.v += 0x0020                  #Row < 30 next Row
            else :
                loopy.v += 0x1000                          #FineY += 1

            loopy.y = (loopy.v&0x7000)>>12
                    
    

    
    cdef BYTE isDispON(self):
        return self.reg.PPUMASK & (PPU_SPDISP_BIT|PPU_BGDISP_BIT)
    
    cdef BYTE IsBGON(self):
        return self.reg.PPUMASK & PPU_BGDISP_BIT
    
    cdef BYTE IsSPON(self):
        return self.reg.PPUMASK & PPU_SPDISP_BIT
        
    def RenderVRAM(self):
        #return
        if self.reg.PPUMASK & (PPU_SPDISP_BIT|PPU_BGDISP_BIT) == 0 :return
        
        
        NTnum = self.reg.PPU_NAMETBL


        self.scY = self.reg.vScroll + ((NTnum>>1) * 240)
        self.scX = self.reg.HScroll + ((NTnum & 1) * 256)

        self.CalcPatternTableTiles()

        self.RenderNT()

        self.RenderSpritesNT()

        
    def paintBuffer(self):
        pass
        #[rows, cols] = self.NTArray.shape
        #for i in range(rows):
        #    for j in range(cols):
        #        self.NTBuffer[i, j] = self.Pal[self.Palettes[self.NTArray[i, j]]]

        #for index,item in np.ndenumerate(self.NTArray):
        #    self.NTBuffer[index] = self.Pal[self.Palettes[item]]

    def blitFrame(self):
        self.paintBuffer()

    def RenderSpritesNT(self):
        if self.IsSPON():
            self.RenderSpriteArray(self.NTArray[self.scY:self.scY + 240, self.scX:self.scX + 256], self.SpriteRAM)



    #@njit
    def CalcPatternTableTiles(self):
        #for TileIndex in range(len(self.PatternTableTiles)):
        for TileIndex in range(len(self.PatternTableTiles)):
            page = TileIndex >> 6
            ptr = (TileIndex & 0x3F) << 4
            for TileY in range(8):
                self.PatternTableTiles[TileIndex,TileY] = lookup_l[self.PPU_MEM_BANK[page][ptr + TileY]] \
                                                        + lookup_h[self.PPU_MEM_BANK[page][ptr + TileY + 8]]


    @property
    def PPU_BGTBL_BANK(self):
        return self.reg.PPU_BGTBL_BIT >> 2
    @property
    def PPU_BGTBL_OFFSET(self):
        return self.reg.PPU_BGTBL_BIT << 8
    @property
    def PPU_BGTBL_TILE_OFFSET(self):
        return self.reg.PPU_BGTBL_BIT << 4
    @property    
    def PPU_SPTBL_BANK(self):
        return self.reg.PPU_SPTBL_BIT >> 1
    @property    
    def PPU_SPTBL_OFFSET(self):
        return self.reg.PPU_SPTBL_BIT << 9
    @property
    def PPU_SPTBL_TILE_OFFSET(self):
        return self.reg.PPU_SPTBL_BIT  << 5 
    

    def RenderNT(self):
        if self.IsBGON():
            self.calc_NameTable()
            self.CalcAttributeTable()
            self.MirrorNT()
            
    def GetNameTable(self,nt):
        return self.PPU_MEM_BANK[nt|8][0: 0x3C0]
    @property
    def NameTables(self):
        return self.PPU_MEM_BANK[8:12]#[0: 0x3C0]
    
    def calc_NameTable(self):
        for nt,NameTable in enumerate(self.NameTables):
            #NameTable = self.GetNameTable(nt)
            
            for index, ptr in enumerate(NameTable[0:0x3C0]):
                x = ((index & 31) << 3)  + (256 * (nt & 1))
                y = (index >> 5 << 3) + (240 * ((nt & 2) >> 1))
                self.NTArray[y:y + 8, x : x + 8] = self.PatternTableTiles[ptr + self.PPU_BGTBL_TILE_OFFSET]

    def GetAttributeTable(self,nt):
        return self.PPU_MEM_BANK[nt|8][0x3C0: 0x3C0 + 0x40]
    @property
    def AttributeTables(self):
        return self.NameTables#[0x3C0: 0x3C0 + 0x40]

    def CalcAttributeTable(self):
        for nt,NameTable in enumerate(self.NameTables):
            for index, value in enumerate(NameTable[0x3C0: 0x3C0 + 0x40]):
                col = index >> 3; row = index & 7
                if value == 0:
                    #self.ATarray[(col << 5) :(col << 5) + 32 ,  (row << 5)  : (row  << 5) + 32] = 0
                    continue
                self.ATarray[(col << 5)        :(col << 5) + 16 ,  (row << 5)      : (row  << 5) + 16] = (value & 0b11) << 2
                self.ATarray[(col << 5) + 16   :(col << 5) + 32 ,  (row << 5)      : (row  << 5) + 16] = (value & 0b110000) >> 2
                self.ATarray[(col << 5)        :(col << 5) + 16 ,  (row << 5) + 16 : (row  << 5) + 32] = (value & 0b1100)
                self.ATarray[(col << 5) + 16   :(col << 5) + 32 ,  (row << 5) + 16 : (row  << 5) + 32] = (value & 0b11000000) >> 4
            x = 256 * (nt & 1)
            y = 240 * ((nt & 2) >> 1)
            self.NTArray[y:y+240,x:x+256] |= self.ATarray[0:240,0:256]
            self.ATarray[::] = 0
            
            

    def MirrorNT(self):
            self.NTArray[0:240,512:768] = self.NTArray[0:240,0:256]     #0
            self.NTArray[480:720,0:256] = self.NTArray[0:240,0:256]     #0

            self.NTArray[480:720,256:512] = self.NTArray[0:240,256:512] #1
            self.NTArray[240:480,512:768] = self.NTArray[240:480,0:256] #2            

        
    def RenderAttributeTables(self,offset):
        AttributeTablesAddress = 0x2000 + (offset * 0x400 + 0x3C0)
        AttributeTablesSize = 0x40

    

    def RenderNameTable1(self,AttributeTables, NTBuffer):
        tempFrame = np.zeros((257, 257),np.uint8)
        for i in range(len(AttributeTables)):
            col = i >> 3; row = i & 7
            if AttributeTables[i] == 0:
                continue
            tempFrame[(col << 5)        :(col << 5) + 16 ,  (row << 5)      : (row  << 5) + 16] = (AttributeTables[i] & 0b11) << 2
            tempFrame[(col << 5) + 16   :(col << 5) + 32 ,  (row << 5)      : (row  << 5) + 16] = (AttributeTables[i] & 0b110000) >> 2
            tempFrame[(col << 5)        :(col << 5) + 16 ,  (row << 5) + 16 : (row  << 5) + 32] = (AttributeTables[i] & 0b1100)
            tempFrame[(col << 5) + 16   :(col << 5) + 32 ,  (row << 5) + 16 : (row  << 5) + 32] = (AttributeTables[i] & 0b11000000) >> 4

        
        NTBuffer |= tempFrame[0:240,0:256]

        [rows, cols] = NTBuffer.shape
        for i in range(rows):
            for j in range(cols):
                if NTBuffer[i,j] & 3 == 0: 
                    NTBuffer[i,j] == 0




    def RenderSpriteArray(self, BGbuffer, SPRAM):
        SpriteArr = np.zeros((16, 8),np.uint8) if self.sp16 else np.zeros((8, 8),np.uint8)
        
        for spriteIndex in range(63,-1,-1):
            spriteOffset =  spriteIndex * 4
            if SPRAM[spriteOffset] >= 240: continue
            
            spriteY = SPRAM[spriteOffset]# + self.scY
            spriteX = SPRAM[spriteOffset + 3]# + self.scX
            

            
            if self.sp16:
                
                chr_index = ((SPRAM[spriteOffset + 1] & 1)<< 8) | ((SPRAM[spriteOffset + 1] & 0xFE))
                
                chr_l = self.NTTile(self.GetPT_Tile_data(chr_index))
                chr_h = self.NTTile(self.GetPT_Tile_data(chr_index + 1))
                SpriteArr = np.row_stack((chr_l,chr_h))
                if SPRAM[spriteOffset + 2] & 0x40:
                    SpriteArr = SpriteArr[:,::-1]

                if SPRAM[spriteOffset + 2] & 0x80:
                    #SpriteArr = np.row_stack((chr_l,chr_h))
                    SpriteArr = SpriteArr[::-1]

                    
                
            else:
                chr_index = SPRAM[spriteOffset + 1] | self.PPU_SPTBL_TILE_OFFSET
                SpriteArr = self.NTTile(self.GetPT_Tile_data(chr_index))
                if SPRAM[spriteOffset + 2] & 0x40:SpriteArr = SpriteArr[:,::-1]
                if SPRAM[spriteOffset + 2] & 0x80:SpriteArr = SpriteArr[::-1]
            
            hiColor = ((SPRAM[spriteOffset + 2] & 0x03) << 2) + 0x10

            [rows, cols] = SpriteArr.shape
            for i in range(rows):
                for j in range(cols):
                    SpriteArr[i,j] += hiColor
                    
            spriteW = 8 
            spriteH = SpriteArr.shape[0] 
            
            if BGbuffer.shape[0] - spriteY > spriteH and BGbuffer.shape[1] - spriteX > spriteW :
                BGPriority = SPRAM[spriteOffset + 2] & 0x20 #SP_PRIORITY_BIT

                if BGPriority:
                    for i in range(spriteW):
                        for j in range(spriteH):
                            if BGbuffer[spriteY + j, spriteX + i] & 3 == 0:
                                BGbuffer[spriteY + j, spriteX + i] = SpriteArr[j,i]
                else:
                    for i in range(spriteW):
                         for j in range(spriteH):
                            if SpriteArr[j,i] & 3 > 0:
                                BGbuffer[spriteY + j, spriteX + i] = SpriteArr[j,i]


    def paintVRAM(self,isDraw = 1):
        if isDraw and self.showNT:
            self.RenderVRAM()
            #for i in range(720):
            #    for j in range(768):
            #        self.NTBuffer[i, j] = self.Pal[self.Palettes[self.NTArray[i, j]]]
            #for index,item in np.ndenumerate(self.NTArray):
            #    self.NTBuffer[index] = self.Pal[self.Palettes[item]]
                
            self.NTBuffer[240]  = np.array([0,255,0],np.uint8)
            self.NTBuffer[480]  = np.array([0,255,0],np.uint8)
            self.NTBuffer[:,256]  = np.array([0,255,0],np.uint8)
            self.NTBuffer[:,512]  = np.array([0,255,0],np.uint8)

 
    cdef void paintScreen(self, BYTE isDraw):
        #cdef long N = m_lpScreen.shape[0]
        cdef RGB* pScnBlit = <RGB*>&lpScreenblit[0]
        #cdef BYTE* pPal
        
        cdef long i
        if isDraw:
            #for i in prange(N,nogil=True,schedule='dynamic'):
            for i in range(m_lpScreen.shape[0]):
                    #pPal = &m_lpPal[lpScreen[i]][0]
                    if (i % 272 < 8) or (i % 272 >= 264):
                        continue
                    pScnBlit[0] = (&lpPALBUF[lpScreen[i]])[0]
                    pScnBlit += 1
            'np batch'
            #s = np.asarray(m_Screenblit)
            #for index,item in np.ndenumerate(np.array(lpScreen)):
            #    print(index)
            #    print(s[index])
            #    print(item)
            #    print(Pal[item])
            #    s[index] = Pal[item]
            
            'numba Unsupport'
            #for p in np.asarray(Pal):
            #    #self.ScreenBuffer[lpScreen == p] = p
            #    s[lpScreen == p] = p
            #for i in range(240):
            #    self.ScreenBuffer[i] = np.array([self.Pal(self.Palettes[p]) for p in self.ScreenArray[i]],np.uint8)
    
    def paintPT(self,isDraw = 1):
        if isDraw and self.showPT:
            #TileBuff = np.zeros((8,8,3), np.uint8)
            for i,Tile in enumerate(self.PatternTableTiles):
                p = i 
                px = ((i & 0xF) << 3) + ((i & 0x100)>>1)
                py = (i & 0xF0) >> 1
                for tx in range(8):
                    for ty in range(8):
                        self.PTBuffer[ty + py][tx + px] = self.Pal[Palettes[Tile[ty, tx]]]
                #self.PTBuffer[py:py+8,px:px+8] = TileBuff

    cdef void blitPal(self,BYTE isDraw):
        if isDraw:
            for i in range(32):
                (<RGB*>(&self.PalBuffer[0][i][0]))[0] = (&lpPALBUF[Palettes[i]])[0]

            
    cdef void blitSP(self,BYTE isDraw):
        pass
    
        cdef BYTE sp_inx
        cdef WORD chr_index
        cdef BYTE sp_Y
        cdef SPRITE* sp = <SPRITE*>&SpriteRAM[0]
        cdef LPBYTE	pSPPAL
        
        cdef BYTE c1,c2,chr_l,chr_h,attr
        cdef BYTE spH
        spH = 0x10 if PPUREG[0] & PPU_SP16_BIT else 0x8 
        for sp_inx in range(64):
                
            if PPUREG[0] & PPU_SP16_BIT:
                chr_index = ((sp[sp_inx].tile & 1)<< 8) | ((sp[sp_inx].tile & 0xFE))
            else:
                chr_index = sp[sp_inx].tile | <WORD>(PPUREG[0]&PPU_SPTBL_BIT)<<5
            
                
            #if PPUREG[0] & PPU_SP16_BIT:
            #    if sp[sp_inx].attr & 0x80:     #垂直翻转
            #        sp_Y ^= 7;chr_index ^= 1
            #    if (sp_Y & 8):chr_index ^= 1
            #else:
            #    if sp[sp_inx].attr & 0x80:     #垂直翻转
            #        sp_Y ^= 7
             
            pSPPAL = &Palettes[(sp[sp_inx].attr & 0x03) << 2]+ 0x10

            for sp_Y in range(spH):
            
                chr_index <<= 4
                chr_index += (sp_Y & 7)
                chr_l = PPU_MEM_BANK[(chr_index>>10)][ chr_index & 0x3FF]
                chr_h = PPU_MEM_BANK[(chr_index>>10)][(chr_index & 0x3FF)+8]

            
                c1 = ((chr_l>>1)&0x55)|(chr_h&0xAA)
                c2 = (chr_l&0x55)|((chr_h<<1)&0xAA)

                #(<PALBUF*>(&self.SPBuffer[sp_Y][0][0]))[0] =  (&lpPALBUF[pSPPAL[c1>>6]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 1][0]))[0] =  (&lpPALBUF[pSPPAL[c2>>6]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 2][0]))[0] =  (&lpPALBUF[pSPPAL[(c1>>4)&3]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 3][0]))[0] =  (&lpPALBUF[pSPPAL[(c2>>4)&3]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 4][0]))[0] =  (&lpPALBUF[pSPPAL[(c1>>2)&3]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 5][0]))[0] =  (&lpPALBUF[pSPPAL[(c2>>2)&3]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 6][0]))[0] =  (&lpPALBUF[pSPPAL[c1&3]])[0]
                #(<PALBUF*>(&self.SPBuffer[sp_Y][sp_inx<<3 + 7][0]))[0] =  (&lpPALBUF[pSPPAL[c2&3]])[0]
                #(<PALBUF*>(&self.PalBuffer[0][i][0]))[0] = (&lpPALBUF[Palettes[i]])[0]
                #if BGmsk & 0x80 :pScn[0] = pSPPAL[c1>>6]
                #if BGmsk & 0x40 :pScn[1] = pSPPAL[c2>>6]
                #if BGmsk & 0x20 :pScn[2] = pSPPAL[(c1>>4)&3]
                #if BGmsk & 0x10 :pScn[3] = pSPPAL[(c2>>4)&3]
                #if BGmsk & 0x8 :pScn[4] = pSPPAL[(c1>>2)&3]
                #if BGmsk & 0x4 :pScn[5] = pSPPAL[(c2>>2)&3]
                #if BGmsk & 0x2 :pScn[6] = pSPPAL[c1&3]
                #if BGmsk & 0x1 :pScn[7] = pSPPAL[c2&3]
                
    cdef void blitNT(self,BYTE isDraw):
        #cdef RGB* pNTBlit = <RGB*>&self.NTBuffer[0]
        
        cdef long i,j
        if isDraw:
            for i in range(m_lpNameTable.shape[0]):
                #for j in range(self.NTBuffer.shape[1]):
                    #self.NTBuffer[i][j] = (&lpPALBUF[lpScreen[i]])[0]
                    #pScnBlit[0] = (&lpPALBUF[lpScreen[i]])[0]
                    (<RGB*>(&self.NTBuffer[i // 512][i % 512][0]))[0] = (&lpPALBUF[lpNameTable[i]])[0]
                    #pScnBlit += 1
                    pass
                    
@cython.boundscheck(False)
@cython.wraparound(False)
def paintScreen(BYTE isDraw):
        #cdef BYTE N = m_lpScreen.shape[0]
        #cdef BYTE X = lpScreen.shape[1]
        cdef long i
        if isDraw:
            for i in prange(m_lpScreen.shape[0],nogil=True,schedule='dynamic'):
                #for j in prange(X,nogil=True,schedule='dynamic'):
                pass
                    #m_lpScreenblit[i] = m_Pal[m_lpScreen[i]][0]
                    #lpScreenblit[i][j][0] = Pal[m_Screen[i*256+j]][0]
                    #lpScreenblit[i][j][1] = Pal[m_Screen[i*256+j]][1]
                    #lpScreenblit[i][j][2] = Pal[m_Screen[i*256+j]][2]    

    
    
    








        
