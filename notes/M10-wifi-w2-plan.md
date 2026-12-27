# M10 WiFi W2a 计划（读 MHI/BHI 寄存器，无 DMA）— 预研笔记 2026-12-27 19:35

前置：W1（0164，sweet_wifi.c）还没上机验证（m2-m7bu.img 已造好，等用户进 TWRP 后 round29w1.ps1 自动测）。
W1 通过（`SWEET WIFI: link up 17cb:1101`）后再做本步；W2a 本身零 DMA，风险低，只是读 BAR0。

## 参考
`research/ref-hakios-apollo/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c` 的 "step W2a" 段（apollo 行 709–796 附近，`mhi_look()`）。
入口处 `wifi_bring_up()` 在 W1 成功后若 `stage >= 2` 调 `mhi_look()`；所以 boot-arg 可用 `sweet_wifi=2` 表示 W1+W2a（stage 1 到 W1 止，与 0164 的 `sweet_wifi=1` 兼容——待实现时在 sweet_wifi.c 的 `sweet_wifi_init()` 里改成 stage 语义）。

## W2a 要做的（照抄 apollo，名字 run 改 sweet）
1. **BAR0 尺寸/地址**：读 `conf+0x10` 保存；写 `0xffffffff` 再读回求 size = `~(val & ~0xf)+1`；恢复。要求 size 非 0、≤ MEM_WINDOW_SIZE、非 IO BAR（`(low & 1)==0`）。`at = (MEM_WINDOW + size - 1) & ~(size-1)`（64-bit BAR 时写 high word `conf+0x14=0`；判断 `(low & 0x6)==0x4`）。写 `conf+0x10 = at | (low & 0xf)`。
2. **iATU region1（memory window）**：`ATU_REGION(n)=0x200*n`；LOWER_BASE=MEM_WINDOW(0x60300000)、UPPER_BASE=0、LIMIT=MEM_WINDOW+MEM_WINDOW_SIZE-1(0x03d00000 → 0x640fffff)、LOWER_TARGET=MEM_WINDOW、UPPER_TARGET=0、CTRL1=ATU_TYPE_MEM(0)、CTRL2=ATU_ENABLE(1<<31)。
3. **根端口转发 + 内存解码/主控**：`wr(dbi + 0x20, (((MEM_WINDOW+SIZE-1)>>16 & 0xfff0)<<16) | ((MEM_WINDOW>>16)&0xfff0))`；`conf+0x04 |= 0x6`（memory + bus master）。
4. **映射 BAR0**：`bar_mapped = min(size, 0x100000)`；`bar = ml_io_map(at, bar_mapped)`（at 为物理 0x60x00000 起始、对齐 size）。
5. **读 MHI/BHI 寄存器并打印**（sweet wifi: W2a: 前缀）：
   - `MHI_VER=bar+0x08`、`MHI_CFG=bar+0x10`、`MHI_BHI_OFF=bar+0x28`、`MHI_BHIE_OFF=bar+0x2c`、`MHI_STATUS=bar+0x48`（state=status>>8 & 0xff；bit0 ready；bit2 SYSTEM ERROR）
   - 打印 `BAR0 at %#x, %u KB (64-bit/32-bit); MHI version %#x, config %#x, BHI at +%#x, BHIe at +%#x; MHI state %u[, ready][, SYSTEM ERROR]`
   - 若 `bhi==0 || bhi==0xffffffff || bhi>=bar_mapped` → `W2a: no BHI block where MHI says (%#x)` 失败
   - `ee = rd(bar + bhi + BHI_EXECENV(0x28))`；打印 `W2a: the chip's execution environment: %u, %s; BHI status %#x, error %#x`（`BHI_STATUS=0x2c`、`BHI_ERRCODE=0x30`）；ee 名称表：0 PBL、1 SBL、2 AMSS、3 RDDM、4 WFW、5 PTHRU、6 EDL、7 FP、8 UEFI（其他 unknown）。
6. 需要的新宏（apollo W2a 段）：`MEM_WINDOW 0x60300000UL`、`MEM_WINDOW_SIZE 0x03d00000UL`、`ATU_REGION(n) 0x200*(n)`、`ATU_TYPE_MEM 0`、`MHI_*`/`BHI_*` 如上；`ATU_LOWER_BASE/LIMIT/UPPER_BASE/LOWER_TARGET/UPPER_TARGET/CTRL1/CTRL2` 与 `ATU_ENABLE` 已在 sweet_wifi.c（W1 段）定义（检查名字一致）。`bar/bar_mapped` 新 static（若不打算做 quiesce 清理可暂时不接）。

## 验收
- 日志出现 `SWEET WIFI: W2a DONE: the chip's MHI and BHI registers answer through BAR0` 类行（apollo 原文；我们的 sweet 版可在 `sweet_wifi_init` 打印 `SWEET WIFI: W2a ...`）。
- 期望 ee=0 (PBL) 或 2 (AMSS) 视固件是否已被别的 loader 加载；正常刚上电 QCA6390 应为 PBL（等 W2b 下载第一个镜像）。
- 失败无副作用：W1 quiesce 已经会拉低 PERST/WLAN_EN（若把 W2a 失败纳入 off 路径），不写 rootfs、不改手机状态；重启换回 m7bt/m7bu 即可。
- 硬件通路只依赖 pcie0 窗口 0x60300000（DTS ranges 已确认），不涉及 SMMU/DMA（那是 W2b/W2c）。

## fw 文件与后续 W2b/W3 外形（apollo 参考，12-27 19:56 记）
- apollo 的 `devices/mi-10t/userland/firmware.sh` 把 Wi-Fi 固件装到 rootfs `root/fw/`（内核 `hakios_wifi_file(name,&size)` 读）：`amss.bin`（交 MHI）、`m3.bin`、`board-2.bin`（linux-firmware ath11k/QCA6390/hw2.0）、`regdb.bin`、`bd_j3s.elf`（手机自己的 board 文件，boot-arg `wifi_bdf_phone=1`）；测试关联网络的 `network` 文件（第一行 SSID 第二行密码，`wifi_join=1`/`wifi_station=1` 用）。
- 我方 `research/fw-pdrm00/wifi/` 已有（ColorOS 13 提取，sha256 见 SOURCE-cos13.md）：`amss20.bin`（4,372,624 B）= amss、`m3.bin`、`bdwlan.elf`（odm）、`bdwlanu.elf`、`regdb.bin`（odm，19,348 B）、`board-2.bin`（linux-firmware），与 apollo 命名不同（amss20.bin / bdwlan.elf），接线时注意。
- 后续（未实现）：W2b = BHI 固件搬运（apollo pcie.c 797–1659，大量；amss.bin 经 MHI/BHI 送进 chip，需 DMA 缓冲）+ W2c（1659–2835：MHI 通道、RDDM/IPCR）+ `apollo_lx.c`（ath11k + linuxkpi 的 lx 层，HakiOS wifi/ lx 代码 2000+ 行）+ `hakios.wifi.c` 的 sta/scan/join；`userland/src/init.c:203` 把 `/flash/fw` bind 到 `/fw`。
