# M11 — PDRM00 蓝牙（QCA6390 BT）前瞻可执行方案

> 2026-12-30 · 只读研究，未改代码、未碰手机/串口/CI/构建。唯一写入文件：本文件。
> 目标：在 `hackios-pdrm00`（OPPO Reno5 Pro+ PDRM00，SM8250 kona，iOS 16.7.16 20H392，XNU 树 `/root/work/w3/xnu`，补丁已到 0187）上把 QCA6390 蓝牙拉到「开关/扫描/配对/重启保留」可用。

## 0. 结论（TL;DR）

- **可行，先例极强**：`aTechGeekDev/ios-apollo`（MIT，Mi 10T，**同 SM8250 + 同 QCA6390 + 同 iOS 16.7.16 / 20H392**）已把蓝牙做到实测可用：开关、扫描、配对耳机、A2DP（921600 平滑）、HFP/AVRCP 连接、**重启后配对保留**（2026-10-30，boot 78）。
- **HakiOS 主线没有可用的 BT 驱动**：`/root/work/hakios/src/hakios.bt.c` 只有 143 行只读 GPIO 探针（为 WCN6750 写的，未运行）。`/root/work/hakios-apollo` 自述未做 BT；真正实现只在 `aTechGeekDev/ios-apollo`。
- 我们要搬的东西 = apollo `xnu/patches` **0136 / 0137 / 0141 / 0142 / 0143 / 0145**（内核，约 1,900 行，其中 0136 约 1,500 行）+ **0144**（文件系统定时 sync，配对持久化必须）+ **libsweet-bt.dylib**（注入 bluetoothd/BlueTool，561 行）+ rootfs 两小文件（bt-on.txt / launchd-disabled-bt.plist）+ 一条 `sweetinject=` cmdline。
- **最大缺口不在内核，而在用户态注入**：本仓库没有 apollo 的 `sweetinject` 机制（AMFI dyld 策略 + `kern.exec_inject`，补丁 0114/0124）。要么移植它（推荐），要么改成离线 patch rootfs 二进制。
- **与 WiFi 无依赖**：BT 走 QUPv3 SE6 UART，不经过 ath11k/PCIe；只与 WiFi 共享芯片和 aon 电源轨（smpa6）。`sweetwifi=12` 与 `sweetbt=6` 在 apollo 共存（boot 78 实证）。W1 甚至可以完全不动 WiFi 参数。
- 建议顺序：**W1（纯内核：GPIO/电源/时钟/GENI UART/ROM 识别/固件/扫描，`sweetbt=5`，不改用户态）→ W2（H4 kernel control + 本地应答 + 替换 BlueTool + 注入，`sweetbt=6`）→ W3（H4 槽修复 + 0144 持久化 + 921600 + 端到端）**。
- 新补丁编号 **0188 起**（本仓库 0159–0187 已用；不要照搬 apollo 的 0136 等编号）。**不能直接 `git apply`**：apollo 的 `sweet_rpmh.c` / `sweet_ufs.c` / `kern_exec.c` 上下文与本树不同，按函数搬运、重新编号。
- 预计：7–8 个补丁（0188–0195）+ 1 个用户态库 + 注入机制 + rootfs/固件嵌入小改；约 2,000 行内核；专职 1–2 周 / 6–10 次 boot 轮次。W1 约 2–4 天，W2 约 3–5 天，W3 约 0.5–2 天。

## 1. 硬件与拓扑（从 `device-report/fdt.dts` 核实）

### 1.1 UART：QUPv3 SE6（`/soc/qcom,qup_uart@998000`）

| 项 | 值 | 备注 |
|---|---|---|
| 节点 / compatible | `qcom,qup_uart@998000`，`qcom,msm-geni-serial-hs`，`status = "ok"`，`reg = <0x998000 0x4000>` | QUPv3_0 的 SE6（基址 0x980000 组，第 7 个 SE） |
| clocks | `<0x16 0x64> <0x16 0x84> <0x16 0x85>` → se-clk / m-ahb / s-ahb | GCC 索引 0x64=100（QUPV3 wrap0 S6）、0x84/0x85=132/133 |
| pinctrl default | `<0x265 0x266 0x267>`：gpio16 CTS、gpio17 RTS、gpio19 RX、gpio18 TX，function `gpio` | 上电前默认态 |
| pinctrl active/sleep | `<0x268 0x269 0x26a>`：gpio16+19 `qup6`（CTS/RX）、gpio17 `qup6`（RTS）、gpio18 `qup6`（TX） | 驱动应直接写 TLMM 把 16–19 设成 qup6（apollo `sweet_bt.c` 自包含） |
| 中断 | `interrupts-extended = <0x01 0x00 0x25f 0x04 0x51 0x13 0x00>` → GIC SPI **607 (0x25f)** level-high + TLMM **gpio19** 唤醒 | apollo 全轮询**不用中断**；W1 可不管 |
| 唤醒字节 | `qcom,wakeup-byte = <0xfd>` | in-band sleep：chip 睡时 host 先发 0xfd 唤醒（apollo `bt_service_ibs`） |
| 备注 | 原厂 DTS 里 UART 节点旁边还有 `qup_uart@984000`/`@98c000`? 等其它串口（disabled）；SE6 是唯一给 BT 的 | |

### 1.2 GPIO（TLMM north tile，`TLMM_NORTH_PA = 0x0f900000`；apollo 常量）

- **16=CTS、17=RTS、18=TX、19=RX**（SE6，功能 qup6）。
- **BT_EN = GPIO21 (0x15)**：`bt_qca6390` 节点 `qca,bt-reset-gpio = <0x51 0x15 0x00>`（TLMM phandle 0x51，pin 0x15，flag 0），pinctrl `bt_en_sleep`（gpio21）。高有效。apollo 上电顺序：先 rails 后 BT_EN，见 §3.1 step 4。
- **SW_CTRL = GPIO124 (0x7c)**：**PDRM00 的 DTS 里没有**（`grep -i 'sw.ctrl\|sw_ctrl\|swctrl' fdt.dts` 为空）。apollo 仍按 Android btpower/QCA 约定操作它：默认作**输入**读取（日志 `SWEET BT: step 4: BT_EN high; SW_CTRL reads %u`）；`sweetbtswctrl=1` 时改成输出高（"as umi does"）。=> 不要把它当必需；默认输入即可。
- **WiFi EN = GPIO20 (0x14)**：`qcom,cnss-qca6390@b0000000` 的 `wlan-en-gpio = <0x51 0x14 0x00>`（与 BT 的 21 分开）。

### 1.3 供电（RPMh；`/vendor/bt_qca6390`，compatible `qca,qca6390`）

| 属性 | phandle | RPMh 节点 / regulator | DTS 电压 | apollo 实际投的轨与电压 |
|---|---|---|---|---|
| `qca,bt-vdd-aon-supply` | 0x95 | `rpmh-regulator-smpa6` / `regulator-pm8150-s6` (pm8150_s6) | 950,000 µV (0xe7ef0) | **smpa6 @ 950 mV** |
| `qca,bt-vdd-rfa1-supply` | 0x97 | `rpmh-regulator-smpa5` / `regulator-pm8150-s5` (pm8150_s5) | 1,900,000 µV (0x1cfde0) | **smpa5 @ 1900 mV** |
| `qca,bt-vdd-rfa2-supply` | 0x98 | `regulator-pm8150a-s8` (pm8150a_s8；smpc8 组) | 1,350,000 µV (0x149970) | **smpc8 @ 1350 mV** |
| `qca,bt-vdd-asd-voltage-level` | （无 supply 属性） | — | 3,025,000–3,305,000 µV，`-current-level = <0x2710>` (10 mA) | **ldoa16 @ 3025 mV**（apollo 固定开） |

- WiFi 的 cnss 节点也引用同一个 aon（0x95）与自己的 rail；`sweet_rpmh.c` 里 apollo 新加的 `sweet_rpmh_bt_power()` 用 `rh_lock` + `rh_map/rh_lookup/rh_send(addr, mv, false)` 以 ACTIVE 投票保持这 4 路（**不关闭**；apollo 没有做下电释放，BT_EN 拉低即可），日志 `SWEET RPMH: Bluetooth %s at least %u mV`。
- 结论：BT 只要这 4 路 RPMh rail + GPIO21 + SE6 时钟就能独立启动；**不需要 ath11k/PCIe 先起**。共享 aon 轨与物理芯片只意味着两者可同时存在（apollo boot78 实证）。

### 1.4 时钟（GENI UART SE6）

- 115200：SE6 RCG 根 = **7.3728 MHz**（= GPLL0 偶输出 parent 6，经 RCG ×384/15625 双沿 M/N），UART 采样 ÷16（`0x48/0x4c = (div<<4)|1`，`div=4`）。
- 921600：0145 把 SE6 RCG 的 M/N/D 与 UART divider 重新编程（具体值见 0136 `sweet_bt_speeds[]` / 0145 hunk）。apollo 的 `bt_uart_clock()` 直接写 GCC 寄存器（**不用 clk 框架**），并保存/恢复原值（步骤 3–6）。
- SE6 对应 GCC 寄存器在 `bt_uart_clock`/`bt_uart_setup`（0136 :1276 / :411）；与 WiFi（PCIe/QRTR 侧）无时钟耦合。

## 2. 固件

### 2.1 文件、大小、sha256（`research/fw-pdrm00/bt/`，已核对）

| 文件 | 大小 | sha256 | 用途 | 是否必需 |
|---|---|---|---|---|
| `htbtfw20.tlv` | 205,836 B | `e4d3d107db0e5e76b4d4ee14961c35bdeeb3533f316c6ed23546ea120eaad286` | QCA6390 BT patch（TLV type 1） | **必需** |
| `htnv20.bin` | 5,815 B | `ad187a1d94c60cb39fd7bb30e1ddbb0c5dffbebc4e61f474dab21d482644eb1b` | QCA6390 NVM（TLV type 2） | **必需** |
| `htbtfw20.ver` | 36 B | `e9be04ffd8d06dea92f093134bce2870708d274ec095bcf2d4175ec63c59c761` | 版本字符串，驱动不读 | 否 |
| `htbtfw10.tlv` / `htnv10.bin` | 129,964 / 3,569 B | `c6ac59ea…` / `c7dabb87…` | 旧 10 系（WCN399x）配套 | 否 |
| `*.elf`？ | — | — | **不需要**：QCA6390 这一代用 TLV patch+NVM，不用 rampatch elf（`htbtfw10` 才是更老平台）；`bdwlan.elf` 是 WiFi BDF 与 BT 无关 | — |

- 来源：ColorOS 13 包 `D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip` → `RADIO/bluetooth.img`（BTFM.img，FAT）→ `image/htbtfw20.tlv`、`image/htnv20.bin`；已解到 `research/fw-pdrm00/bt/`，另有 `/root/work/fw-cos13/bt/image/`；真机 bluetooth 分区 `image/` 同名。与 `notes/M10-firmware-source.md:25` 的 sha256 一致。

### 2.2 格式（实测 + Linux btqca.c 对照；`%TEMP%\bt-plan\btqca.c/.h`、`hci_qca.c`）

- **外层 4 字节头**：`u8 type` + `u24 LE length`（= 文件长 − 4）。`htbtfw20.tlv` 头 `01 08 24 03` → type 1，len 205,832 ✓；`htnv20.bin` 头 `02 b3 16 00` → type 2，len 5,811 ✓；`htbtfw10.tlv` `01 a8 fb 01` type 1 len 129,960 ✓。
- **patch（type 1）**：4 字节头后是 `struct tlv_type_patch`（24 B）：`total_size=205,800`、`data_length=205,764`、`format_version=1`、`signature=0`、`download_mode=3`、`reserved1=0`、`product_id=0x0010`、`rom_build=0x0200`、`patch_version=0x4509`、`reserved2=0`、`entry=0`。**内部记录 Linux 与 apollo 都不解析**：整个文件（从 offset 0，含头）按 **243 字节**切段，用 vendor 命令 **0xfc00** 子命令 **0x1e** 下发：`params = [0x1e, part_len, chunk…]`。`download_mode=3` → **只有最后一段等 VSE ack**（6 字节 `0xff` 事件 `[0,4,0]`？或 8 字节 vendor CC，见 §3.1 `sweet_bt_qca_tlv_ack`）；前面段不等。apollo 日志：`SWEET BT: firmware record type 1 taken: 205832 bytes, NNN segments`。
- **NVM（type 2）**：4 字节头后是记录序列，每条 **12 字节头**：`tag_id u16 | tag_len u16 | reserved u32 | reserved u32` + `tag_len` 字节数据；本文件共 **51 条**、总长 5,815（off 4→5815 正好结束）。其中 **tag `0x11`（17，EDL_TAG_ID_HCI / HCI transport）唯一一条 17 字节**，值开头 `15 11 22 00 2e 00 …`：
  - `data[0] |= 0x80`：打开 in-band sleep（Linux 做法；apollo 的 `sweet_bt_qca6390_nvm_prepare` 至少会把 `data[hci+1]` 写成所选速率 index——0136 写 `0` = QCA_BAUDRATE_115200，0145 写 `sweetbtbaud` 对应 index；QCA6390 用 `data[1]`，更老 ROME 用 `data[2]`）。
  - `data[1]` 现状 `0x11` 是 NVM 默认的 transport 速率 index；下载前必须改成与 `sweetbtbaud` 一致，否则固件跑起来后切速会失联。
  - 其余 tag 原样保留。下载同样 0xfc00/0x1e 243 字节分段，**每段都等 ack**；日志 `firmware record type 2 taken: 5811 bytes, NN segments`。
- 其它 opcode（`hci_qca.c` / btqca.h）：`0xfc00` EDL patch req（`0x1e` 写段，`0x19` 取版本）；`0xfc14` **EDL_WRITE_BD_ADDR_OPCODE**（写 BD_ADDR）；`0xfc17`（`[0x14,0]` 关诊断 log）；`0xfc48` set baudrate；`0x0c03` reset；`0x1001`/`0x1002`/`0x1009` 读版本/支持命令/BD_ADDR。
- **加载位置**：apollo 的 0136 用 `bt_file("patch"/"nvm")` 从 ADT 的 **`/sweet-bt`** 节点读属性（`mkadt.py --bt-fw` 生成）。本仓库 ADT 为 `port/pdrm00/adt/pdrm00.adt`（`strings` 里既无 `sweet-bt` 也无 `mac-address`，`ref-tools/mkadt.py` 也无 bt 选项）→ **W1 建议改用 0176 的思路：从 `research/fw-pdrm00/bt/` 生成 `sweet_bt_fw_data.h` 把两个 blob 编进内核**（不依赖重生成 ADT）；备选才是给 mkadt/ADT 加 `/sweet-bt` 属性。

## 3. 可借鉴实现

### 3.1 `aTechGeekDev/ios-apollo`（主参考；MIT；iOS 16.7.16 20H392；2026-11-18 main）

本机副本：`%TEMP%\bt-plan\z\ios-apollo-main\`（整仓 zip，`xnu/patches` 186 个补丁）、`%TEMP%\bt-plan\apollo\`（只拷 BT 相关 + NOTES.md + 0136/0137/0141/0142/0143/0145 patch、`sweet_bt_inject.c`、`bt.yml`、`bt-on.txt`、`pull-bt-fw.sh`）、`%TEMP%\bt-plan\apollo-mkadt.py`；`%TEMP%\bt-plan\z\ios-apollo-main\NOTES.md` 是 413 KB 完整笔记。

**内核补丁（`xnu/patches/`）**

| 补丁 | 规模 | 作用 |
|---|---|---|
| `0136-apollo-bluetooth-qca6390.patch` | 1,615 行 diff；新增 `bsd/dev/sweet_bt.c`（约 1,280 行）+ `bsd/dev/sweet_bt.h`（约 149 行）+ `iokit/Kernel/arm/SweetBluetooth.cpp`（82 行）；改 `sweet_rpmh.c`（+`sweet_rpmh_bt_power`）、`sweet_ufs.c`（`sweet_wifi_init()` 后调 `sweet_bt_init()`）、`bsd/conf/files`（`bsd/dev/sweet_bt.c standard`）、`iokit/conf/files.arm64`（`SweetBluetooth.cpp`）；boot-arg `sweetbt=0..6`、`sweetbtlog`、`sweetbtdelay`、`sweetbtswctrl` | **全部核心**：GPIO/电源/时钟/GENI UART/固件/扫描/H4 kernel control/IOKit 节点 |
| `0137-apollo-bt-address-order.patch` | 小 | BD_ADDR 字节序/写回修正（别漏） |
| `0141-apollo-bt-answer-vendor-commands.patch` | +154/−3 | 内核本地应答 `0xfcxx`、`0x0c5a`、`0x0c5b`、`sweetbtfake=`；vendor 应答 = status 0 + 回显首参数 + 8 个零字节；Read Local Supported Commands 的 octet 18 `|= 0x0c`；`sweetbtvsc=0` 关 |
| `0142-apollo-bt-transport-speed-bytes.patch` | +12/−1 | `transport-speed` 从 OSNumber 改 4 字节 OSData `00 c2 01 00`（115200） |
| `0143-apollo-bt-keep-legacy-le-mode.patch` | +16/−7 | 本地应答 `0x204a`（LE Read Periodic Advertiser List Size → status 0 + size 0），避免 chip 进 extended advertising 后拒 legacy 扫描 |
| `0145-apollo-bt-faster-uart.patch` | +180/−49 | `sweetbtbaud`（默认 **921600**）：ROM 版本后 `0xfc48 [index]` → 改 GENI 时钟/divider → NVM tag 17 同 index → 验证；失败回退 115200 重启芯片 |
| `0144-apollo-sync-file-systems.patch` | 47 行 | 非 BT 但**配对持久化必需**：`sweet_ufs.c` 新线程每 `sweetsync` 秒（默认 10）调用 `sync_internal()`（VFS_SYNC MNT_NOWAIT）；日志 `SWEET UFS: file systems synced every %u s (sweetsync)` |

**0136 的 `sweet_bt.c` 结构（关键函数，补丁行号）**：`sweet_rpmh_bt_power`(:44) · `sweet_bt_h4_push`(:126) · `sweet_bt_cc_status`(:190) · `sweet_bt_qca_tlv_ack`(:201) · `sweet_bt_qca6390_nvm_prepare`(:214) · `bt_read/write/le16/le32/file`(:368–397) · `bt_uart_setup`(:411) · `bt_uart_quiesce`(:438) · `bt_loopback`(:476) · `bt_rx_capture`(:541) · `bt_rx_frame`(:576) · `bt_uart_tx`(:616) · `bt_service_ibs`(:657) · `bt_hci_command`(:674) · `bt_qca_download`(:738) · `bt_adt_address`(:775) · `bt_qca_firmware`(:791) · `bt_radio_scan`(:908) · `bt_control_connect/disconnect/send/getopt/setopt/worker/start`(:1009–1231) · `bt_uart_clock`(:1276) · `bt_gpio`(:1294) · `bt_clocks_running`(:1301) · `bt_chip`(:1311) · `bt_run`(:1431) · `bt_thread`(:1495) · `sweet_bt_init`(:1507) · `SweetBluetoothSetReady/Publish`(:1563/:1571)。

**运行序列（boot-arg `sweetbt=N`，做 steps 1..N）**
- 1–2：时钟现场、UART 配置（`bt_uart_setup`：0x48/0x4c divider、0x258/0x22c/0x25c/0x260/0x264/0x284=0x4380e/0x288=0xc3e0e/0x268/0x28c/0x26c/0x294=160/0x2a4/0x2a8/0x80c=1/0x810/0x814=6、清 M/S IRQ）。
- 3：UART 内部环回 8 字节（日志 `SWEET BT: step 3: loopback %s: %u of %u bytes in %u us`）。
- 4：BT_EN 高、SW_CTRL 读、`sweet_rpmh_bt_power()`、`0xfc00 [0x19]` 读 ROM 版本（日志 `SWEET BT: step 4: THE CHIP ANSWERS from its ROM: HCI %#x, manufacturer %u, subversion %#x`；失败 `step 4: clocks or rails failed: errno %d`）。
- 5：`bt_qca_firmware()`：`0xfc00 [0x19]` → 必须 **product 0x10 / ROM 0x200 / SoC 0x400a0200**（`SWEET BT: QCA product %#x, ROM %#x, SoC %#x, patch %#x`，不符打印 `not the QCA6390 ...`）；校验 patch 头 product/rom；下载 patch（mode 3 仅末段 ack）→ `delay(10000)` → 下载 NVM（每段 ack）→ `0xfc17 [0x14,0]` → `0x0c03` reset → `0x1001` 读版本（15 字节，manufacturer le16(e+11)==29，subversion le16(e+13)≠0x0d2b；日志 `SWEET BT: THE FIRMWARE RUNS: HCI %#x, LMP %#x, subversion %#x`）→ `0x1002` 读 64 字节 Supported Commands → 若 `/chosen mac-address-bluetooth0` 存在（6B 单播非零）用 `0xfc14` 逆序写 BD_ADDR → `0x1009` 读 BD_ADDR（`address[i]=event[12-i]`；零/组播报 `the chip's address is not one a device can have`）→ `bt_radio_scan()`：`0x0c01` Set Event Mask `[ff ff fb ff 07 f8 bf 3d]`、`0x2001` `[2,0..]`、`0x200b` `[0,0x60,0,0x30,0,0,0]`、`0x200c [1,1]` 收 3 s（计 0x3e 子事件 2）、`0x200c [0,0]`；`0x0401` Inquiry `[0x33,0x8b,0x9e,2,0]` 4 s（计 0x02/0x22/0x2f，0x01 结束）。日志 `SWEET BT: LE scan: %u advertisements heard (stop: %d)`、`SWEET BT: classic inquiry: %u answers%s; in-band sleep: %u wakes, %u sleeps`、`SWEET BT: THE RADIO HEARS: %u LE advertisements, %u classic devices`。
- 6：注册 **stream kernel control `com.sweet.bluetooth`**（`ctl_register`；`bt_control_connect/send/getopt/setopt` 只入队/存 termios；**只有 worker 线程碰 UART**，1 ms 轮询，H4 分帧 cmd/acl/sco/event，IBS 唤醒 0xfd，`bt_uart_tx` 忙等）；同时 `SweetBluetoothPublish()` 建 IOKit registry 节点 `bluetooth`：`local-mac-address`、`SweetBluetoothSupportedCommands`(64B)、`transport-speed`（0142 后 4B OSData）、`compatible="qca,qca6390"`、`SweetBluetoothReady`；`SweetBluetoothSetReady(bool)` 供 BlueTool stand-in 查询。启动日志 `SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"`；H4 连接时 `SWEET BT: H4: connected (uid 501, unit 1)`。
- 说明：apollo 的 `bt_adt_address` 读 `/chosen mac-address-bluetooth0`（其 mkadt 用 WiFi MAC+1 生成）。我们 ADT 无该属性 → 走"chip 自带地址"分支（NVM tag 0x02 等），日志 `the chip's address: its own (the ADT has none for Bluetooth)`；只有报 `not one a device can have` 时才需补地址（可用 WiFi MAC+1 调 `0xfc14`，参考 apollo mkadt 规则）。

**用户态 `libsweet-bt.dylib`（`userland/bt-inject/`，`sweet_bt_inject.c` 561 行 / 23,755 B）**
- 构造器按 `getprogname()` 分流：
  - **bluetoothd**：设 `BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200`、`BT_BAUDRATE=115200`；`fix_h4_transport()`：若 image offset **0x844228** 的 H4 transport 表项（id 1、name "H4"、槽 +0x60 stack-stopped 为空）则填入（否则关 BT 会在 pc 0 崩，boot 76）；日志 `sweet-bt: bluetoothd: H4 transport's stack-stopped handler filled`。
  - **BlueTool**：改 LC_MAIN 入口（20H392 entryoff **0x1c110**，首字 `0xd10143ff`）为 `ldr x16,#8; br x16; .quad bluetool_main`；`bluetool_main` 以 `com.apple.BlueTool` 注册 XPC（uid 0/501），`RunBuiltinScript boot/init` → `controller_ready()`（registry `SweetBluetoothReady` + `CTLIOCGINFO com.sweet.bluetooth`；返回 0/ENODEV/EIO），`deepsleep` → 0（否则 bluetoothd 报 "Clean power off failed" → abort()，boot 77），其它 ENOTSUP。Apple 的 BlueTool 永不运行。`sweetbtool=0` 可切回原版（调试用）；`sweetbtlog=1` 开日志；`sweetbtpatch=1` 旧权宜（默认关）。
- 构建：`.github/workflows/bt.yml`（macos-15，`xcrun -sdk iphoneos clang -dynamiclib` + `codesign -s - -f`，artifact `sweet-bt`）；`tools/pull-bt-fw.sh` 拉固件；`tools/root-files/bt-on.txt` + `launchd-disabled-bt.plist`（只禁 `fairplayd.H2`、放行 bluetoothd）；`tools/sweet-root-add.sh` 把库装到 `/usr/local/lib/`。
- 启动 cmdline（apollo boot 78 实证）：
  `debug=0xc serial=3 cpus=8 keepsyms=1 -enable_kprintf_spam -noprogress rd=ufsroot0 unentitled_ios_sim_launch=1 ignition_level=1 wdt_test=no_user_checkin ufsrw=1 rootrw=1 launchd_unsecure_cache=1 wdt=-1 ufslogsecs=1 sweetwifi=12 apollo_audio=5 sweetbt=6 sweetbtlog=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool`
  （GPU+BT 双组语法 `sweetinject=libA:names;libB:names`，apollo 未实测；`sweetnull=` 列被库顶替/屏蔽的 daemon）。

**apollo 需要的注入机制（`sweetinject`，本仓库缺失）**
- `0114`：`sweet_amfi.c` 加 AMFI dyld policy（`AMFI_SYSCALL_CHECK_DYLD_POLICY 0x5a`、flags 0xff、`PE_parse_boot_argn("sweetinject", inject, …)`、`mac_policy_register`）~17 行；`kern_exec.c` 加 `sweet_exec_inject(imgp, env, size)`，在 `exec_extract_strings` 的 `ip_envc++` 处解析 `sweetinject=LIBRARY:NAME[,NAME...][;…]` 并 `exec_add_user_string`（~50+20 行）。
- `0124`：加 sysctl `0x60`（`sweetamfistate`）供查询。
- 另 `sweetnull=` 也是 apollo 的机制（把被替换 daemon 的 launchd 空槽处理掉）。

**apollo 实战史（NOTES 735–884，boot 68–78；排错顺序直接照抄）**
- 68：注入库后 image base 算错 → 改为按 MH_EXECUTE 扫描；69–70：Apple BlueTool 打不开 UART → 重启循环（先 patch bluetoothd 读 result，后决定替换 BlueTool）；71–73：power-on 卡住（权限不是门槛，gate 是 controller init）；**74**：`-[__NSCFNumber getBytes:range:]` 崩 → `transport-speed` 是 OSNumber → 0142；**75**：chip 进 extended advertising 拒 `0x2007/0x200b`（status 0x0c），bluetoothd `Bluetooth error - restarting` reason 712 → 0143；**76**：可用（开关/扫描/配对/A2DP 有卡顿），关 BT 崩 → H4 槽 +0x60 → libsweet-bt `fix_h4_transport`；**77**：关 BT abort（deepsleep 回 ENOTSUP 45 → "Clean power off failed" → abort；lib 改回 0）、A2DP 卡（115200 ≈11 KB/s < AAC 256 kbit/s）、配对重启丢（plist 未 sync）→ deepsleep→0 + 0144 + 0145；**78**：全部通过：`SWEET UFS: file systems synced every 10 s`、`the UART now runs at 921600 baud`、固件 ~3 s（115200 时 ~18 s）、`THE FIRMWARE RUNS`、`THE RADIO IS UP`、`H4: connected`、启动即 `pairedDev list size = 1`、1 次 bluetoothd 启动、0 崩、0 重启；A2DP 流畅，HFP/AVRCP 连接，配对跨重启保留。
- 已知无害/未做：`0x0804` Sniff 被拒 0x0c（仅省电）；HFP SCO 通话音频未测（QCA 可能走 PCM 不走 HCI）；GPU bridge+BT 同启未试。

**注意事项（照搬时容易踩）**
- 0145 之后用户态 env 仍是 `BT_HCI_TRANSPORT=H4:POSIX:com.sweet.bluetooth,115200` / `BT_BAUDRATE=115200`（boot78 实证），**实际 UART 速率由内核 `sweetbtbaud` 决定**；0145 放开了控制端 termios 只接受 115200 的检查（只保存不校验）。不要自作主张把 lib 改成 921600。
- 0136 的 `bt_hci_command` 是轮询、`delay(10)`、最多 100000 轮（~10 s）；`0xfc00` ack 判定：8 字节 CC+`0x1e`，或 6 字节 `0xff` vendor 事件；`0xfc14` 等 vendor 0xff 事件；慢命令收 Command Status（事件 0x0f，7 字节，e[5..6]=opcode）。
- 0136 依赖 apollo 版的 `sweet_rpmh.c`（`rh_lock`/`rh_map`/`rh_lookup`/`rh_send` 签名）与 `sweet_ufs.c`（在 `sweet_wifi_init()` 后插入 `sweet_bt_init()`）；w3 树里有同名 `rh_*`，但文件内容/行号不同，必须重定位 hunk。
- 0141/0143 只在 **内核**答；`0x0c5a` → status 0 + setting 0；vendor 应答必须 10 字节以上（空答会触发 aci_vsc assert）；`sweetbtfake=0xOP,…` 可补漏。
- 20H392 用户态偏移（0x844228 / 0x1c110）理论上可直接复用（我们也是 20H392，见 `notes/STATUS.md`），但**本次未核对 root30.img 中的 bluetoothd/BlueTool 字节**，移植前要 `sha256sum`/比对（若 rootfs 被改过需重定位）。

### 3.2 HakiOS 主线 `hakios.bt.c`（`/root/work/hakios/src/hakios.bt.c`）

- **143 行 / 6,333 B**；目标 WCN6750（POCO X5 Pro/redwood）；boot-arg `bt=1` 才跑；只读 TLMM 三针（GPIO 84=WL_EN?、85=BT_EN、86=SW_CTRL），不写；`say/look/look_again/bt_init`，`bt_again` 用 thread_call 30 s 后重读；`ml_io_map` + `loader_log_putc`；**COMPILED ONLY，从未运行**。
- 依赖：`kern/thread_call.h`、`PE_parse_boot_argn`、`ml_io_map`。**没有 UART/HCI/固件/内核控制**。→ HakiOS 主线没有现成 BT 驱动可搬；唯一可借鉴的是"读 TLMM 三针"的探测思路（引脚号也不对：我们是 21/124）。

### 3.3 UniXNU / unixnu-sheng（WCN7850，SM8550，iPadOS 27）

- `/root/work/unixnu-sheng/drivers/QcaBluetooth/` 是**未初始化的 git submodule**（本地空；commit a4740937…）。上游 `UniXNU/QcaBluetooth`："Qualcomm WCN7850 Bluetooth driver"（2026-11 建）；目录（GitHub API 读树）：`qbt_core.c` 26,414 B、`qbt_geni.c` 10,583、`qbt_geni_regs.h`、`qbt_internal.h`、`qbt_linux.c` 6,782、`qbt_transport.c` 21,455、`qbt_tty.c` 16,906、`include/{qbt.h,qbt_geni.h,qbt_transport.h}`、`shim/qbt_linux.h`、`userland/{BlueTool.c,Type0.c}`。
- 状态：**仅 WCN7850 验证**（SM8550 + iPadOS 27，firmware 是 `hmtbtfw20.tlv` 231,484 B / `hmtnv20.bin` 9,036 B，UART14）；与 QCA6390 的固件格式/opcode/时钟差异大，**不能直接用**；`unixnu-sheng` 的 `drivers/QcaBluetooth` 占位 + `build-qca-bluetooth.py`（10,920 B，按配置生成/编出 `QcaBluetooth.o` 之类）与 `BluetoothProbe.cpp`（30,124 B）/`BluetoothFirmware.c`（2,372 B，把固件包进 __DATA）只提供"打包+探测"思路。`notes`/报告（`ipados27-*`）未把它用于 QCA6390。
- 结论：**不采用**；只作为"若 apollo 代码有坑时"的第二种实现参考（尤其 GENI 与 tty 分层）。

### 3.4 其它先例（联网检索）

- **umi**（`JopangJovan/hackios-xnu-kernel-umi`，Mi 10，同 QCA6390，iOS 16.5 20F66）：`umi_bluetool.c` 替换 BlueTool（XPC listener 答 boot/init，ENOTSUP 其余）；`inject_bluetooth.c` patch bluetoothd（关 Broadcom/Apple vendor 段、允许 LE Set Random Address、跳过 erroneous-data-reporting init、设置 debug prefs）。apollo 早期即参考它。
- **dada**（`superboyyy/hakios-arm64e-dada`，Xiaomi 15，iOS 26）：BlueTool exec swap；内核答 `0xfcxx`、`0x0c5a/0x0c5b`、`dadabt_fake=`，并把 Supported Commands octet 18 置 0x0c。
- **Linux**（`%TEMP%\bt-plan\{hci_qca.c,btqca.c,btqca.h}`）：`qca_get_baudrate_value()`（hci_qca.c:1282；115200→:1293、921600→:1301）、`qca_tlv_check_data()`（btqca.c:230；NVM tag 17 改 `data[0]|=0x80`、`data[1]=user_baud_rate`）、`EDL_PATCH_TLV_REQ_CMD 0x1e`、`EDL_WRITE_BD_ADDR_OPCODE 0xFC14`；QCA6390 的 hci_qca 用 TLV 文件，无 elf。
- 未发现 SM8250 上 HakiOS 主线（非 apollo）的 BT 可用记录。

## 4. 我们 w3 树（`/root/work/w3/xnu`）现状与缺口

### 4.1 已有
- 已应用 0159–0187 全部补丁（repo `xnu/patches` 29 个，w3 为现场树）。`bsd/dev` 有：`sweet_wifi.c`（2,324 行）+ `hakios.*`（apollo_lx/apollo_qrtr/apple80211/net/qmi/sta/wifi_stub）+ `sweet_geni.c`（**仅 I2C 触摸**，343 行，不能直接当 UART 用）+ `sweet_rpmh.c`（428 行；自含 `rh_lock`/`rh_map`/`rh_lookup`/`rh_send`；`sweet_rpmh_vreg_enable()` 只支持 LDO）+ `sweet_ufs.c` + `sweet_amfi.c`（`bsd/kern/`）。
- IOKit arm：`SweetBacklight/Battery/CPU/Entitlements/Framebuffer/KeyStore/PlatformExpert/Surface/Watchdog`（**无 SweetBluetooth/SweetWLAN**）。
- WiFi 固件走 0176 的生成头 `hakios.wifi_fw_data.h`（1700 行级）编进内核，不读 rootfs `/fw`、不改 ADT。→ BT 固件可照此。
- 内核线程（`sweet_ufs` 的 `sweet_log_thread`）、RPMh、`kern_ctl`（XNU 基础，`bsd/kern/kern_control.c`）均可用；`sweet_ufs.c` 无 `sync_internal`/`sweetsync`。

### 4.2 缺口（按阻塞顺序）

| # | 缺口 | 说明 / 选择 |
|---|---|---|
| A | **用户态注入机制**（最大） | 本仓库无 `kern.exec_inject`、无 AMFI dyld policy。**A1 推荐**：移植 apollo 0114+0124 到 w3（kern_exec.c / sweet_amfi.c；注意我们 `sweet_amfi.c` 在 `bsd/kern/`，上下文不同），cmdline 加 `sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool` 与 `sweetnull=…,bluetoothd,BlueTool`；root30 加 dylib。**A2 备选**：离线 patch/替换 root30 里的 BlueTool（exec swap）与 bluetoothd（H4 槽），无需 dyld 注入，但 rootfs 每次重建都要重打、更脆；20H392 偏移需先核对。 |
| B | **内核 BT 驱动** | 移植 0136+0137：新增 `bsd/dev/sweet_bt.c`+`sweet_bt.h`+`iokit/Kernel/arm/SweetBluetooth.cpp`；`bt_file()` 改为静态固件表（生成 `sweet_bt_fw_data.h`）；`sweet_rpmh_bt_power` 重定位；`sweet_ufs.c` 在 wifi init 后调 `sweet_bt_init()`；`bsd/conf/files`、`iokit/conf/files.arm64` 各加一行。 |
| C | **内核↔bluetoothd 接口** | stream kernel control `com.sweet.bluetooth`（`ctl_register`、`kern_ctl` 的 connect/send/getopt/setopt）；IOKit `bluetooth` 节点（`local-mac-address`、`transport-speed` 4B OSData、`SweetBluetoothSupportedCommands`、`SweetBluetoothReady`）；**不改 bluetoothd 本体**。 |
| D | **持久化** | 0144 的 `sync_internal()` 定时线程（w3 无；XNU 有 `sync_internal()`，需确认原型/导出）；否则强制重启后配对 plist 丢（boot 77 实证）。 |
| E | **rootfs 启动** | bluetoothd 要被 launchd 拉起：apollo `bt-on.txt` + `launchd-disabled-bt.plist`（只禁 fairplayd.H2）；我们 root30（root25 基础上为 wifid 改过 launchd）需加类似处理；`/usr/local/lib/libsweet-bt.dylib` 入库；可能还要 `sweetnull=`。 |
| F | **用户态库构建** | `libsweet-bt.dylib` 需 macOS + iPhoneOS SDK（apollo `bt.yml`）。我们没有现成 bt workflow → 需要 CI 或 mac 构建（本次按约束不动 CI；作为待办）。 |
| G | **编号/回归** | 新补丁 0188+；建议 `0188-sweet-bt-core`（0136+0137）、`0189-bt-vendor-answers`（0141）、`0190-bt-transport-speed`（0142）、`0191-bt-legacy-le`（0143）、`0192-bt-faster-uart`（0145）、`0193-sweet-sync`（0144）、`0194-sweetinject`（0114+0124）。或按体验把 0141–0143 合进 0189。 |

## 5. 分步实施计划

### W1 — 最小验证：电源 + GENI UART + ROM 识别 + 固件 + 扫描（纯内核，不动用户态/rootfs）

**内容**
1. `0188`：移植 0136 的 step 1–5 子集（`bt_chip` 到 `bt_radio_scan`）+ 0137；先不移植 step 6 kernel control / IOKit；不切 921600（`sweetbtbaud` 用 115200）。约 900–1,100 行新增。文件：`bsd/dev/sweet_bt.c`、`sweet_bt.h`；`sweet_rpmh.c` 末尾加 `sweet_rpmh_bt_power`；`sweet_ufs.c` 调 `sweet_bt_init`；`bsd/conf/files` 加 `bsd/dev/sweet_bt.c standard`。
2. 固件：脚本从 `research/fw-pdrm00/bt/{htbtfw20.tlv,htnv20.bin}` 生成 `sweet_bt_fw_data.h`（参照 `.tmp/mk0176.py` 生成 wifi 头的做法），把 `bt_file()` 改成返回静态数组；不改 ADT。若坚持 apollo 原样（`/sweet-bt` ADT 属性），需给 ADT 重生成/打补丁加属性（`ref-tools/mkadt.py` 目前无此选项）。
3. 构建/启动：照常 `fastboot boot` 新 kernel + 现有 root30 + cmdline 末尾加 `sweetbt=5 sweetbtlog=1`（其余不动；`sweetwifi=12` 保持）。

**预期串口日志判据（按序）**
1. `SWEET RPMH: Bluetooth … at least … mV`（4 路轨）
2. `SWEET BT: step 3: loopback ok: 8 of 8 bytes in … us`
3. `SWEET BT: step 4: BT_EN high; SW_CTRL reads 0`（或 1）
4. `SWEET BT: step 4: THE CHIP ANSWERS from its ROM: HCI 0x…, manufacturer 29, subversion 0x…`
5. `SWEET BT: QCA product 0x10, ROM 0x200, SoC 0x400a0200, patch 0x4509`
6. `SWEET BT: firmware record type 1 taken: 205832 bytes, … segments` → `… record type 2 taken: 5811 bytes, … segments`
7. `SWEET BT: THE FIRMWARE RUNS: HCI 0x…, LMP 0x…, subversion 0x…`
8. `SWEET BT: the chip's address: its own (the ADT has none for Bluetooth)`
9. `SWEET BT: LE scan: N advertisements heard (stop: 0)`（N>0 若周围有 BLE 设备）→ `SWEET BT: classic inquiry: M answers…` → `SWEET BT: THE RADIO HEARS: N LE advertisements, M classic devices`
10. 收尾：`SWEET BT: step 5: errno 0; BT_EN low again`（成功路径）

**失败回退**
- 无 RPMH 日志/`step 4: clocks or rails failed` → 查 `sweet_rpmh_bt_power` 重定位（w3 的 `rh_*` 签名）、`sweetbtdelay=` 放大、先 `sweetbt=4`（只上电+ROM版本）验证供电时钟。
- `step 4` 无 ROM 应答 → 查 BT_EN/SW_CTRL、pinctrl（16–19 设 qup6）、`sweetbt=3` 看环回；uart 寄存器按 0136 `bt_uart_setup`。
- `not the QCA6390` / patch product 不符 → 固件文件不对/加载错；确认 sha256 与 §2.1 一致。
- `firmware record type … refused` / `HCI 0xfc00 timed out` → 检查 243 分段、mode 3 只末段 ack、等待延时（`sweetbtdelay`）；`0xfc17`/`0x0c03` 顺序。
- `the chip's address is not one a device can have` → NVM 地址无效；临时用 `0xfc14` 写 WiFi MAC+1（或 ADT 加 `mac-address-bluetooth0`）。
- 最坏回退：不传 `sweetbt=` 参数则 `sweet_bt_init` 什么都不做（0136 设计），零副作用 → 对现有 WiFi/触控/用户态无回归风险（`sweet_ufs.c` 的初始化调用只在 boot-arg 存在时起作用）。

**工作量/风险**：约 1,000 行移植 + 生成脚本；2–4 天；2–4 次 boot；中低风险（纯内核、无用户态改动）。预计 1–2 个补丁（0188；若拆切速再 +1）。

### W2 — H4 通道 + 本地应答 + 替换 BlueTool（到 bluetoothd "Stack initialization complete"/Settings 开关可用）

**内容**
1. 内核：`0189`/`0190` 移植 0136 的 step 6（`com.sweet.bluetooth` kernel control、worker、H4 分帧、IBS）+ `SweetBluetooth.cpp`（IOKit 节点、OSData、Supported Commands、Ready）+ 0141（vendor 应答、octet 18 \|=0x0c、`sweetbtfake`）+ 0142 + 0143（0x204a）+ 0145（921600、0xfc48、NVM tag17、回退）。可先 `sweetbtbaud=115200` 跑通再切。
2. 注入：`0191` 移植 0114+0124（`sweetinject`）→ 需要改 `kern_exec.c`、`sweet_amfi.c`（w3 在 `bsd/kern/`）；或者先走 A2（离线 patch root30 的 BlueTool/bluetoothd）做一次快速验证。
3. 用户态：构建 `libsweet-bt.dylib`（apollo `sweet_bt_inject.c` 可直接用；核对 20H392 偏移）、放 `/usr/local/lib/`；root30 加 `bt-on.txt`/`launchd-disabled-bt.plist`；cmdline：`sweetbt=6 sweetbtlog=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool`（保留 `sweetwifi`、`apollo_audio` 等现有项）。

**预期串口日志判据**
- 内核：`SWEET BT: THE RADIO IS UP for iOS: H4 at com.sweet.bluetooth, registry entry "bluetooth"`；用户开 BT 后 `SWEET BT: H4: connected (uid 501, unit 1)`；`SWEET BT: iOS: HCI 0x…. answered here, not sent to the chip`（大量 0xfcxx/0x0c5b/0x204a）；无 `refused by the chip`；`Supported Commands given octet 18 = 0x8f`。
- 用户态：`sweet-bt: BlueTool: main() at … now goes to our responder`、`BlueTool (ours): RunBuiltinScript boot -> result 0` / `init -> result 0`；`sweet-bt: bluetoothd: H4 transport's stack-stopped handler filled`；bluetoothd `Stack initialization complete`、`Turning BT on`；无 `Bluetooth error - restarting`、无 `CRASH bluetoothd`、无 `XPCServiceConnection (com.apple.BlueTool) finalized` 循环。
- 若 `sweetbt=5` 通过但 `sweetbt=6` 后 bluetoothd 仍 grey：查是否 `H4: connected`；没有则 `com.sweet.bluetooth` 名字/socket 路径；有则看 `btd:` 行。

**失败回退**
- `refused by the chip (Command Status): 0xc` 指向某个 opcode → 若为 extended advertising 类（0x204a 等）本地答；否则 `sweetbtfake=0xOP`；避免回到 bluetoothd 重启循环。
- `refused by the chip` 无、但 bluetoothd 报 controller init 超时 → H4 端点没把字节送到（看 `bt_control_worker` 日志/RX）；查 transport-speed 是否 4B OSData（0142）、Supported Commands 长度 71。
- BlueTool 仍被 Apple 版运行（XPC finalized 循环 / 无 `sweet-bt:` 日志）→ 注入没生效：确认 `sweetinject=` 是否被 AMFI 放行（`sweetamfistate` sysctl）、库路径、`sweetnull=`；回退 A2 离线替换。
- `-[__NSCFNumber getBytes:range:]` → 0142 未生效；`0x204a`/`0x2007` refused → 0143 未生效；关 BT 崩 pc 0 → H4 槽未填（lib 未注入/偏移不对）；deepsleep 非 0 → BlueTool stand-in 未生效。
- `sweetbt=6` 后其它系统异常：不传 `sweetbt` 即完全回退。

**工作量/风险**：内核 +~350 行（0141–0145）+ step6 ~400 行（0136 内）+ C++ 82 行 + 注入 ~80–120 行；用户态库可直接用 apollo 源；3–5 天 + 2–4 次 boot；**本阶段风险最高**（用户态注入/AMFI、库构建、20H392 偏移核对、rootfs 启动 bluetoothd）。

### W3 — 端到端可用（开关/扫描/配对/音频/重启保留）

**内容**：加 `0193` 0144 sync 线程（`sweet_ufs.c`：`sweet_sync_thread`，`sweetsync` 默认 10，日志 `SWEET UFS: file systems synced every %u s (sweetsync)`；确认 w3 的 `sync_internal` 可用）；`sweetbtbaud` 默认 921600（0145 已在）；rootfs/cmdline 定稿；核对配对 plist 落盘、A2DP 流畅、关→开不崩、重启后 `pairedDev list size = 1`。HFP 通话音频（SCO）另查（apollo 未测）。

**判据**：`SWEET UFS: file systems synced every 10 s (sweetsync)`；`SWEET BT: the UART now runs at 921600 baud (sweetbtbaud)`；`firmware record … taken …` 在 ~3 s 内（115200 时 ~18 s）；设置开关可开；扫描可见设备；配对成功；`pairedDev list size = 1`（重启后）；`A2DP Source result 0` / `AVDTP_CONNECT_CFM`；`Handsfree Gateway SLC connected`；AVRCP；关 BT `deepsleep -> result 0`、无 `CRASH bluetoothd`、0 重启；音乐不卡。

**失败回退**：`… baud did not work (errno …): the chip is started over at 115200` → 切速路径失败，用 `sweetbtbaud=115200` 先保功能（仅 A2DP 会卡）；配对重启丢 → 0144 未生效（看 sync 日志）；关 BT 崩 → H4 槽/deepsleep；`0x0804` refused 0xc 无害。

### 总量与依赖
- **补丁**：7–8 个（0188–0195），新增 ~1,900–2,300 行内核（0136 ≈1,500 + 0141/0145 ≈330 + 0144 47 + 注入 ≈100 + 适配）；用户态 1 个库（apollo 现成 561 行）+ rootfs 2 小文件；专职 1–2 周 / 6–10 次 boot。
- **依赖 WiFi？不依赖**（无代码/固件/传输耦合；仅共享 aon rail 与芯片）。apollo boot78 是 `sweetwifi=12` 与 `sweetbt=6` 同开。建议 W1 保持现有 wifi 参数不动；若怀疑干扰可试 `sweetwifi=0`（仅推断，未实测）。
- **可并行**：W1 内核移植（sweet_bt.c/sweet_bt.h/rpmh/ufs）与 W2 的注入机制（0114/0124）及 libsweet-bt 构建准备可并行；W2 合流验收。
- **建议优先级**：P1（WiFi join 之后或与其并行）；W1 独立价值高、回退零成本，建议先做。

## 6. 最可能的坑（按可能性排序）

1. **没有 `sweetinject`**：bluetoothd 不加载 libsweet-bt、BlueTool 不被替换 → 整个用户态链路失效。必须先解决 A1（移植 0114/0124）或 A2（离线 patch rootfs）。
2. **BlueTool 必须替换**（Apple 原版驱动不了 QCA；不替换就是 XPC 循环 + controller init 卡住，boot 67–73 反复验证）。
3. **`0x204a` 必须本地答**：否则 QCA 进 extended advertising，随后 `0x2007/0x200b` 被拒 0x0c → bluetoothd 重启（reason 712）。
4. **`transport-speed` 必须是 4 字节 OSData**（不是 OSNumber）——否则 bluetoothd 在 `CFDataGetBytes` 崩。
5. **H4 transport 表 +0x60 槽要填**（关 BT 崩 pc 0），**BlueTool deepsleep 要回 0**（否则 "Clean power off failed" → abort()）。
6. **用户态 20H392 偏移未核对**：`bluetoothd` image offset 0x844228（H4 表）、`BlueTool` entryoff 0x1c110/首字 0xd10143df?（apollo 记 `0xd10143ff`）——需对 root30.img 的二进制核对；不一致要重定位，否则填错地址直接崩。
7. **固件加载路径**：w3 没有 ADT `/sweet-bt` → 必须改 `bt_file()` 为内置表（或重建 ADT）；忘记会得到 `no firmware in the ADT`。
8. **补丁上下文不匹配**：0136/0141… jz 不能 `git apply`；`sweet_rpmh.c`/`sweet_ufs.c` 在 w3 已不同于 apollo；手工 rebase，并注意 `sweet_ufs.c` 里 `sweet_bt_init()` 的插入点。
9. **`sweetbtbaud` 与 NVM tag 17 / termios 三者**：切 921600 时 RCG M/N/D、UART divider、`0xfc48 [index]`、NVM `data[1]` 必须同一个 index；否则固件后无响应。用户态 env 保持 115200（apollo 实证）；内核 termios 只保存不校验。
10. **SW_CTRL GPIO124 不在 DTS**：按 apollo 默认输入读；别盲设输出；`sweetbtswctrl=1` 可试。
11. **配对跨重启丢**：不加 0144 的 `sync_internal` 必现（keychain 的 SQLite 有 fsync 保留、cfprefsd plist 不落盘）。
12. **115200 只够扫描/配对**：A2DP AAC 256 kbit/s 会卡（boot 77 实测）；921600 才平滑（~92 B/ms，1 ms 轮询，128 B FIFO 够）。3.2 Mbaud 更快但 1 ms 轮询会溢出（apollo 未做）。
13. 不要用 `hakios.bt.c` 的 WCN6750 引脚（84/85/86）；也不要依赖它。
14. `sweet_bt.c` 全轮询；`delay(10)` 100000 轮（~10 s）超时；若调试需要 `sweetbtdelay=`（加大各步延时）。
15. `0x0804` Sniff 被拒 0xc 无害；HFP SCO 通话音频可能走 PCM（未验证）。
16. 用户态库需要 macOS/iOS SDK 构建（apollo `bt.yml` 可照抄）；CI 本次按约束不动，作为后续待办。

## 7. 待核实 / 未做（研究边界）

- 未读 `root30.img`：bluetoothd / BlueTool 是否与 apollo 20H392 一致未验证；未验证 root30 上 bluetoothd 是否已被 launchd 启动。
- 未编译/未运行任何代码；所有日志判据来自 apollo 源码/笔记，不是本机实测。
- `UniXNU/QcaBluetooth` 未拉取源码（submodule 空、GitHub 仅读目录/README）；其结论仅供参考。
- 未确认 w3 `kern_control`/`ctl_register` 编译状态、`sync_internal` 原型导出、w3 `sweet_rpmh.c` 的 `rh_*` 与 apollo 0136 的精确兼容性（看代码后确认）。
- `pdrm00.adt` 中 `/sweet-bt`、`mac-address-bluetooth0` 均无（`strings` 未见）；`chosen` 里 WiFi MAC 来源为我们 cmdline 的 `wifi_mac=`（沿用），BT 地址按需派生。

## 8. 参考文件索引

- 本仓库：`device-report/fdt.dts`（UART :27452、bt_qca6390 :33809、cnss :7850、regulators :5757/:5767/:6200 附近）；`research/fw-pdrm00/bt/`；`notes/M10-firmware-source.md`；`notes/M10-wifi-w3-plan.md`（:45 提到 BT）；`notes/M9-precedents.md`（:50）；`notes/STATUS.md`（:40 BT 0%）；`xnu/patches/`（0159–0187）；`port/pdrm00/adt/pdrm00.adt`；`ref-tools/mkadt.py`。
- `/root/work/w3/xnu`（现场树；`bsd/dev/{sweet_wifi,sweet_geni,sweet_rpmh,sweet_ufs}.c`，`bsd/conf/files` :107/:112/:113/:408，`iokit/Kernel/arm/Sweet*`，`iokit/conf/files.arm64`）。
- `/root/work/hakios/src/hakios.bt.c`（143 行）；`/root/work/hakios-apollo`；`/root/work/unixnu-sheng`。
- 本机下载（Windows）：`%TEMP%\bt-plan\z\ios-apollo-main\`（整仓，`xnu/patches/` 186 个，含 `0144-apollo-sync-file-systems.patch`）；`%TEMP%\bt-plan\apollo\{0136,0137,0141,0142,0143,0145}*.patch`、`sweet_bt_inject.c`、`bt.yml`、`bt-on.txt`、`pull-bt-fw.sh`、`README.md`、`NOTES.md`；`%TEMP%\bt-plan\apollo-mkadt.py`；`%TEMP%\bt-plan\{hci_qca.c,btqca.c,btqca.h}`；探针 `probe1..33.sh`。
- 联网来源：`github.com/aTechGeekDev/ios-apollo`（README、`xnu/patches`、`userland/bt-inject/`、`tools/`、`.github/workflows/bt.yml`）；`github.com/UniXNU/QcaBluetooth`；`JopangJovan/hackios-xnu-kernel-umi`；`superboyyy/hakios-arm64e-dada`。
