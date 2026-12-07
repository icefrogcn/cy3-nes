# 变更记录：TMNT2 贴图错误修复（MMC3 / Mapper 4 IRQ）

日期：2026-11-29

## 一、问题现象

`TMNT2.NES`（Mapper 4 / MMC3，256KB PRG + 256KB CHR）进入游戏后，屏幕中段出现一条由字母、数字组成的乱码横带，本应显示的是场景图块（地板 / 墙壁 / 角色）。`123.txt` 中记录的"贴图错误，原因未知"即指此现象。

## 二、根因分析

乱码不是 CHR bank 计算错误，而是 **MMC3 的 IRQ 从未送达 CPU**，导致游戏中途的 bank 切换不发生，字库 bank 被错误地当作场景图块显示。`mapper004.pyx` 中存在三重缺陷：

| # | 位置 | 缺陷 | 对照参考 |
|---|------|------|----------|
| 1 | `HSync()` 计数器归零分支 | 只置 `irq_request`，**未重装 `irq_counter = irq_latch`**，计数器卡死在 0 | 旧版 `mappers/mapper4.py` 有此句，Cython 移植时丢失 |
| 2 | `HSync()` 结尾 / `nes.pyx` | `HSync()` 注释掉 `return True` 恒返回 0；`nes.pyx` 中 16 处调用均丢弃返回值，不调用中断 | 旧版 `nes.py` 有 `if MAPPER.HSync(...): CPU.IRQ_NotPending()` |
| 3 | 中断送达方式 | `IRQ_NotPending()` 设置 `IRQ_FLAG=0x02`，但 `cpu.pyx` 用 `IRQ_MASK=~(NMI_FLAG\|IRQ_FLAG)=0xFC` 检测，0x02 被完全过滤 | `mapper019.pyx` 用 `CPU.SetIRQ(IRQ_MAPPER=0x10)`，能正常工作 |

**乱码形成机制**：MMC3 游戏用 IRQ 在扫描线中途切换 CHR bank 绘制状态栏 / 分屏。IRQ 不触发 → bank 切换不发生 → 含字母数字的 1KB CHR bank（实测为 `0xC8`）被当作场景图块画在屏幕中段。

## 三、本次修改

仅修改 `mapper004.pyx`，共 5 行新增；`nes.pyx` 及 CPU / PPU 代码均未改动。补丁见同目录 `mapper004_irq_fix.patch`。

1. 顶部新增中断源常量 `IRQ_MAPPER = 0x10`（与 `mapper019.pyx` 一致）。
2. 写 `$E000`（禁用 IRQ）时：`CPU.ClrIRQ(IRQ_MAPPER)`。
3. 写 `$E001`（使能 IRQ）时：`CPU.ClrIRQ(IRQ_MAPPER)`。
4. `HSync()` 计数器归零且 `irq_enable` 时：
   - 补上 `irq_counter = irq_latch`（计数器重装）；
   - 新增 `CPU.SetIRQ(IRQ_MAPPER)`（真正向 CPU 发出中断）。

修改后需重新编译 `mapper004.pyx` 生成 `.pyd` 才生效。

**源码内注释**：上述 4 处修改均在 `mapper004.pyx` 中以 `【IRQ 修复 1/4】`～`【IRQ 修复 4/4】` 标注了修改原因，并用注释保留了修改前的原状态（如"修改前：无此行"），便于回溯。

### 附：注释掉 APU 刷屏调试打印（2026-11-29 追加）

`apu_i8l.pyx:76` 的 `print('Sync:',cycles)` 会在每次 APU 时钟同步时刷屏，已注释：

```python
cdef void Sync(self, long cycles):
    # print('Sync:',cycles)  # 调试打印：每次 APU 同步时钟都会触发，运行时刷屏，已注释
```

该文件为 2026-05-22 的既有代码，非本次引入。已与 `mapper004.pyx` 一起重新编译，验证 `Sync:` 输出为 0 条，且 TMNT2 画面与修复版逐像素一致（diff=0）。

## 四、验证结果

| 游戏 | 验证内容 | 结果 |
|------|----------|------|
| TMNT2 | 700 帧后游戏画面 | 中段乱码消失，地板 / 墙壁 / 角色正常显示（改动 36605 像素） |
| SMB3 | 400 帧后标题画面 | "SUPER MARIO BROS 3" 完整清晰，无乱码、无回归（改动 3968 像素，仅截图时序差异） |

对比图：`irq3_tmnt2_cmp.png`（左 = 修复前，右 = 修复后）、`smb3_title_verified.png`（修复后标题）。

## 五、走过的弯路（请勿重复）

曾误判为 CHR bank 计算错误，把 `chr01/chr23 = data & 0xFE` 改为 `(data & 0x7F)<<1`。该改动虽让 TMNT2 乱码消失，但**破坏了 SMB3**（其写入 `0x78/0x7a`，bit7=0）——只是碰巧换掉了被错误显示的 bank，属掩盖症状。该改动已还原；现行 `& 0xFE` 符合 MMC3 规范，予以保留。

另一个教训：仅让 `HSync()` 返回请求、由 `nes.pyx` 调 `IRQ_NotPending()` 无效（IRQ_FLAG 被 IRQ_MASK 过滤），必须走 `SetIRQ(IRQ_MAPPER)` 路径。

## 六、环境备注

- 运行 / 编译均使用 Python 3.12：`/c/Python/Python312/python.exe`。
- 重编译需设置 `INCLUDE` / `LIB` 指向 VS18 BuildTools 与 Windows Kits 10（10.0.26100.0），`PATH` 加入 rc.exe 所在 `bin/x64` 目录。
- 截图取 `numpy.asarray(nes.PPU.m_lpScreenblit()).reshape(240,256,3)`，需 `[::-1]` 翻转才是正确朝向。
