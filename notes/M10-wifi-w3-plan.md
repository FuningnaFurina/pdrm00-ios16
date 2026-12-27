# M10 Wi-Fi W3 计划（W2c 之后：IPCR / QMI / ath11k-lx / IO80211）

状态（2026-12-28 00:22）：W1/W2a 已在真机通过（m7bx 21:11，m7bu 20:23）；W2b prep 通过（m7by 23:24）；W2b BHI first stage 通过（m7bz 23:43）。W2c（0171：MHI ready/init → M0 + BHIe 全量 AMSS）内核已编译通过（CI run 52133621587 SUCCESS，kernel artifact 17986012163 65,929,471 B），`port\pdrm00\shim\m2-m7c0.img`（94,480,832 B md5 68150EC79211F41A9223E0759402E82E）已建，`tools\round29w7.ps1` 正等用户进 TWRP 后 boot 验证。

## 0. 目标与先例
- 目标：QCA6390（PDRM00，cnss-qca6390@b0000000，PCIe0）作为 station 工作：iOS 设置能出 Wi-Fi 列表、连上 AP 拿到地址，Safari/网络可用；BT 另算（QCA6390 BT UART，后做）。
- 主要先例：HakiOS-apollo（Mi 10T，同 SM8250 kona + QCA6390；README 称 iOS 16.5 能上桌面且有 GPU/扬声器/麦克风/振动/Wi-Fi/电池）。参考已复制到 `research/ref-hakios-apollo/`：
  - `mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c`（162,392 B；W1 1–569、W2a 569–797、W2b 797–1658、**W2c 1659–2833**、**RDDM 2267+、IPCR 2835–3514**、入口 3515–3810）
  - `mi-10t/xnu/files/bsd/dev/hakios.apollo_qrtr.c`（18,886 B；把 QMI 挂到 kernel QMI transport，经 IPCR）
  - `mi-10t/xnu/files/bsd/dev/hakios.apollo_lx.c`（24,638 B；ath11k 对象的 OS glue：预留 64 MB DMA pool、`apollo_lx_prepare/start/stop/transmit`、`apollo_lx_os_*`）
  - `mi-10t/xnu/files/bsd/sys/hakios.apollo_wifi.h`（接口定义：power_up/down、dma_map、msi/intid、read32/write32、wake、ipcr_send/set_receive、qrtr_init、lx_*）
  - `wifi/lx/src/{lx_base.c,lx_80211.c,lx_wpa.c}`（HakiOS core 的共享 LinuxKPI 侧；apollo 版改 POOL_SIZE 64MB / POOL_RINGS 28MB）
  - `mi-10t/wifi/lx/{include/apollo_prefix.h, patches/qmi-align.patch, patches/qmi-ddr-range.patch, src/lx_bus_pci.c}`（本板 PCIe 总线适配，替换 HakiOS lx_bus.c；符号前缀 apollo_）
  - `mk-ath11k.sh`（7,835 B；编译 25 个 ath11k 源 + lx_base/lx_80211/lx_wpa/lx_bus_pci → `xnu-deps/build/ath11k-apollo/out/ath11k-apollo.o`，只导出 `_apollo_lx_prepare/_start/_stop/_transmit`）
  - `mi-10t/xnu/mi-10t.patch`（29,208 B；改 bsd/conf/files、bsd_init.c、MiniIOMobileFramebuffer.cpp、iokit/conf/files、loader_return.c、osfmk/conf/files.arm64）
- HakiOS core 本地副本：`/root/work/hakios/src/`（hakios.wifi.c 193,222 B、hakios.wlfw.c 23,667 B、hakios.lx.c 15,511 B、hakios.sta.c 10,335 B、hakios.apple80211.c 29,061 B、hakios.bt.c 6,333 B、hakios.platform.c、hakios.pmic.c、hakios.stubs.c、conf、README）、`/root/work/hakios/ul/`（build.sh 52 KB + src/）；旧版驱动摘录在 `research/ref-hakios/drivers_board_lx.c`（18,957 B）/`drivers_board_qmi.c`（29,455 B）/`include_board_lx.h`/`include_board_qmi.h`（更早的板端版本，核对使用）。`research/ref-hakios/tree-common.txt`（114 KB 文件清单）。
- HakiOS 完整仓库（GitHub API 拉过 tree，节点截断 1000）：有 `tools/mk-ath11k.sh`（10,376 B）、`drivers/wifi/*`、`drivers/wifi/lx/*`、`xnu/linuxkpi?` 等；**本机没有 xnu-deps / LinuxKPI / ath11k 源码 / FreeBSD sys 树**，需要联网拉取或用 HakiOS 仓库里的 `tools/mk-ath11k.sh` 生成（它下载 ath11k 源码 + FreeBSD LinuxKPI + gen 头，并准备 xnu-deps 的 clang/ld64 工具链）。

## 1. W3 要补的内核功能（按 apollo_pcie.c 未搬区段）
- **W2c 收尾（0172 起）**：
  * `w2c_msi_setup()`（apollo 2069–2266 中有 MSI/门铃代码；W2c 头注释说 "W2c: AMSS, MHI M0, MSI on"；0171 暂时省了 MSI，只轮询。W3 的 IPCR 事件靠 MHI 通道 + MSI 或轮询；Linux mhi 用 MSI 通知事件环，先恢复 MSI：GIC INTID 800、3 vectors、doorbell 物理地址 0x17a10000、PCIe MSI 0x40/…）；恢复后可把 `w2c_wait` 的轮询换成等待事件（或继续轮询，先可用优先）。
  * `w2c_rddm_prepare()`/RDDM 收集（2267–2834，可选，调试用）。
  * **IPCR 通道**（2835–3514）：MHI 通道 20（上行 host→chip）和 21（下行 chip→host）、doorbell/唤醒门铃、`apollo_ipcr_send()`、`apollo_ipcr_set_receive()`（在 kernel thread 上逐个交付包）；同时导出 `apollo_wifi_dma_map/msi/intid/read32/write32/wake`（apollo_wifi.h 列表）。apollo 的 `apollo_wifi_power_up()` = W1..W2c + IPCR channels reset/start + threads。
- **QMI over QRTR**：`apollo_qrtr.c`（18,886 B）调用共享的 `hakios_qmi_set_transport()`（HakiOS core `bsd/sys/hakios.qmi.h`）；需要 HakiOS core 的 QMI 栈（bsd/dev/hakios.qmi.c 或等价物；`/root/work/hakios/src` 里没有 qmi.c，但 `research/ref-hakios/drivers_board_qmi.c` 有旧板版本；HakiOS 仓库 tree 中应存在 drivers/... qmi 文件——发布前确认）。
- **ath11k OS glue**：`hakios.apollo_lx.c` → 我们的 `sweet_lx.c`（或保留前缀）：`*_lx_reserve(64<<20)` 在启动时预留 DMA pool（apollo pcie 在 W1 前调用）、`*_lx_net_early`、`*_lx_prepare/start/stop/transmit`；提供 `*_os_*` 内核 API 给 lx 对象（`*_lx_os_*` 名字由 `apollo_prefix.h` 决定，我们可改 prefix 成 `sweet_` 以避免依赖 apollo 名）。
- **IO80211 / Apple80211 兼容层**：HakiOS core 的 `hakios.wifi.c`（193 KB，IOKit nub + IO80211 兼容）、`hakios.wlfw.c`（23.6 KB，固件加载）、`hakios.lx.c`（15.5 KB，lx 控制通道）、`hakios.sta.c`（10.3 KB，station）、`hakios.apple80211.c`（29 KB，Apple80211 ioctl/AirPort 用户客户端）、`hakios.bt.c`（后续 BT）。需要把这 4–5 个文件引入 xnu 树并适配 PDRM00（QMI transport = 我们的 IPCR/QRTR；固件来源/名字；BDF 选择；boot-arg wifi= 等；ADT 属性？）。
- **固件**：QCA6390 需 amss（已内嵌 0171 首段 + 全量）、m3.bin、bdwlan（BDF：ODM `etc/wifi/bdwlan.elf` 57,908 B sha b712051e… 是本机 PDRM00 的 BDF；apollo 用的是 Mi 10T 专用 bd_j3s.elf，不能照抄；lx_bus_pci.c 的 `wifi_bdf_phone` / `wifi_bdf` 机制要看能不能选 `bdwlan.elf`）、board-2.bin（linux-firmware）、regdb.bin（ODM）。apollo 固件放在 `/dev/md%d` 小镜像 fw/ 下用 `hakios_image_file("fw","amss.bin")` 读；我们的 0171 是内嵌 amss，W3 需让 lx/固件加载读 rootfs 或同样内嵌/小镜像；文件已在 `research/fw-pdrm00/wifi/`、`SOURCE-cos13.md`。

## 2. 构建/CI 缺口（最大工程）
- 我们 `.github/workflows/xnu.yml` 目前只在 macOS runner 上把 `xnu/patches/*.patch` 应用到我们的 xnu 树并编译 kernel；ath11k 对象不能树内自然编译：它需要 **Linux ath11k 源码 + FreeBSD 15 LinuxKPI 源码/头（compat/linuxkpi）+ xnu-deps（clang/ld64 工具链、gen 头）+ wifi/lx 源码 + 本板 lx_bus_pci.c/prefix/qmi 补丁**。HakiOS 的 mk-ath11k.sh 用 `clang -target arm64-apple-ios16.5 -mkernel ...` 逐文件编译、`ld64 -r` 合成，并由 HakiOS 的 xnu-build.sh "当 out/ath11k-apollo.o 存在时链接"。
- 可行路径（二选一，待评估）：
  (A) 在 CI 加步骤：获取 HakiOS 的 `xnu-deps`（或首次从 HakiOS `tools/mk-ath11k.sh` 产物打 tar 上传到 repo artifact / 自建缓存）→ 按 apollo mk-ath11k 脚本编译 → 把对象让 kernel 链接。需先看我们 xnu.yml 的编译入口能否接收额外 object（大概率要改 kernel link 步骤或把对象编成 static lib/object 放进 EXTRA_OBJS/KERNEL_EXTRA 之类）。
  (B) 本地（WSL）或 CI 生成 `ath11k-sweet.o`，把它（或压缩后的 base64 分片）提交到仓库 `xnu/prebuilt/`（先量体积；HakiOS 的 ath11k-apollo.o 未拿到，估计 10–30 MB），xnu.yml 在编译前放好并链入。缺点是仓库体积增大 + 与源码不同步；但能让 CI 保持简单，先做 (B) 可以快速在真机迭代；确定可行后再补 CI 可复现构建。
- 工具链准备：需联网 clone HakiOS（github.com 用 --resolve 20.205.243.166），跑它的 `tools/mk-ath11k.sh` 以生成 `xnu-deps/build/ath11k/{src,freebsd,gen}` 和 `xnu-deps/host/bin/{clang,ld64,...}`（若 host 工具需 Linux/FreeBSD 二进制，WSL 下用 linux 版本；生成产物与 HakiOS 的 xnu 头一一对应，需确认 LinuxKPI/freebsd 源版本）。
- 预计 25 个源文件 + 3 个 lx + 1 个 bus，单次 CI 编译十几分钟以上；先期用 WSL 手工编译（不占 CI）→ 真机验证 → 再工程化。

## 3. 建议步骤（每步都 append-only 补丁 + 真机）
0) **现在**：等用户进 TWRP → `tools\round29w7.ps1` → 看 `SWEET WIFI: W2c DONE`（或 `W2c failed` 及 `sweet wifi: W2c:` 行）。若 W2c 失败按串口修（0172+）。
1) 0172 补 `w2c_msi_setup()`（apollo 2069–2266 段；GIC/PCIe MSI + MHI 向量；先只做 MSI 开启并打印），真机 `sweet_wifi=5` 再次验证 M0 不变、MSI 计数有值。
2) 0173 IPCR（MHI 20/21 通道、doorbell、`sweet_ipcr_send/set_receive`、`sweet_wifi_wake`、`sweet_wifi_read32/write32/dma_map` 导出为 sweet_wifi.h）→ 用 QRTR hello 探针（发一次 QRTR 包并打印收到）验证。
3) 0174 移植 `apollo_qrtr.c` → `sweet_qrtr.c` + HakiOS core `hakios.qmi.*`（改名前缀避免与他人冲突；或照搬 HakiOS 命名 hakios_qmi_*，只要我们树里没有同名）→ QMI 服务注册日志。
4) 构建并引入 `ath11k-sweet.o` + `sweet_lx` glue（`hakios.apollo_lx.c` 对等）→ `sweet_wifi=6` 启动 W3：lx prepare/start → ath11k probe → 日志出现 ath11k/core/htc/wmi 初始化、固件下载 m3/amss、QMI 请求。
5) 引入 HakiOS IO80211 兼容层（wifi/wlfw/lx/sta/apple80211）→ iOS 设置出 Wi-Fi 列表 → 连接 AP → DHCP/网络；期间需要用户态部分（HakiOS ul/、apollo mi-10t/userland）与 rootfs 内文件（固件放 /usr/lib/firmware? 或 /dev/md fw 镜像；BDF）。
6) 回归：确认 W1–W3 不影响开机时间/显示/触控/音频/电池；最终包文档补 WiFi 步骤。
7) 之后：BT（QCA6390 UART QUPv3 SE6 + htbtfw20.tlv/htnv20.bin，apollo `libsweet-bt`/HakiOS hakios.bt.c）、相机/GPU/传感器/振动（另见 M7-gpu-plan、M9-precedents）。

## 4. 风险/未知
- W2c：SBL→AMSS 可能需要 MSI 或正确 event 时序；BHIe 4.3 MB 传输时间、SMMU 映射（ctrl/image）与 FSR；`amss20.bin` 是否与 `bdwlan.elf`（ODM）配套（PDRM00 ColorOS 13 modem/odm 同版本，应配套）；若 W2c 失败先看 `sweet wifi: W2c:` 日志和 SMEM/BHI 错误码。
- LinuxKPI 版本与 HakiOS core 驱动（hakios.wifi.c 等）依赖的符号很多（QMI、lx、wlan.cpp、IO80211 类）；把 HakiOS 的整套 wifi 栈搬来可能牵连其它 HakiOS core 组件（callout、ifnet、kpi）。先以 apollo（同平台）为蓝本核对 HakiOS core 与 apollo 的差异（apollo 的 `mi-10t.patch`、`xnu-files/` 只列 board 文件，说明核心文件直接来自 HakiOS core）。
- 我们的 xnu 基于较新版本（x158），HakiOS/apollo 的驱动 API（IO80211 私有头、ifnet、os_refcount 等）未必直接编译，需逐文件适配（append-only patch）。
- CI 时长/artifact 体积：ath11k 对象可能 >10 MB，xnu-kernel artifact 上传下载都变大；GitHub Actions 运行时间够不够（macos-15 runner 排队饥饿已见）；必要时只对 xnu 内核走 CI，ath11k 对象本地生成提交（路径 B），并在 docs 记录可复现方法。

## 5. 相关固件/文件
- `research/fw-pdrm00/wifi/`：amss20.bin（4,372,624 B sha256 6397b0d0…）、m3.bin（266,684 B sha256 ffde7562…）、bdwlan.elf（57,908 B sha256 b712051e…，来自 ODM etc/wifi）、bdwlanu.elf（57,908 B sha256 7b4605f6…）、bdwlan.e01..e1a/e25（each 57,932 B）、Data.msc（650,488 B）、regdb.bin（19,348 B sha256 f9bc516a…，在 ODM）、board-2.bin（4aa9f0fe…，linux-firmware），以及 local-research 旧 amss/m3（不要用）。
- 来源与哈希见 `notes/M10-firmware-source.md` / `research/fw-pdrm00/SOURCE-cos13.md`。
- BT 固件：`research/fw-pdrm00/bt/{htbtfw10.tlv,htbtfw20.tlv,htbtfw20.ver,htnv10.bin,htnv20.bin}`。
