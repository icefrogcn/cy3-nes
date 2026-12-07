#cython: language=c++
#cython: language_level=3

from windows cimport *
from mmu cimport *
from mapper cimport MAPPER 
from nes cimport NES

# VRC6 IRQ 必须走 CPU.SetIRQ(IRQ_MAPPER)：IRQ_NotPending()/IRQ_FLAG(0x02)
# 会被 EXEC6502 的 IRQ_MASK 过滤，见 mapper019.pyx / mapper004.pyx。
ctypedef enum INTERRUPT:
    IRQ_MAPPER = 0x10

#Mapper024  Konami VRC6 

cdef class MAPPER024(MAPPER):
    cdef NES nes

    cdef unsigned char irq_enable
    cdef unsigned char irq_counter
    cdef unsigned char irq_latch
    
    cdef INT irq_clock

    cdef unsigned char RenderMethod
    
    def __init__(self,nes):
        self.nes = nes
        self.irq_enable = 0
        self.irq_counter = 0
        self.irq_latch = 0
        self.irq_clock = 0
        

        self.RenderMethod = 2#POST_RENDER

    @property
    def Mapper(self):
        return 24

    cpdef void reset(self):
        print(f"MAPPER024 PROM_8K_SIZE:{PROM_8K_SIZE}")
        SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )
        #self.MMU.SetPROM_32K_Bank(0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )
        if VROM_1K_SIZE :
           SetVROM_8K_Bank0(0)
	
        self.nes.APU.SelectExSound( 1 )


    cdef void Write(self,unsigned short address, unsigned char data):#$8000-$FFFF Memory write
        cdef WORD addr
        addr = address & 0xF003
        #print 'irq_occur: ',self.irq_occur
        if addr == 0x8000:
            SetPROM_16K_Bank( 4, data )
        elif addr in (0x9000,0x9001,0x9002,
                      0xA000,0xA001,0xA002,
                      0xB001,0xB001,0xB002):
            self.nes.APU.ExWrite( addr, data )
                
        elif addr ==0xB003:
            data &= 0x0C
            if data == 0:SetVRAM_Mirror(1)
            elif data == 4:SetVRAM_Mirror(0)
            elif data == 8:SetVRAM_Mirror(3) #VRAM_MIRROR4L
            elif data == 0x0C:SetVRAM_Mirror(4) #VRAM_MIRROR4H
                
        elif addr == 0xC000:
            SetPROM_8K_Bank( 6, data )

        elif addr == 0xD000:
            SetVROM_1K_Bank( 0, data )
        elif addr == 0xD001:
            SetVROM_1K_Bank( 1, data )
        elif addr == 0xD002:
            SetVROM_1K_Bank( 2, data )
        elif addr == 0xD003:
            SetVROM_1K_Bank( 3, data )
        elif addr == 0xE000:
            SetVROM_1K_Bank( 4, data )
        elif addr == 0xE001:
            SetVROM_1K_Bank( 5, data )
        elif addr == 0xE002:
            SetVROM_1K_Bank( 6, data )
        elif addr == 0xE003:
            SetVROM_1K_Bank( 7, data )

        elif addr == 0xF000:
            self.irq_latch = data


        elif addr == 0xF001:
            # $F001 = .... .MEA : bit2=M(模式), bit1=E(使能), bit0=A(确认后的使能)
            # 原实现只留 2 位，丢失了 M 位；恶魔城传说只用扫描线模式(M=0)，
            # 但保留 M 才能正确支持周期模式。
            self.irq_enable = data & 0x07
            if( self.irq_enable & 0x02 ):
                self.irq_counter = self.irq_latch
                self.irq_clock = 0
        elif addr == 0xF002:
            # $F002 = IRQ 确认：E = A（不是 E |= A），M 位保持不变。
            # 原实现 (irq_enable & 0x01)*3 会把 M 改成 A，且从不清除 CPU 中断线。
            self.irq_enable = (self.irq_enable & 0x04) | ((self.irq_enable & 0x01) << 1)
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )


    cpdef unsigned char Clock(self,unsigned short cycles):
        cdef int pulses
        # 根因：原代码计数器溢出后只重载 latch，SetIRQ 调用被注释掉，
        # 导致 VRC6 IRQ 永远送不到 CPU。恶魔城传说每帧写 $F000=224/$F001=2
        # 来触发状态栏分屏，IRQ 不到达 -> 分屏/滚动处理不执行 -> 花屏。
        if( self.irq_enable & 0x02 ):
            if self.irq_enable & 0x04:
                # M=1 周期模式：每个 CPU 周期一个时钟。
                pulses = cycles
            else:
                # M=0 扫描线模式：约每 114 CPU 周期一个时钟（114/114/113 循环）。
                self.irq_clock += cycles
                pulses = 0
                while self.irq_clock >= 0x72:
                    self.irq_clock -= 0x72
                    pulses += 1
            while pulses > 0:
                pulses -= 1
                if self.irq_counter == 0xFF:
                    self.irq_counter = self.irq_latch
                    self.nes.CPU.SetIRQ( IRQ_MAPPER )
                else:
                    self.irq_counter += 1
        return 0
            









        
