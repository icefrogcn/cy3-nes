#cython: language=c++
#cython: language_level=3

import cython

import time
import datetime

from deco import *

Log_SYS('import MMU class')
from mmu cimport *

Log_SYS('import ROM class')
from rom cimport ROM

Log_SYS('import MAPPER class')
from mapperfactory import CreateMapper
from mapper cimport MAPPER

Log_SYS('import PPU CLASS')
from ppureg cimport PPUR
from ppu cimport PPU

Log_SYS('import CPU CLASS')
from cpu cimport CPU6502

Log_SYS('import APU CLASS')
cimport apu

Log_SYS('import JOYPAD CLASS')
from joypad cimport JOYPAD

cdef long FETCH_CYCLES = 8

cdef NESCONFIG NESCONFIG_NTSC = [
    <double>21477270.0,		#// Base clock
    <double>1789772.5,		#// Cpu clock
    262,			#// Total scanlines
    1364,			#// Scanline total cycles(15.75KHz)
    1024,			#// H-Draw cycles
    340,			#// H-Blank cycles
    4,			#// End cycles
    1364*262,		#// Frame cycles
    29830,			#// FrameIRQ cycles
    60,			#// Frame rate(Be originally 59.94Hz)
    <double>(1000.0/60.0)		#// Frame period(ms)
    ]
print(f"NESCONFIG_NTSC: {NESCONFIG_NTSC}")

cdef NESCONFIG* nescfg

cdef class NES(object):
    
    def __init__(self):
        MemoryInitial()
        mmu = MMU()
        self.MMU = mmu
        print(self.MMU)
        
        self.APU = apu.APU(self)
        print(self.APU)
        
        self.Frames = 0

        self.base_cycles = self.emul_cycles = 0
        print(self)

    def NES(self,filename):
        self.NES_scanline = 0

        # Default config
        global nescfg
        nescfg = &NESCONFIG_NTSC
        self.nescfg = nescfg
        
        self.ROM = LoadROM(filename)
        
        self.MAPPER = CreateMapper(self.ROM.GetMapperNo())(self)
        print(self.MAPPER)
        
        self.PPU = PPU(PPUR(self))
        print(self.PPU)
                
        self.JOYPAD = JOYPAD()
        print(self.JOYPAD)
        
        self.CPU = CPU6502(self)
        print(self.CPU)

        self.PowerON()
        
    cdef void reset(self):
        LOGHW('NES RESET')
        self.Frames = 0
        MMUreset()

        self.SetRenderMethod( PRE_RENDER )
        print('SET RenderMethod',self.RenderMethod)
        
        if VROM_8K_SIZE:
            SetVROM_8K_Bank0(0)
        else:
            SetCRAM_8K_Bank(0)

        if self.ROM.Is4SCREEN():
            SetVRAM_Mirror( 2 )
        elif self.ROM.IsVMIRROR():
            SetVRAM_Mirror( 1 )
        else:
            SetVRAM_Mirror( 0 )
            
        self.PPU.reset()
        self.MAPPER.reset()
        print(CPU_MEM_BANK[7][0x1FFE])
        print(self.MMU.read(0xFFFE))
        
        
        self.CPU.reset6502()
        self.APU.reset()
        self.JOYPAD.reset()
        


        self.base_cycles = self.emul_cycles = 0

    def run(self,isDraw = 0x1):
        self.process(isDraw)
        #print(Frames,np.asarray(self.PPU.reg.reg))
            
    cdef void process(self, BYTE isDraw):
        self.Frames += self.EmulateFrame(isDraw)
        #self.APU.StreamProcess() 
        self.PPU.paintScreen(isDraw)
        self.PPU.blitPal(isDraw)
        self.PPU.blitSP(isDraw)
        self.PPU.blitNT(isDraw)
        #if self.PPU.showNT:
        #    self.PPU.paintVRAM(isDraw)
        #if self.PPU.showPT:
        #    self.PPU.paintPT(isDraw)
            
    @property
    def RAM(self):
        return self.MMU.RAM


    cdef void EmulationCPU(self, long basecycles):
        self.base_cycles += basecycles
        cdef long cycles,Syncycles
        cycles = <INT>((self.base_cycles//12) - self.emul_cycles)
        if cycles > 0:
            Syncycles = self.CPU.EXEC6502(cycles)
            self.emul_cycles += Syncycles

    cdef void EmulationCPU_BeforeNMI(self, long cycles):
        self.base_cycles += cycles
        cdef long Syncycles
        Syncycles = self.CPU.EXEC6502(cycles//12)
        self.emul_cycles += Syncycles

        
    cdef long EmulateFrame(self, BYTE isDraw):
        self.MMU.APUoffset = 0
        #scanline = np.uint16(0)
        cdef WORD scanline = 0
        if( self.RenderMethod != TILE_RENDER ):
            #for scanline in range(262):
            while True:
                #if self.Frames >= 9: print("EmulateFrame scanline",scanline)
                self.NES_scanline = scanline
                self.PPU.SetRenderScanline(scanline)
                if scanline < 240:
                    self.PPU.RenderNameTable(scanline)
                    self.PPU.RenderNameTable(240+scanline)
            
                if scanline == 0:
                    if( self.RenderMethod < POST_RENDER ):
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.PPU.FrameStart()
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.PPU.ScanlineStart()
                    else:
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.PPU.FrameStart()
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.EmulationCPU(FETCH_CYCLES*32)
                        self.PPU.ScanlineStart()
                        self.EmulationCPU( FETCH_CYCLES*10 + 4 )
                    
                elif scanline < 240:
                    if( self.RenderMethod < POST_RENDER ):
                        if( self.RenderMethod == POST_ALL_RENDER ):
                            self.EmulationCPU(nescfg[0].ScanlineCycles)
                        if isDraw:
                            self.PPU.RenderScanline(scanline)
                        else:
                            pass
                        self.PPU.ScanlineNext()
                        if( self.RenderMethod == PRE_ALL_RENDER ):
                            self.EmulationCPU(nescfg[0].ScanlineCycles )
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.PPU.ScanlineStart()
                    else:
                        if( self.RenderMethod == POST_RENDER ):
                            self.EmulationCPU(nescfg[0].HDrawCycles)
                        if isDraw:
                            self.PPU.RenderScanline(scanline)
                        else:
                            pass

                        if( self.RenderMethod == PRE_RENDER ):
                            self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.EmulationCPU(FETCH_CYCLES*32)
                        self.PPU.ScanlineStart()
                        self.EmulationCPU(FETCH_CYCLES*10 + 4 )
                    
                elif scanline == 240:
                    #mapper->VSync()                   
                    if( self.RenderMethod < POST_RENDER ):
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                    else:
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                        self.EmulationCPU(nescfg[0].HBlankCycles)
                    
                elif scanline <= 261: #VBLANK
                    #self.isDraw = 0
                    #pad->VSync()                    
                    if scanline == 261:
                        self.PPU.VBlankEnd()

                    if( self.RenderMethod < POST_RENDER ):
                        if scanline == 241:
                            self.PPU.VBlankStart()
                            if PPUREG[0] & 0x80:
                                self.CPU.NMI()
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                    else:
                        if scanline == 241:
                            self.PPU.VBlankStart()
                            if PPUREG[0] & 0x80:
                                self.CPU.NMI()
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                        self.EmulationCPU(nescfg[0].HBlankCycles)

                    if scanline == nescfg[0].TotalScanlines-1:
                        break
                scanline += 1
        else: #TILE_RENDER
            while True:
                #if self.Frames >= 9: print("EmulateFrame scanline",scanline)
                self.NES_scanline = scanline
                self.PPU.SetRenderScanline(scanline)
            
                if scanline == 0:
                    if( self.RenderMethod < POST_RENDER ):
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.PPU.FrameStart()
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.PPU.ScanlineStart()
                    else:
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.PPU.FrameStart()
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.EmulationCPU(FETCH_CYCLES*32)
                        self.PPU.ScanlineStart()
                        self.EmulationCPU( FETCH_CYCLES*10 + 4 )
                    
                elif scanline < 240:
                    if( self.RenderMethod < POST_RENDER ):
                        if( self.RenderMethod == POST_ALL_RENDER ):
                            self.EmulationCPU(nescfg[0].ScanlineCycles)
                        if isDraw:
                            self.PPU.RenderScanline(scanline)
                        else:
                            pass
                        self.PPU.ScanlineNext()
                        if( self.RenderMethod == PRE_ALL_RENDER ):
                            self.EmulationCPU(nescfg[0].ScanlineCycles )
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.PPU.ScanlineStart()
                    else:
                        if( self.RenderMethod == POST_RENDER ):
                            self.EmulationCPU(nescfg[0].HDrawCycles)
                        if isDraw:
                            self.PPU.RenderScanline(scanline)
                        else:
                            pass

                        if( self.RenderMethod == PRE_RENDER ):
                            self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.PPU.ScanlineNext()
                        self.MAPPER.HSync(scanline, self.PPU.isDispON())
                        self.EmulationCPU(FETCH_CYCLES*32)
                        self.PPU.ScanlineStart()
                        self.EmulationCPU(FETCH_CYCLES*10 + 4 )
                    
                elif scanline == 240:
                    #mapper->VSync()                   
                    if( self.RenderMethod < POST_RENDER ):
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                    else:
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                        self.EmulationCPU(nescfg[0].HBlankCycles)
                    
                elif scanline <= 261: #VBLANK
                    #self.isDraw = 0
                    #pad->VSync()                    
                    if scanline == 261:
                        self.PPU.VBlankEnd()

                    if( self.RenderMethod < POST_RENDER ):
                        if scanline == 241:
                            self.PPU.VBlankStart()
                            if PPUREG[0] & 0x80:
                                self.CPU.NMI()
                        self.EmulationCPU(nescfg[0].ScanlineCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                    else:
                        if scanline == 241:
                            self.PPU.VBlankStart()
                            if PPUREG[0] & 0x80:
                                self.CPU.NMI()
                        self.EmulationCPU(nescfg[0].HDrawCycles)
                        self.MAPPER.HSync( scanline , self.PPU.isDispON())
                        self.EmulationCPU(nescfg[0].HBlankCycles)

                    if scanline == nescfg[0].TotalScanlines-1:
                        break
                scanline += 1            
        return 1

    cdef BYTE Read(self, WORD address):
        cdef BYTE bank = address>>13
        if bank == 0x00:                      # 0x0 - 0x1FFF
            return RAM[address & 0x7FF]
        elif bank == 0x01:                      # 0x2000 - 0x3FFF:
            return self.PPU.Read(address)
        elif bank == 0x02:                      # 0x4000 - 0x5FFF:
            if address < 0x4100:
                return self.ReadReg(address)
            else:
                return self.MAPPER.ReadLow(address)
        elif bank == 0x03:                      # 0x6000 - 0x7FFF:
            return self.MAPPER.ReadLow(address)
        elif bank >= 0x04:                      # 0x8000 - 0xFFFF
            return CPU_MEM_BANK[bank][address & 0x1FFF]
            
    cdef BYTE ReadReg(self, WORD address):
        cdef BYTE addr = address & 0xFF
        if (address >=0x4000 and address <=0x4013) or address == 0x4015:
            return self.APU.Read(address)
            
        elif address == 0x4014:
            return address&0xFF
        
        elif address == 0x4016: #"Read PAD"
            return self.JOYPAD.Read(address) | 0x40
        
        elif address == 0x4017: #"Read PAD"
            return self.JOYPAD.Read(address) | self.APU.Read(address)

        else:
            return self.MAPPER.ExRead(address)

    cdef void Write(self, WORD address, BYTE value):
        cdef BYTE bank
        bank = address >> 13
        
        if bank == 0x00:
            'Address >=0x0 and Address <=0x1FFF:'
            RAM[address & 0x7FF] = value
        elif bank == 0x01:
            '$2000-$3FFF'
            #print "PPU Write" ,Address
            #if( address == 0x2000 and (value & 0x80) and (not (PPUREG[0] & 0x80)) and (PPUREG[2] & 0x80) ):
            #    self.CPU.NMI()
            self.PPU.Write(address,value)
        elif bank == 0x02:# and address != 0x4014:
            '$4000-$5FFF'
            if address < 0x4100:
                self.WriteReg(address,value)
            else:
                self.MAPPER.WriteLow(address, value)
        elif bank == 0x03:#Address >= 0x6000 and Address <= 0x7FFF:
            self.MAPPER.WriteLow(address, value)
        elif bank >= 0x04: #Address >=0x8000 and Address <=0xFFFF:
            self.MAPPER.Write(address, value)
        else:
            pass

    cdef void WriteReg(self, WORD address, BYTE value):
        cdef BYTE addr
        addr = address & 0xFF
        
        if addr < 0x14 or addr == 0x15 or addr == 0x17 :
            CPUREG[addr] = value
            SoundWrite[addr] = 1
            self.APU.Write(address, value)
            #SetQueue(self.CPU.GetTotalCycles(), address, value)
            #self.APUbuffer[self.MMU.APUoffset]=[self.PPU.CurrentLine,address,value]
            self.MMU.APUoffset += 1
            
        if addr == 0x15:
            pass
            #RAM[2][addr] = value

        elif addr <= 0x13:
            n = addr >> 2
            ChannelWrite[n] = 1
                
        elif addr == 0x14:
            CPUREG[addr] = value
            self.PPU.Write(address,value)

            self.CPU.DMA(514) #unsupport????why

        elif addr == 0x16:
            CPUREG[addr] = value
            self.JOYPAD.Write(addr,value)
            
        elif addr ==0x17:

            self.JOYPAD.Write(addr,value)
            CPUREG[addr] = value
            
        elif addr== 0x18:
            
            self.Sound[addr] = value
        else:
            self.MAPPER.ExWrite(addr,value)
            
    def insertCARD(self,data):
        self.MMU.ROM.insertCARD(data)
    
    cdef void PowerON(self):
        LOGHW('NES Power ON')
        self.reset()
        


 








        
