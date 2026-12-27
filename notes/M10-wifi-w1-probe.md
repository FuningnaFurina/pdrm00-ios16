# M10 WiFi W1 探针计划（QCA6390 on PCIe0，PDRM00 kona）

2026-12-27 18:45 起草。目标：最小代价验证 PDRM00 的 PCIe0 能上电、开时钟、放 PERST、训练链路，并经 iATU 读到 QCA6390 的 vendor:device = 17cb:1101。W2a/W2b/W2c（MHI/BHI 固件加载）、ath11k-lx、wlfw、networking 都不在本步。

> **状态（18:55 已实现，见 next-session.md 顶部）**：`xnu/patches/0164-sweet-wifi-w1-probe.patch`（新文件 bsd/dev/sweet_wifi.c 780 行 + bsd/conf/files + sweet_ufs.c；apollo 107–708 直接搬，W1 实际只需到 link_on 结束即 708 行，不用 1811）。boot-arg `sweet_wifi=1`（无参数零行为变化）；日志前缀 `SWEET WIFI:`/`sweet wifi:`；成功 `SWEET WIFI: link up 17cb:1101`。待提交 → CI → kernel artifact → m7bu（cmdline 追加 sweet_wifi=1）→ 用户进 TWRP 后 fastboot boot 验证。

## 0. 结论 / 要不要从零写
- **有完整先例**：`research/ref-hakios-apollo/mi-10t/xnu/files/bsd/dev/hakios.apollo_pcie.c`（3810 行）。Mi 10T（apollo）同为 SM8250 kona。W1 = 该文件 1–1811 行 + 3515–3810 行入口结构；W2/W3 的行段不要引。
- 相同项（可由 apollo 直接照搬）：TLMM/引脚编号（WLAN_EN=20 页 0x0f900000 + 页内偏移；PERST=79、CLKREQ=80、WAKE=81 是 TLMM north 后面的连续三页）、RPMh RSC 0x18220000 / TCS base 0xd00 / stride 672 / cmddb pa 0x80860000（我们 `SWEET RPMH: cmd-db locator=0xc3f000c pa=0x80860000 size=0x10c0` 已证实）、GCC kona 的 pcie_0 寄存器（GDSCR 0x16b004、branches 0x52008 等）、PHY 寄存器基 0x1c06000、controller PARF 0x1c00000、ATU/ELBI/DM_CORE 地址、与板子无关的 cnss rails（smpa6 950mV/smpa4 1800/smpa5 1900/smpc8 1350、ldoa5 880 HPM、ldoa9 1200 HPM、cx.lvl 0x100）。
- 必须替换的项：**PHY 序列用 PDRM00 自己的**（fdt.dts:10557 `qcom,phy-sequence`，约 120 组 `addr val delay` 三元组，从 `0x840 0x03 0x00 0x94 0x08 0x00 …` 到 `0x844 0x03 0x00`）；寄存器/引脚/电压其余见 §2。expected device id 17cb:1101（cnss qca6390）。
- boot-arg：`sweet_wifi=N`（N≥1 才跑 W1；不带参数零行为）。日志前缀统一 `SWEET WIFI: `。

## 1. 要做的四件事
1. **新文件 `xnu/bsd/dev/sweet_wifi.c`**（从 apollo_pcie.c 裁剪，改名 sweet_*；不改旧文件）：
   - 照搬段：1–106（say/rd/wr/sleep/now_us 等工具，say→printf("SWEET WIFI: …")）、107–140（pins+pin_setup/pin_set，需把 apollo 中 pin_wlan_en/pins_pcie 的 ml_io_map 初始化也搬过来，搜 apollo 里对 pin_wlan_en/pins_pcie 的赋值）、142–427（cmd_db_find/cmd_db_list/tcs_send/tcs_send_each/rails[]/power_on/power_off；`apollo_rpmh_tcs1_lock` 自建为 `static LCK_MTX_DECLARE(sweet_wifi_tcs_lock, …)`，WIFI_TCS 用 2 或沿用 1——查 sweet_rpmh 的 rh_free 在并发时是否可能占同一 TCS；最稳用 2，TCS=8 已证实）、428–523（clocks：GDSC/GCC branches/aux/refgen 票；注意含 pcie_0 gdsc 上电步骤，全照抄）、524–569（PHY reset+序列表，换成 PDRM00 表）、570–708（controller_setup/PARF/link_up/link_on/LTSSM/ATU 读配置字）、1059–1513 中 `first_stage()` 只取 W1 相关（W1 段落；W2 段落删除或截断在 W1 成功后）、1514–1811（first_stage / up/down 流程）、3515–3810 只参考：`wifi_bring_up(stage)` 的 stage 1..4 调用顺序（1=pins，2=RPMh+WLAN_EN，3=clocks+PHY，4=controller+link/device read；具体以 apollo 代码为准），自写 `sweet_wifi_probe()` 与 `sweet_wifi_init()`。**不要搬** apollo_wifi_intid/msi/gic、MHI/BHI/RDDM/IPCR/wsmmu/lx/sta/qrtr/wifi_thread 等。
   - 引用到的内核符号已存在：ml_io_map、ml_io_map_unmappable、delay_for_interval、PE_parse_boot_argn、printf、lck_mtx_*（照 sweet_touch.c 写法）。
   - `kvtophys` 只有 W2 才需要，W1 如果 apollo first_stage 没用到就不声。
2. **编译与挂接**：`xnu/bsd/conf/files` 在 sweet_rpmh.c 行后加 `bsd/dev/sweet_wifi.c standard`（需要时同步 bsd/conf/files.arm64）；`xnu/bsd/dev/sweet_ufs.c` 在 `sweet_adsp_init();`（行 665 附近）后加 `extern void sweet_wifi_init(void);`（放文件上方 extern 区，行 53–56 附近）并 `sweet_wifi_init();`——由它自己解析 boot-arg，没参数直接返回。
3. **补丁 0164**：`xnu/patches/0164-sweet-wifi-w1-probe.patch`（unified diff，路径 `a/bsd/dev/sweet_wifi.c`、`b/bsd/conf/files`、`b/bsd/dev/sweet_ufs.c`；用 git diff 生成后核对 `git apply --check` 于 x158 树）。提交 push 触发 xnu.yml → 取 kernel artifact → `tools/wsl/mk-touch3.sh m7bu "sweet_wifi=1"` 生成 payload（cmdline 追加 sweet_wifi=1）→ `tools/make-r3-image.py` 生成 `port\pdrm00\shim\m2-m7bu.img`。
4. **上机（不用刷 rootfs）**：当前 root29 正在跑（粤户未回来）。在 TWRP 下 `adb reboot bootloader`，然后 `fastboot boot port\pdrm00\shim\m2-m7bu.img`，capture（`tools/capture-when-present.ps1 -Name root29w1 -MaxSecs 900` 或类似）→ grep `SWEET WIFI:`。成功判据：`link up 17cb:1101`（vendor/device 从 controller iATU 读回）。失败按阶段日志定位（RPMh TCS 每条状态、GDSCR、PHY 0x814 bit6、PARF/LTSSM）。失败无副作用（boot-arg 默认不跑；quiesce 拉低 PERST/WLAN_EN）。验证完后 root29 仍是磁盘上的 clean 镜像，重 `fastboot boot m2-m7bt.img` 即回原状。

## 2. PDRM00 关键值（device-report/fdt.dts）
- `fdt.dts:10502` `qcom,pcie@1c00000`：reg = 0x1c00000+0x3000 (parf) / 0x1c06000+0x1000 (phy) / 0x60000000+0xf1d (dm_core) / 0x60000f20+0xa8 (elbi) / 0x60001000+0x1000 (iatu) / 0x60100000+0x100000 (conf)；ranges mem 0x60200000+0x100000、0x60300000+0x3d00000；interrupts 0–4；msi-parent 0x152 (qcom,pcie0_msi@17a10040，GIC SPI 768–799，仅 W2 用)；perst-gpio=<0x51 0x4f 0>=GPIO79；wake-gpio=<0x51 0x51 0>=GPIO81；vreg-1p8=0x124f80（1.2V）、vreg-0p9=0xd6d80（0.88V）、vreg-cx level=0x100；clocks：pcie_0_pipe_clk(0x16 0x36)、ref_clk_src(0x15 0x00)、aux(0x16 0x32)、cfg_ahb(0x16 0x34)、mstr_axi(0x16 0x35)、slv_axi(0x16 0x37)、ldo(0x16 0x4a)、slv_q2a_axi(0x16 0x38)、pcie_tbu_clk(0x16 0x03)、pcie_phy_refgen_clk(0x16 0x2f)、pcie_ddrss_sf_tbu_clk(0x16 0x17)；resets <0x16 0x04> core、<0x16 0x07> phy；smmu-sid-base 0x1c00；phy-status-offset 0x814 bit6；phy-power-down-offset 0x840；phy-sequence 表在 fdt.dts:10557 一行（120 组 × 3，末尾 0x844 0x03 0x00，delay 全 0）。
- `fdt.dts:7850` `qcom,cnss-qca6390@b0000000`：reg 0xb0000000+0x10000 (smmu_iova_ipa)、0xb2e5510+0x5c0 (tcs_cmd)、0xb0000000 内 tcs_cmd 留给 cnss 固件用；wlan-en-gpio=<0x51 0x14 0>=GPIO20；wlan-rc-num 0；wlan-ramdump-dynamic 0x400000；smmu-s1-enable；supply aon=0xe7ef0(0.95V)、io=0x1b7740(1.8V)、rfa1=0x1cfde0(1.9V)、rfa2=0x149970(1.35V)；mhi max-channels 0x1e timeout 0x2710 buffer-len 0x8000（W2 用）。
- `fdt.dts:12667` cnss_pins：wlan_en_active = gpio20 function gpio、drive-strength 16、output-high、bias-pull-up；sleep = output-low、drive 2、pull-down。
- apollo pcie 中的其他硬编码值（Clk/PARF/ATU 寄存器偏移）已按 kona 适配，直接用于 PDRM00；若某处 apollo 注释里提到 Mi 10T 专有值（如 phy sequence、gear/width 选项），核对 DTS（`link_gen`/`qcom,no-l0s-supported`、l1ss 参数等）是否相同，不同就改。

## 3. 参考行号（apollo_pcie.c）
- 1–106 头/工具；107–140 pins；142–427 RPMh；428–523 GCC 时钟；524–569 PHY；570–708 controller/PARF/link；709–796 W2a（MHI BAR）；797–1058 W2b（BHI）；1059–1513 chip_prepare/diag（看 first_stage 引用）；1514–1811 first_stage；2835–3514 IPCR（W3，不引）；3515–3810 入口/上下电/线程（结构参考）。
- 本机模板：sweet_rpmh.c（rpmh）、sweet_touch.c（引脚+锁+日志惯例）、sweet_ufs.c:53/662/665（extern/init 调用）、bsd/conf/files:112（编译清单）。

## 4. 验收 / 风险
- 验收：带 sweet_wifi=1 时日志出现 W1 各阶段成功 + `SWEET WIFI: link up 17cb:1101`；无 boot-arg 时日志/行为零变化；启动时间不回归。
- 风险：① 未开时钟就摸寄存器会挂总线——严格照 apollo 顺序（rails→100ms→WLAN_EN high→60ms→clocks→PHY reset+seq→controller reset→PARF→PERST high→100ms→LTSSM 轮询）；② GDSC 上电不能漏；③ PHY sequence 必须是 PDRM00 的；④ RPMh TCS 冲突（用 TCS2 并加锁）；⑤ 若不成功停在某步，先查日志的 TCS 返回、GDSCR、PHY 0x814、LTSSM，再对比 apollo 对应函数。
- 时间/成本：一个 0164 补丁 + 一次 CI（~20–30 min）+ 一次 fastboot boot 验证（无需用户刷机，只要用户进一次 TWRP）。W1 通＝WiFi 移植的地基；W2a–W2c（MHI/BHI 固件加载到 17cb:1101→MHI→BHI→AMSS）是下一步，需把 daemon/ath11k-lx 一起做，不在本轮。

## 5. 当前状态（18:48）
- root29 正在手机运行（clean：无 rectest job/二进制；m7bt，display on L2683 ~90–100 s）；capture job `pwsh-257cc7a7de0d45a9` 到 ~18:58；用户还没回来测 VoiceMemos 连续录音。
- 本计划待办：开始写 sweet_wifi.c → 补丁 0164 → CI → m7bu → 等用户进 TWRP 时 fastboot boot 验证。
