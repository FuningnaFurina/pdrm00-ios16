# M10 — WiFi（QCA6390）移植准备与方案（2026-12-27）

> 状态：离线研究完成，未改任何内核/镜像。等 root29 录音连续验证通过后，本项是下一个修复目标。
> 红线不变：不写 boot/system/super；一切 `fastboot boot` + TWRP；PMIC 只读；补丁只追加。
> 规则：先例优先 —— 本方案几乎全部按 **HakiOS-apollo**（小米 Mi 10T，同 SM8250 + 同一颗 QCA6390）成功实现照搬适配。

## 0. 结论先行

- 硬件：SM8250 + **QCA6390**；总线 **PCIe0（1c00000 RC）+ MHI**；节点 `qcom,cnss-qca6390@b0000000`；`pcie0_rp/cnss_pci`。我们 DTS 与 apollo 的关键值基本一致（同一代高通参考设计）：
  - `wlan-en-gpio = TLMM 20`、`perst-gpio = TLMM 79`、`wake-gpio = TLMM 81`
  - `qcom,wlan-rc-num = 0`、`linux,pci-domain = 0`、`qcom,phy-status-offset = 0x814` bit 6
  - `reg`：`1c00000/0x3000`（RC）、`1c06000/0x1000`（PHY）、`60000000/0xf1d`（DBI）、`60000f20/0xa8`、`60001000/0x1000`、`60100000/0x100000`
  - vreg：1p8=1.2V（`0x124f80`）、0p9=0.88V（`0xd6d80`）、cx level `0x100`
  - cnss rails：aon 0.95V（`0xe7ef0`）、io 1.8V（`0x1b7740`）、rfa1 ~1.9V（`0x1cfde0`）、rfa2 1.35V（`0x149970`）
  - PHY sequence 在 DTS `qcom,pcie@1c00000` 里（我们 DTS 有完整 100+ 组 `addr val delay`；apollo 驱动注释说 99 写，需按我们 fdt 的 sequence 生成表）
  - SMMU：`cnss_pci_iommu_group`，iommu-dma-addr-pool `0xa0000000 0x10000000`、fastmap/coherent
- **现成成功先例（已核实）**：**HakiOS-apollo**（`enesuzun2002/hakios-apollo` 分支 `apollo`，已归档转发到 Pistachio-Project/UniXNU）；README「What works」明确 **Wi-Fi: Settings lists networks and joins them**。原理：Linux 上游 `ath11k`（7.0.14，未改）跑在 FreeBSD 15.1 LinuxKPI 头 + HakiOS 自写 `wifi/lx` 适配层 + 设备 PCIe/QRTR/QMI 驱动 + apple80211/sta 胶水。
- 我要做的：把这套从 apollo 搬到 **sweet xnu（iOS 16.5，PDRM00）**；最大工作量：① LinuxKPI + ath11k 引入与编译（脚本现成，改前缀/路径）；② apollo PCIe 上电/RC 初始化改 PDRM00 DTS 值；③ 接线（RPMh/时钟/GPIO/IOMMU 中断）；④ apple80211/wifid 与 rootfs 固件。
- 固件（12-27 18:38 更新：全部齐了，见 `research/fw-pdrm00/SOURCE-cos13.md` / `notes/M10-firmware-source.md`）：从 `D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（ColorOS 13）解出：`modem.img` qca6390/ → `amss20.bin`（4,372,624 B sha 6397b0d0…，新版，部署名 amss.bin）、`m3.bin`（sha ffde7562…）、`bdwlan.elf`（57,932 B sha 7fdb…）+ `bdwlan.e01..e1a`/`e25` + `Data.msc`；`odm.img` etc/wifi/ → **`regdb.bin`（19,348 B sha f9bc516a…）**、`bdwlan.elf`（57,908 B sha b71205…）、`bdwlanu.elf`；`board-2.bin`（linux-firmware sha 4aa9f0fe…）。**PDRM00 没有 `bd_j3s.elf`（那是小米 10T/apollo 的板文件名），本机板文件命名 = `bdwlan.elf` + `bdwlan.eXX`**。同时得到蓝牙 `bt/htbtfw20.tlv`（sha e4d3d107…）/`htnv20.bin`（sha ad187a1d…）与振动 `haptic/aw8697_haptic.bin`（5,765 B sha 7b2b4df4…）、`awinic_haptic_params.bin`、`awinic_haptic_gun_params.bin`、`tfa98xx.cnt` 等。旧 amss20/m3 已挪 `wifi/old-superseded/`。apollo 把固件放 rootfs **`/fw/`** 根：`/fw/amss.bin /fw/m3.bin /fw/board-2.bin /fw/regdb.bin /fw/bd_j3s.elf`；我们对应 `/fw/{amss.bin,m3.bin,board-2.bin,regdb.bin,bdwlan.elf}`（+ `bdwlan.eXX`/`bdwlanu.elf` 备用），wlfw 里文件名要改成 bdwlan.elf/regdb.bin（+ 可选 `/fw/network` 两行 SSID/密码；mac 用 boot-arg `wifi_mac=`）。

## 1. 参考材料（WSL 路径）

- **`/root/work/hakios-apollo/`**（2026-12-27 sparse clone，8.1 MB，分支 apollo）
  - `devices/mi-10t/`：`device.conf`、`boot-args.sh`（`apollo_wifi=5 apollo_wifi_rddm=0 wifi_bdf_phone=1 wifi_station=1`，有 `fw-wifi-apollo/mac` 时加 `wifi_mac=`）、`README.md`
  - `devices/mi-10t/tools/mk-ath11k.sh`（7.8 KB，QCA6390 版 ath11k 编译脚本，见 §4）
  - `devices/mi-10t/wifi/lx/`：`include/apollo_prefix.h`（前缀改 `apollo_lx_os_*`，导出 `apollo_lx_prepare/start/stop/transmit`）、`patches/{qmi-ddr-range,qmi-align}.patch`、`src/lx_bus_pci.c`（30.7 KB，QCA6390 PCIe 总线，替代 lx_bus.c）
  - `devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c`（162 KB：QCA6390 上电→PCIe→MHI 全流程；头注释有完整步骤）、`hakios.apollo_qrtr.c`、`hakios.apollo_lx.c`；`devices/mi-10t/xnu/files/bsd/sys/hakios.apollo_wifi.h`；`devices/mi-10t/xnu/mi-10t.patch`（板级 XNU 补丁）
  - `devices/mi-10t/pull-firmware.sh`：固件清单与手机路径；`devices/mi-10t/userland/firmware.sh`：固件进 rootfs `/fw/`
  - `tools/mk-ath11k.sh`（10.4 KB，Linux 7.0.14 + FreeBSD 15.1-RELEASE LinuxKPI 头 + `wifi/lx/patches/*`；clang `-target arm64-apple-ios16.5 -mkernel`；产 `xnu-deps/build/ath11k/out/ath11k.o` + `stubs.txt`）
  - `xnu/files/bsd/dev/`：`hakios.wifi.c`（190,363 B，4394 行，状态机 + boot-args `wifi*=…`）、`hakios.wlfw.c`、`hakios.sta.c`、`hakios.apple80211.c`（28,955 B）、`hakios.lx.c`（15,508 B：lx_os_* 内核侧实现）、`hakios.qmi.c`、`hakios.qrtr.c` 等
  - `xnu/files/bsd/sys/hakios.lx.h`（6,156 B）、`hakios.qrtr.h`、`hakios.qmi.h`
  - `wifi/lx/`：`src/lx_80211.c`（79,267 B）、`lx_base.c`（31,220）、`lx_bus.c`（29,768，POCO 用）、`lx_wpa.c`（16,118）、`lx.h`、`lx_wpa.h`、`include/`（linux shims：of、rhashtable、soc/qcom/qmi.h、machine、sys 等）、`patches/` 6 个（include-linux-*.patch、include-net-cfg80211/mac80211）
  - `userland/`：`com.hakios.wifi.plist`（657 B）、`rc.jobs.wifipw`（489 B）、`src/wifipw_test.c`（3,987 B）
  - `devices/mi-10t/README.md`：设备层说明（xnu 文件按 `hakios.*` 命名覆盖/新增 + mi-10t.patch）
- **`research/ref-apollo/UniXNU-apollo-main/`**：同一套的 UniXNU 侧简化版（patch 0001/0002、package/ath11k-lx、mk 脚本、proprietary-files.txt）
- **`/root/work/hakios/`**：HakiOS 主线（README 的 boot-args 说明：`wifi= wifi_step=N` 1..16 及 `wifi_new/wifi_pause/wifi_fine/wifi_wait/wifi_watch/wifi_listen/wifi_ask/wifi_cal/wifi_ready/wifi_mission/wifi_radio_read/wifi_keep/wifi_dirty/wifi_again/wifi_return/wifi_smmu=1|2/wifi_mac/wifi_scan/wifi_join/wifi_station/wifi_file/wifi_irq/wifi_ba/wifi_wide/wifi_lx_step/wifi_lx=1`）
- **审计笔记**：`/root/work/hk-wifi-bringup.md`（hakios.wifi.c W1–W13 坑）、`/root/work/hk-wifi-stack.md`（lx_wpa/lx_80211/lx_base/lx_bus W1–W12：lx_wpa 只发不收/未回 4 帧、未处理 802.11 管理帧等）
- 我们自己的树：`/root/work/x158/xnu`（`bsd/dev` 仅 sweet_*）、产物 `research/artifacts/kNN/`、`port/pdrm00/shim/`、`tools/`。

## 2. 关键 boot-args（apollo 实测值）

`apollo_wifi=5 apollo_wifi_rddm=0 wifi_bdf_phone=1 wifi_station=1 [wifi_mac=AA:BB:CC:DD:EE:FF]`
（`apollo_wifi=N` 在 apollo_input.c 里只在 device=apollo 生效；我们需要 `sweet_wifi=` 之类的开关，阶段值参照 `apollo_wifi=1..5`，详见 `hakios.apollo_pcie.c`/`hakios.wifi.c` 注释）。
`wifi_station=1` 时从 `/fw/network` 读 SSID/密码自动连接；`wifi_scan/join=` 可用于手动测试。

## 3. 待做步骤（W0–W5，按依赖排序）

### W0 固件与路径（半天，部分已做）
- [x] `research/fw-pdrm00/wifi/board-2.bin`（231,980 B，sha256 `4aa9f0fe15e9e2b6f9bb13b7187ed8ce035d9d46fb65fac5d5eba2c4e7edc091`，linux-firmware）——已下载。
- [x] `amss20.bin`（4,323,472 B，sha256 46c760fb…）→ 部署名 `amss.bin`；`m3.bin`（266,684 B，sha256 c8fd9f3b…）。
- [x] **板文件与 `regdb.bin`**：12-27 已从 ColorOS 13 官方全量包解出（`modem.img` 的 `image/qca6390/bdwlan.elf`+`bdwlan.eXX`；`odm.img` 的 `etc/wifi/regdb.bin`、`bdwlan.elf`、`bdwlanu.elf`）。PDRM00 **无** `bd_j3s.elf`（apollo 命名），wlfw/lx 层硬编码的 `bd_j3s.elf`/`regdb_xiaomi.bin` 需改为 `bdwlan.elf`/`regdb.bin`；`amss20.bin`/`m3.bin` 换为 ColorOS 13 新版（旧版留档）。
- [x] 蓝牙固件（`bt/htbtfw20.tlv`、`htnv20.bin`）与振动固件（`haptic/aw8697_haptic.bin` 等）、`tfa98xx.cnt` 同步从该包解出。`W0` 只剩 rootfs `/fw` 注入方式待做。
- [ ] 决定 rootfs 注入方式：把 `/fw/amss.bin`、`m3.bin`、`board-2.bin`、`regdb.bin`、`bd_j3s.elf` 放进 root 镜像（同 root26 的 `root/*stage*` 流程/QEMU HFS+ 注入，参考 `tools/wsl/hfsvm-putroot27.sh` 向 `/fw` 写文件；先确认现有镜像里 `/fw` 是否已有 adsp 等文件）。
- [ ] （可选）`/fw/network`（SSID/密码）或 `fw-wifi/wifi_mac`：apollo 从 `adb shell dumpsys wifi | grep wifi_sta_factory_mac_address` 获取；我们可在 Android 里用同样命令获取后写 boot-arg `wifi_mac=`（不写进镜像）。

### W1 PCIe 上电 + 链路训练 + 枚举（最大难点之一，1–3 天）
- 以 `hakios.apollo_pcie.c`（162 KB）为蓝本做 `sweet_wifi_pcie.c`（或 `sweet_pcie.c`），按我们 DTS 改：
  - RPMh vote：`smpa6` 0.95V（aon/dig）、`smpa4` 1.8V（io）、`smpa5` 1.9V（rfa1）、`smpc8` 1.35V（rfa2）、`smpf2` 0.95V（PMU，qcom,cmd_db_name）；PCIe：`ldoa5` 0.88V、`ldoa9` 1.2V，`cx.lvl=0x100`；注意 **TCS 分配**（apollo 用 TCS1；我们 sweet_rpmh.c/sweet_adsp.c 已用哪些 TCS 需查，别冲突；RPMh 现成封装见 `sweet_rpmh.c`/`sweet_adsp.c`）。顺序：rails 上电 → 100 ms 后 `WLAN_EN`（TLMM 20）拉高 → 等 60 ms。
  - 时钟：`pcie_0` power domain（GDSCR `0x16b004`，需按 PDRM00 地址核）、6 个 `pcie_0` branch（`0x52008` bit0–5）、aux 19.2 MHz XO、PHY refgen GPLL0 100 MHz、TBU 时钟、WiFi 时钟参考。用我们 `sweet_` 时钟/寄存器 helper；gcc 基址/偏移参考 apollo 注释并对照我们 DTS `clocks`（`0x16` phandle 的 gcc 节点与 indices）。
  - 引脚：CLKREQ（GPIO 80，pci_e0）、PERST#（GPIO 79，训练前拉低）、WAKE（GPIO 81）；GPIO 配置方式见 `sweet_touch.c`/`sweet_spmi.c` 的 TLMM 访问。
  - PHY：复位（GCC `0x6c01c`）；按 **我们 DTS 的 `qcom,phy-sequence`**（`device-report/fdt.dts:10557`，约 100+ 组 addr/val/delay，注意是 120+ 组三元组）生成写表到 `0x1c06000`；PCS 就绪判断 `0x814` bit6。
  - 链路：控制器复位（GCC `0x6b000`）；PARF 设为 root complex；100 ms 后放 PERST#；等 LTSSM；经 iATU 读 device id（期望 `17cb:1101`）。失败时实现 `apollo_wifi_quiesce()` 对应（PERST#/WLAN_EN 放下）+ 掉电回滚；所有寄存器访问前必须保证时钟/电源已上。
  - 调试：照 apollo 的 `apollo_wifi_step`/`sweet_wifi_step` 分级打印（每步写 /dev/console/ring 或 kprintf），boot-arg 控制步骤数，方便逐阶段上机。
- 参考我们已有的 `sweet_adsp.c`（RPMh/TCS/时钟/固件加载模式）、`sweet_smmu.c`、`sweet_touch.c`（TLMM GPIO）。PCIe 需要 SMMU 的上下文 bank 映射（apollo PCIe 驱动里有 SMMU 设置/ATU；我们 sweet_smmu 是否支持给 PCIe 建 domain 需查）。

### W2 内核胶水层（3–6 天）
- 把 apollo 的下列文件迁入我们 xnu 树（`bsd/dev/`、`bsd/sys/`），改名/前缀 `hakios.`→`sweet_`/`sweet_wifi_`：
  - `hakios.apollo_pcie.c`（→ sweet 版，见 W1）、`hakios.apollo_qrtr.c`（QRTR 总线，18.9 KB）、`hakios.apollo_lx.c`（lx_os_* 内核实现，24.6 KB）、`hakios.lx.c`（15.5 KB；与 apollo_lx 区别/关系待读）、`hakios.qmi.c`/`.h`、`hakios.wifi.c`（状态机 + MHI/固件下发 + boot-args）、`hakios.wlfw.c`、`hakios.sta.c`、`hakios.apple80211.c`、`hakios.wifi.h`/`hakios.qrtr.h` 等。
  - 需要核对它们调用的通用内核原语（APIs）：`IORegistry`/`IOKit`? `thread_call`、`workqueue`、`task`、`kauth`、`bpf`（apple80211 可能用到）、`mach` 时钟/IRQ（`sweet_` 树已有 `kern/locks` 等）。HakiOS 主线有这些文件，读它们以确认依赖；apollo 版即针对 iOS 16.5 xnu（我们有 xnu 树补丁机制，CI xnu.yml 直接打 patch）。
  - 中断（MHI MSI/PCIe）、固件加载 `/fw/...` 路径读取（IOS 下 rootfs 直接读文件，见 sweet_adsp 的固件加载代码）。
- 量级估计：W2 需要把 HakiOS/apollo 这 6–8 个文件（约 400 KB 源码）引入，api 兼容性评估 + 编译修错。

### W3 LinuxKPI + ath11k 编译（脚本现成，1–2 天 + CI 改造）
- 按 `/root/work/hakios-apollo/tools/mk-ath11k.sh`：下载 Linux `7.0.14` tar（sha256 de9999…）+ FreeBSD `15.1-RELEASE` 头（S 目录），打 `wifi/lx/patches/{include-linux-device.h,include-linux-etherdevice.h,include-linux-io.h,include-linux-socket.h,include-net-cfg80211.h,include-net-mac80211.h}`；
- 按 `devices/mi-10t/tools/mk-ath11k.sh`：`DRIVER="core hal qmi ce hw fw htc wmi mac reg peer dp dp_rx dp_tx hal_rx hal_tx dbring p2p"`，`SHARED="lx_base lx_80211 lx_wpa"`，`lx_bus_pci.c` 替代 `lx_bus.c`，改 `apollo_prefix.h`→`sweet_prefix.h`（内核导出符号 `sweet_lx_os_*`、`qmi_*`/`hakios_qmi_*`/`sweet_wifi_*` 过滤），编译 `-target arm64-apple-ios16.5 -mkernel -DLINUXKPI_VERSION=70000`，POOL_SIZE 64MB/POOL_RINGS 28MB（QCA6390 专用，改自 lx_base.c），link 成 `out/ath11k-sweet.o`（导出 prepare/start/stop/transmit）。
- 集成到我们构建：Linux/FreeBSD tar 很大（约 150+253 MB）不能进仓库；CI 在 macOS 上需要网络取包与 clang/ld64（CI runner 有 clang；ld 可用 `ld64.lld`? apollo 用 xnu-deps/host/bin/ld64；需评估）。或离线在 WSL 用 clang 交叉编（我们 WSL 有 clang? 检查）后把产出的 `ath11k-sweet.o` 提交到 `research/artifacts/` 并让 kernel link 纳入（体积可能 1–3 MB，可行）——**建议离线编译，把目标文件入库**，避免 CI 复杂度。
- 内核链接：`xnu.yml` 的 kernel 构建要并入该 `.o`（改 `tools/` 的 kernel build 脚本/patch）；导出 `sweet_lx_prepare/start/stop/transmit` 与 `qmi_*` 符号。

### W4 userspace / Apple80211 / 固件（2–4 天）
- `apple80211` 接口由 `hakios.apple80211.c` 提供（核对我们 wifid 是否存在？iOS `wifid` 进程；rootfs 有 `/usr/sbin/wifid`）。boot-arg 开 wifi 后由 launchd 启 wifid。
- apollo userland：`com.hakios.wifi.plist`（升级为 `com.sweet.wifi` / 或直接用现有 launchd 注入机制）、`wifipw`（WiFi 电源控制？）、`rc.jobs.wifipw`、`wifipw_test.c`（测试工具）；读它们确定要装哪些二进制/服务。
- rootfs：`/fw/{amss.bin,m3.bin,board-2.bin,regdb.bin,bd_j3s.elf}`、`/fw/network`（可选）、launchd 作业加入（用我们 `mk-rectest-plist.py`/launchd plist 注入流程）。
- 命名：为了与已装 HakiOS apple80211 兼容？sweet 树目前没有；把 apollo 的 `hakios.apple80211.c` 直接改名/前缀保留即可。**注意 shadow 冲突**：`hakios.wifi.c` 等用 `hakios.` 前缀，我们其他驱动全用 `sweet_`，引入时统一改为 `sweet_` 前缀以避免与已存在的 `sweet_` atomics/globals 重名（用脚本批量重命名 + 导出符号表检查）。

### W5 上机验证
- boot-args：`sweet_wifi=5 sweet_wifi_rddm=0 wifi_bdf_phone=1 wifi_station=1`（最终我们的命名）；看串口/ring `wifi:` 步进到哪（W1 第一阶段先验证 device id 17cb:1101）。
- 判据：设置里 WiFi 开关能开、列出附近网络（scan）、点选连接（join）、连接成功拿到 IP（DHCP）——apollo README 已证 scan/join 可用（可能需要 `wifi_station=1` + `/fw/network` 自动连）。
- 风险：QCA6390 固件版本（我们的是 amss20.bin，WLAN.HST.1.0.1.r1-01134 与 apollo 相同？检查 apollo 的 amss sha 3c4c0c04… 与我们 46c760fb… 不同，但版本可能同为 HST 1.0.1 r1-01134；board-2 用 linux-firmware 通用；bd_j3s.elf 是 OPPO 板文件（同硬件配置）应可被 ath11k 接受；不行可试 linux-firmware 的 board-2 内 board data / 调 wifi_bdf_phone）。

## 4. 物料/缺口清单

| 项 | 状态 |
|---|---|
| amss20.bin→amss.bin | ✅ research/fw-pdrm00/wifi（4,372,624 B，ColorOS 13 版 sha 6397b0d0…；旧版在 old-superseded/） |
| m3.bin | ✅（266,684 B sha ffde7562…） |
| board-2.bin | ✅ 已下载 231,980 B sha 4aa9f0fe… |
| 板文件 / regdb.bin | ✅ `wifi/bdwlan.elf`+`bdwlan.e01..e1a`/`e25`（modem）与 `wifi/odm/{regdb.bin,bdwlan.elf,bdwlanu.elf}`（odm）；**无 bd_j3s.elf 命名** |
| /fw 注入 | ⬜ 待做（root26 阶段先确认现有 /fw） |
| network（可选） | ⬜ 需用户 Android 侧 dumpsys wifi 或用户给 SSID/密码（不入库） |
| bt 固件、aw8697_haptic.bin | ✅ 已从 ColorOS 13 包解出：`research/fw-pdrm00/bt/`、`research/fw-pdrm00/haptic/` |
| 内核树新增文件 | ⬜ 按 W2/W3 |
| CI/产物 | ⬜ 离线编 ath11k-sweet.o 后入库方案待定 |

## 5. 工作量粗估与顺序

- W0 0.5 d、W1 1–3 d、W2 2–4 d、W3 1–2 d（+离线构建 0.5–1 d）、W4 1–3 d、W5 1–2 d；合计约 1–2 周（单线程）。
- 建议先做 **W1 的最小探针**：在 sweet 里先只实现 PCIe 上电+链路训练并把 device id 打印出来（不需要 LinuxKPI/ath11k），拿到 17cb:1101 就证明电源/时钟/PHY/PERST 都对；然后再做 W3（84% 风险在 LinuxKPI/ath11k 编译与链接）；W4 最后。
- 备选捷径：看 HakiOS-apollo 的预编译产物（有 prebuilt 目录，但无 ath11k.o；需自行编）；跨内核 ABI 不可行。
