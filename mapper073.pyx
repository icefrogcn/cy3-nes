#cython: language=c++
#cython: language_level=3

from mmu cimport *
from mapper cimport MAPPER
from nes cimport NES

# 和 mapper004/mapper019/mapper024 一样，mapper IRQ 必须走 CPU.SetIRQ(IRQ_MAPPER)：
# IRQ_NotPending()/IRQ_FLAG(0x02) 会被 EXEC6502 的 IRQ_MASK 过滤掉。
ctypedef enum INTERRUPT:
    IRQ_MAPPER = 0x10

# Mapper073  Konami VRC3
# 只有 Salamander (J) 使用：128KB PRG，8KB CHR-RAM（固定，不可切换），
# 镜像由 ROM 头硬连线（NES.reset() 已按 header 设置），本 mapper 只负责
# PRG bank 和 VRC3 的 16 位 IRQ 计数器。
cdef class MAPPER073(MAPPER):
    cdef NES nes

    cdef unsigned short irq_latch      # $8000-$B000 写入的四段 nibble 拼成 16 位
    cdef unsigned short irq_counter    # 实际计数
    cdef unsigned char irq_enable      # $C000 bit1 (E)
    cdef unsigned char irq_enable_on_ack  # $C000 bit0 (A)
    cdef unsigned char irq_mode        # $C000 bit2 (M)：0=16位，1=8位
    cdef unsigned char RenderMethod

    def __init__(self, nes):
        self.nes = nes
        self.irq_latch = 0
        self.irq_counter = 0
        self.irq_enable = 0
        self.irq_enable_on_ack = 0
        self.irq_mode = 0
        self.RenderMethod = 0

    @property
    def Mapper(self):
        return 73

    cpdef void reset(self):
        self.irq_latch = 0
        self.irq_counter = 0
        self.irq_enable = 0
        self.irq_enable_on_ack = 0
        self.irq_mode = 0
        self.nes.CPU.ClrIRQ( IRQ_MAPPER )
        # $8000-$BFFF = bank0，固定到 $C000-$FFFF = 最后一 bank
        SetPROM_32K_Bank( 0, 1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 )
        # CHR-RAM 由 NES.reset() 里的 SetCRAM_8K_Bank(0) 映射，无需在此处理。

    cdef void Write(self, unsigned short address, unsigned char data):#$8000-$FFFF Memory write
        cdef unsigned short addr = address & 0xF000   # VRC3 寄存器按 $x000 区间镜像
        if addr == 0x8000:
            self.irq_latch = (self.irq_latch & 0xFFF0) | <unsigned short>(data & 0x0F)
        elif addr == 0x9000:
            self.irq_latch = (self.irq_latch & 0xFF0F) | <unsigned short>((data & 0x0F) << 4)
        elif addr == 0xA000:
            self.irq_latch = (self.irq_latch & 0xF0FF) | <unsigned short>((data & 0x0F) << 8)
        elif addr == 0xB000:
            self.irq_latch = (self.irq_latch & 0x0FFF) | <unsigned short>((data & 0x0F) << 12)
        elif addr == 0xC000:
            # [.... .MEA] M=模式, E=使能, A=确认后是否重新使能
            self.irq_mode = (data >> 2) & 0x01
            self.irq_enable = (data >> 1) & 0x01
            self.irq_enable_on_ack = data & 0x01
            # 写 $C000 本身就是 IRQ 确认；E=1 时同时把 latch 装入 counter
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )
            if self.irq_enable:
                self.irq_counter = self.irq_latch
        elif addr == 0xD000:
            # 写 $D000 确认 IRQ，并把 A 移动到 E（不影响 counter）
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )
            self.irq_enable = self.irq_enable_on_ack
        elif addr == 0xF000:
            SetPROM_16K_Bank( 4, data )

    cpdef unsigned char Clock(self, unsigned short cycles):
        cdef unsigned int remain = cycles
        cdef unsigned int step
        if not self.irq_enable:
            return 0
        # VRC3 没有扫描线模式：每个 CPU 周期 +1（DMA 周期同样计数）。
        while remain > 0:
            if self.irq_mode:
                # 8 位模式：只有低 8 位参与计数，高 8 位永不改变
                step = 0x100 - <unsigned int>(self.irq_counter & 0xFF)
            else:
                step = 0x10000 - <unsigned int>(self.irq_counter)
            if remain < step:
                if self.irq_mode:
                    self.irq_counter = (self.irq_counter & 0xFF00) | <unsigned short>(self.irq_counter + remain)
                else:
                    self.irq_counter += <unsigned short>remain
                break
            remain -= step
            if self.irq_mode:
                self.irq_counter = (self.irq_counter & 0xFF00) | (self.irq_latch & 0x00FF)
            else:
                self.irq_counter = self.irq_latch
            self.nes.CPU.SetIRQ( IRQ_MAPPER )
        return 0
