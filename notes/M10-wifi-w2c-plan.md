# M10 WiFi 计划（W2c）：从 PBL 经 SBL 到 AMSS mission mode（MHI + BHIe）

来源：`research/ref-hakios-apollo/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c` 第 1659–2266 行（W2c 段），
以及 `hakios.apollo_pcie.c` 的 1894–2266 行函数（wsmmu_map_as_locked / wsmmu_map_as / wsmmu_map / 后续 MHI 初始化、BHIe 下载等）。
HakiOS-apollo 文档：W2c 完成后可继续 W3（IPCR 通道 20/21、ath11k-lx、firmware 下载）。

## 现状
- W1（PCIe link + 17cb:1101）已在 m7bq/m7bv/m7by（k54, 0168）通过。
- W2a（BAR0 映射 + MHI/BHI 寄存器读）已在 root29w2 通过（MHI version 0xdeadbeef、EE=0 PBL、BHI+0x100）。
- W2b prep（chip_prepare，0168）与 W2b BHI first stage（0170，m7bz）待实测。
- W2b prep 后芯片回到 PBL；0170 的 BHI first stage 把 amss20.bin 前 0x80000 字节经 BHI 交给芯片（门铃 0x0）。

## W2c 目标（apollo 头注释 1659–1730）
按 Linux MHI host（drivers/bus/mhi/host/{pm,boot,init,main}.c + ath11k mhi.c QCA6390 配置）轮询（无中断）：
1. `mhi_ready_state_transition()`：清 MHICTRL.RESET、等 MHISTATUS.READY；`mhi_init_mmio()` 布置通道/事件上下文数组 + 环、事件环写指针与门铃；MHI state M0。芯片从 PBL→SBL。
2. `mhi_download_amss_image()`（mhi_fw_load_bhie）：把全部 amss 以 512 KB 分段 + 分段向量表 `{address, size}` 经 BHIe（TX vec addr low/high/size/db/status）交给芯片。
3. SBL→AMSS：等 EE=2（MHI_EE_AMSS）→ mission mode；随后 W3（IPCR 通道 20/21、ath11k-lx、firmware 下载）。
- 所有芯片读写穿过 Wi-Fi SMMU context（从 W2b 的映射续起；pte 属性 `PTE_DEVICE = 2<<2`，SMMU_MAIR0 0x04）。
- MSI：DTS msi-parent → `/soc/qcom,pcie0_msi@17a10040`（GICD_SETSPI_NSR，GIC_SPI 0x300 起）；向量 0 地址 0x17a10000+0x40，data INTID 800（32+0x300，32 对齐），共 3 个向量（state/BHI、event ring0、event ring1）。

## 关键常量（1659–1730）
- MHI 寄存器（BAR 起）：CHDBOFF 0x18 / ERDBOFF 0x20 / CCABAP 0x58 / ECABAP 0x60 / CRCBAP 0x68 / MHICTRLBASE 0x80 / MHICTRLLIMIT 0x88 / MHIDATABASE 0x98 / MHIDATALIMIT 0xa0；MHICTRL.RESET(1<<1)；MHICTRL.STATE 8..15；MHISTATUS.STATE 8..15；SYSERR 1<<2；READY 1<<0；MHI 状态 READY 1 / M0 2 / M1 3 / M2 4 / SYS_ERR 0xff；EE SBL 1 / AMSS 2 / RDDM 3；CRDB 0x70；DEV_WAKE_DB 127。
- BHIe：TX_VEC_ADDR_LOW 0x2c / HIGH 0x30 / SIZE 0x34 / DB 0x3c / STATUS 0x44；SEQ_MASK 0x3ffffff；XFER_COMPL 2；ERROR 3。
- 配置：segment 0x80000；通道 128；事件环 2（ER0 32 元素、ER1 256 元素，1ms moderation）；CMD 环 128；元素 16B；ER_TYPE_VALID 1；BRST_DISABLE 2；OUTBOUND(to device) 1；INBOUND(from device) 2；wait 20s。
- 事件包类型：CMD_COMPLETION 0x21、STATE_CHANGE 0x20、EE 0x40、TX_EVENT 0x22；CC：SUCCESS 1、EOT 2、OVERFLOW 3、EOB 4；CMD：RESET_CHAN 16、STOP_CHAN 17、START_CHAN 18；TRE_TYPE_TRANSFER 2。

## 实施计划（待 0170 实测后再动）
1. 在 sweet_wifi.c 追加 W2c 阶段（新补丁 0171+，append-only，不改 0170 上下文）：先做 `mhi_ready_state_transition` + `mhi_init_mmio`（环/上下文分配用 kern_alloc_contig 或 kmem_alloc + kvtophys，经 wsmmu_map 映射 IOVA），打印每个状态。
2. 再做 BHIe 下载 AMSS（全量 amss20.bin 4.37 MB，分 512KB 段，向量表指向各段物理映射 IOVA）。
3. 每步加 boot-args（如 `sweet_wifi=5` = W2c ready/init，`=6` = 下载 AMSS+等 AMSS），失败打印 MHISTATUS/MHICTRL/BHIe 状态 + 寄存器，便于串口诊断。
4. 编译风险高（无本地 SDK）→ CI 报错按 append-only 补丁修；预计 3–6 轮 CI。
5. 参考：apollo_pcie.c 1812 cache_flush、ctrl_alloc、wsmmu_map_as_locked（1833–1893），W2c 主流程在 ~1906–2266（mhi_init/ready/BHIe）；先读这段再写。

## 备注
- 0170 的 `sweet_wifi_first_stage()` 已构造 wsmmu 表 + BHI 载入 first stage；W2c 复用同一 wsmmu.map_all 逻辑（看当前代码是否有可复用函数）。
- HakiOS-apollo 在 root/work/hakios-apollo（xnu-files 等），我们的参考在 research/ref-hakios-apollo/mi-10t/xnu/files/bsd/dev/。
- 串口抓取：`fastboot boot port\pdrm00\shim\m2-m7bX.img` + `tools\capture-when-present.ps1 -Name root29wN`；日志里 grep `sweet wifi:` / `SWEET WIFI:`。
