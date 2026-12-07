#cython: language=c++
#cython: language_level=3

import numpy as np

from mmu cimport *
from mapper cimport MAPPER 
from nes cimport NES

MMC3_IRQ_KLAX = 1
MMC3_IRQ_SHOUGIMEIKAN = 2
MMC3_IRQ_DAI2JISUPER = 3
# 【IRQ 修复 · 中断源常量】新增 MMC3 的 IRQ 中断源常量，与 mapper019.pyx 保持一致。
# 修改前：无此常量，MMC3 的 IRQ 无法送达 CPU（详见 HSync 与 E000/E001 处的注释）。
IRQ_MAPPER = 0x10

# ============================================================================
# 【TMNT2 地板花屏修复 · MMC3 IRQ 校准】修改前后对照总览
#
# 症状：TMNT2 关卡地板 tile 每 8 帧在“斜纹 / 实心 / 白格”之间轮换，中段出现乱码横带。
#       FCEUX 2.8.0 和真机上地板始终不动，只有下方火焰按节奏变化。
# 根因：MMC3 IRQ 计数器语义错误。旧实现归零时立刻用“旧 latch”重装并触发，且 $C001
#       走扫描线相位判断（irq_preset / irq_preset_vbl），导致 IRQ handler 写 R1
#       （$8001 bank1）的时机比硬件早一轮，轮换值落到了地板扫描线上。
#
# 修改前：HSync() 每个可见扫描线固定递减一次 counter；$C001 按 scanline<240 分别置
#         irq_preset / irq_preset_vbl；counter==0 时立刻 = latch 并 SetIRQ。
# 修改后：HSync() 由“等效 A12 上升沿”驱动（可见行 + BG&SPR 同时使能，每行一次）；
#         计数器遵循 NESdev 规范：counter==0 或 reload 标志 -> 从 latch 重载，否则递减；
#         counter 变为 0 且 IRQ 使能 -> 触发 IRQ，counter 保持 0，等下一个边沿才用
#         “当时最新的 latch”重载。$C001 只置 reload 标志，不再做相位判断。
#         曾计划新增 A12Clock() 基类接口，但它会改变 MAPPER 的 vtable / 对象布局，
#         导致未重编的其他 mapper*.pyd 运行时 SIGSEGV，已移除；等效边沿只在本文件
#         HSync() 内部实现，不影响功能。
#
# 效果：f2200/f2400/f2600 地板三帧一致且无乱码带，火焰仍动，与 FCEUX 同帧一致。
# 下面各字段/寄存器处另有逐条【修改前 / 修改后】标注。
# ============================================================================

#Mapper004  Nintendo MMC3   

cdef class MAPPER004(MAPPER):
    cdef:
        NES nes
        BYTE[:] reg
        BYTE prg0
        BYTE prg1
        BYTE chr01
        BYTE chr23
        BYTE chr4
        BYTE chr5
        BYTE chr6
        BYTE chr7
        BYTE we_sram
        BYTE irq_type
        BYTE irq_enable
        BYTE irq_counter
        BYTE irq_latch
        BYTE irq_request
        # 修改前：BYTE irq_preset / BYTE irq_preset_vbl（两个按扫描线相位区分的预装标志）。
        # 修改后：合并为单个 irq_reload（$C001 写入后置 1，等下一个 A12 边沿 reload）。
        BYTE irq_reload
        WORD  scanline
        BYTE RenderMethod

    def __init__(self,nes):
        self.nes = nes
        self.reg = np.zeros(0x8, np.uint8)
        self.prg0 = self.prg1 = 0
        self.chr01 = self.chr23 = self.chr4 = self.chr5 = self.chr6 = self.chr7 = 0
        self.we_sram = 0
        
        self.irq_type = 0
        self.irq_enable = 0
        self.irq_counter = 0
        self.irq_latch = 0
        self.irq_request = 0
        self.irq_reload = 0    # 修改前：irq_preset = 0; irq_preset_vbl = 0

        self.scanline = 0

        self.RenderMethod = 3#POST_RENDER

    @property
    def Mapper(self):
        return 4
         
    cpdef void reset(self):
        self.reg = np.zeros(0x8, np.uint8)

        self.prg0 = 0
        self.prg1 = 1
        print(f"MAPPER004 PROM_8K_SIZE:{PROM_8K_SIZE}")
        self.MMC3_SetBank_CPU()
        
        print(f"MAPPER004 VROM_1K_SIZE:{VROM_1K_SIZE}")
        if( VROM_1K_SIZE ):
            self.chr01 = 0
            self.chr23 = 2
            self.chr4 = 4
            self.chr5 = 5
            self.chr6 = 6
            self.chr7 = 7
            self.MMC3_SetBank_PPU()
        else:
            self.chr01 = self.chr23 = self.chr4 = self.chr5 = self.chr6 = self.chr7 = 0
        
        self.we_sram  = 0;	# Disable
        self.irq_enable = 0;	# Disable
        self.irq_counter = 0;
        self.irq_latch = 0xFF;
        self.irq_request = 0;
        self.irq_reload = 0;   # 修改前：irq_preset = 0; irq_preset_vbl = 0

        #IRQ_CLOCK == 1  default IRQ type
        self.irq_type = 0
        
 


    cdef void Write(self,WORD address,BYTE data):#$8000-$FFFF Memory write
        #print(hex(address),data)
        cdef WORD addr = address & 0xE001
        #print 'irq_occur: ',self.irq_occur
        if addr == 0x8000:
            self.reg[0] = data
            self.MMC3_SetBank_CPU()
            self.MMC3_SetBank_PPU()
                
        elif addr ==0x8001:
            self.reg[1] = data
            bank = self.reg[0] & 0x07
            if bank == 0x00:
                    self.chr01 = data & 0xFE
                    self.MMC3_SetBank_PPU()
            elif bank == 0x01:
                    self.chr23 = data & 0xFE
                    self.MMC3_SetBank_PPU()
            elif bank == 0x02:
                    self.chr4 = data
                    self.MMC3_SetBank_PPU()
            elif bank == 0x03:
                    self.chr5 = data
                    self.MMC3_SetBank_PPU()
            elif bank == 0x04:
                    self.chr6 = data
                    self.MMC3_SetBank_PPU()
            elif bank == 0x05:
                    self.chr7 = data
                    self.MMC3_SetBank_PPU()
            elif bank == 0x06:
                    self.prg0 = data
                    self.MMC3_SetBank_CPU()
            elif bank == 0x07:
                    self.prg1 = data
                    self.MMC3_SetBank_CPU()

        elif addr == 0xA000:
            self.reg[2] = data
            if data & 0x01:
                SetVRAM_Mirror(0)
            else:
                SetVRAM_Mirror(1)

        elif addr == 0xA001:
            self.reg[3] = data
                   
        elif addr == 0xC000:
            self.reg[4] = data
            # 修改前：此处还留着 “#self.irq_counter = data” 和 irq_type 判断的注释碎片。
            # 修改后：统一为只更新 latch；当前 counter 不立刻改变，新值要等下一个
            #         A12 上升沿 reload 时才生效。
            self.irq_latch = data

        elif addr == 0xC001:
            # 修改前：按 scanline<240 分两支——可见行置 irq_preset=0xFF，VBlank 行置
            #         irq_preset_vbl=0xFF，且都执行 irq_counter |= 0x80 打标记。
            # 修改后：不再区分扫描线相位，只置 irq_reload=1；下一个 A12 上升沿把
            #         latch 重装进 counter（NESdev 的 reload 标志语义）。
            self.reg[5] = data
            self.irq_reload = 1

        elif addr == 0xE000:
            self.reg[6] = data
            self.irq_enable = 0
            self.irq_request = 0
            # 【IRQ 修复 · 禁用时清挂起】禁用 IRQ 时同步清除 CPU 侧挂起的中断，避免残留中断误触发。
            # 修改前：无此行（CPU 侧 IRQ 状态从不清除）。
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )
            
        elif addr == 0xE001:
            self.reg[7] = data
            self.irq_enable = 1
            self.irq_request = 0
            # 【IRQ 修复 · 使能时清挂起】使能 IRQ 时同样先清除 CPU 侧挂起状态，保证从干净状态开始计数。
            # 修改前：无此行。
            self.nes.CPU.ClrIRQ( IRQ_MAPPER )


                    
    # 【已移除】这里曾定义 A12Clock(BYTE a12) 空接口（同时在 MAPPER 基类声明）。
    # MAPPER 是 cdef class，新增 cpdef 方法会改变基类 vtable / 对象布局，导致未重编的
    # mapper000/001/002/019/023/073 等 .pyd 运行时 SIGSEGV，故移除声明与实现。
    # MMC3 的等效 A12 上升沿改在下面的 HSync() 内部完成，功能不受影响。
    cpdef unsigned char HSync(self,WORD scanline, BYTE ppuShow):
        self.scanline = scanline
        # 修改前：只在 (0<=scanline<=239) && ppuShow 时进入计数，无下面的相位过滤。
        # 修改后：非可见行 / 关显示直接返回；并要求 BG 与 SPR 同时使能（PPUMASK bit3+bit4），
        #         用“每行一次的等效 A12 边沿”替代原来的“每扫描线固定递减一次”。
        if not (0 <= scanline <= 239) or not ppuShow:
            return 0
        # MMC3 的等效 A12 边沿：每行一次，且只有 BG 与 SPR 同时打开时才计数。
        # 修改前：无此判断，即使精灵被关闭也照常递减，IRQ 间隔与硬件不一致。
        if (PPUREG[1] & 0x18) != 0x18:
            return 0

        # 修改前：先处理 irq_preset_vbl / irq_preset 做相位重装，再 counter--；
        #         counter==0 时立刻 self.irq_counter = self.irq_latch，用“旧 latch”触发，
        #         handler 新写入的 latch 要到下一轮才生效，R1 写入整体错位一轮。
        # 修改后：遵循 NESdev 规范——counter==0 或 reload 标志置位时从 latch 重装并清标志，
        #         否则递减；counter 归 0 且使能时触发 IRQ，但 counter 保持 0，
        #         直到下一个边沿才用“此时最新的 latch”重载。
        if self.irq_counter == 0 or self.irq_reload:
            self.irq_counter = self.irq_latch
            self.irq_reload = 0
        else:
            self.irq_counter -= 1

        if self.irq_counter == 0 and self.irq_enable:
            self.irq_request = 0xFF
            # 修改前：这里紧跟一行 self.irq_counter = self.irq_latch（旧 latch 立即重装）。
            # 修改后：删除该行，统一交给上面“counter==0 -> 下一边沿 reload”的逻辑。
            self.nes.CPU.SetIRQ( IRQ_MAPPER )
        return 0


    cdef void MMC3_SetBank_CPU(self):
        if( self.reg[0] & 0x40 ):
            SetPROM_32K_Bank( PROM_8K_SIZE-2, self.prg1, self.prg0, PROM_8K_SIZE-1 );
        else:
            SetPROM_32K_Bank( self.prg0, self.prg1, PROM_8K_SIZE-2, PROM_8K_SIZE-1 );
    

    cdef void MMC3_SetBank_PPU(self):
        if( VROM_1K_SIZE ):
            if( self.reg[0] & 0x80 ):
                SetVROM_8K_Bank( self.chr4, self.chr5, self.chr6, self.chr7,
                                           self.chr01, self.chr01+1, self.chr23, self.chr23+1 )
            else:
                SetVROM_8K_Bank( self.chr01, self.chr01+1, self.chr23, self.chr23+1,
                                           self.chr4, self.chr5, self.chr6, self.chr7 );


        else:
            if ( self.reg[0] & 0x80 ):
                SetCRAM_1K_Bank( 4, (self.chr01+0)&0x07 )
                SetCRAM_1K_Bank( 5, (self.chr01+1)&0x07 )
                SetCRAM_1K_Bank( 6, (self.chr23+0)&0x07 )
                SetCRAM_1K_Bank( 7, (self.chr23+1)&0x07 )
                SetCRAM_1K_Bank( 0, (self.chr4)&0x07 )
                SetCRAM_1K_Bank( 1, (self.chr5)&0x07 )
                SetCRAM_1K_Bank( 2, (self.chr6)&0x07 )
                SetCRAM_1K_Bank( 3, (self.chr7)&0x07 )
            else:
                SetCRAM_1K_Bank( 0, (self.chr01+0)&0x07 )
                SetCRAM_1K_Bank( 1, (self.chr01+1)&0x07 )
                SetCRAM_1K_Bank( 2, (self.chr23+0)&0x07 )
                SetCRAM_1K_Bank( 3, (self.chr23+1)&0x07 )
                SetCRAM_1K_Bank( 4, (self.chr4)&0x07 )
                SetCRAM_1K_Bank( 5, (self.chr5)&0x07 )
                SetCRAM_1K_Bank( 6, (self.chr6)&0x07 )
                SetCRAM_1K_Bank( 7, (self.chr7)&0x07 )
               
                












        
