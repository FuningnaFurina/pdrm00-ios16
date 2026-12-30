# M13 · 相机：PDRM00（SM8250 / kona）前瞻研究与分步计划

- 日期：2026-12-30
- 性质：**只读桌面研究**（`device-report/fdt.dts`、ColorOS13 ODM 实物文件、公开仓库/资料）。未碰手机/串口，未改内核，未 commit，未构建。
- 结论里的“实测过”只属于先例项目；本机相关描述全部是**待验证推断**。涉及未定项已标 ⚠️。
- 相关笔记：`notes/M9-precedents.md`（相机最后）、`notes/next-session.md`、`notes/M7-gpu-plan.md`、`notes/M14-sensors-haptic-plan.md`。

---

## 0. 结论（短版）

1. **可做，但不是从零做**：最接近、可复用的先例是 **HakiOS 的 OnePlus 8 移植**（`Evsio0n/instantnoodle-xnu`，SM8250，iOS 16.5，D22 rootfs）。它已经把这条路走通过：内核 `instantnoodle_camera.c` + `hk_camera.c`（CCI、sensor、CSIPHY、CSID-lite、IFE-lite、SMMU）+ 用户态 `camera_device.c`/`camera_isp.c`/`camera_gpu.c` + `inject_media.c`，在 **Camera.app 里出过保真预览/HEIC 照片**。PDRM00 应移植它，**不应**从零写完整相机驱动，也**不应**走 AppleH16CamIn 路线。
2. **PDRM00 的真机相机栈不是 AppleH16CamIn**：D22 = iPhone X（iPhone10,3），iOS 16.7.16 上按公开资料走 `AppleH10CamIn` / `AppleH10CameraInterface.kext` + `H10ISP.mediacapture`；`AppleH16CamIn` 是 iOS 27 / V57AP 的 FuxiCamera 路线。HakiOS/instantnoodle 的已通路线**根本不仿真 Apple 的 camera kext**：它在 `mediaserverd` 里替换 `BWFigCaptureDeviceVendor` 的设备创建函数，注入自己的 `FigCaptureDevice`/`FigCaptureStream`，数据从 `/dev/hk-camera` 来。
3. **五个槽位、七份模组，实际装的是二选一**：
   - 主摄：**IMX766 或 IMX686**（同 CCI 地址 0x20/7-bit 0x10，同一位置，ODM 两个模组、两个 tuned 都有；`camera_engmode.xml` 两者都列 available）⚠️
   - 前摄：**IMX615 或 IMX616**（同 0x20/7-bit 0x10；tuned 只有 imx616、没有 imx615；engmode 里 imx616 标 `isAvailable=false`）⚠️
   - 超广：IMX481 16MP（确定）；长焦：S5K3M5 13MP（确定）；微距：OV02B10 2MP（确定）。
   - 必须用 C1 的 `cam=2` 读 ID 定案；本机无法从 DTS/ODM 唯一确定。
4. **最容易先出帧的是前摄 sensor2**：CSIPHY4、4-lane D-PHY，正好复用 instantnoodle 已证的“非 0 号 PHY + 4-lane D-PHY”代码形状，只需补 CSIPHY4 的基址/时钟。**主摄反而更难**：PDRM00 主摄是 **3-lane D-PHY**（CSIPHY2，laneAssign 0x210，分辨率元素 q13=3），instantnoodle 现有 lane 代码只支持“非 0 PHY 必须 4-lane D-PHY、PHY0 必须 3-trio C-PHY”；3-lane D-PHY 是新的。后续还有：长焦 S5K3M5 是 4-trio C-PHY、微距 OV02B10 是 1-lane D-PHY。**lane 配置泛化是 PDRM00 内核侧第一项真正的新工作**。
5. **电源是新工作但不是黑盒**：PDRM00 的传感器供电依赖 **PM8008（I2C SE2，GPIO115/116；enable GPIO112；中断 GPIO63）**，而 instantnoodle 相机不用 PM8008（OnePlus 8 用 PM8150/PM8150A/PM8009）；但 HakiOS 的 `hk_camera.c`（redwood）里有现成 **PM8008i bit-bang 驱动**可抄，只需换总线/引脚/使能并核对寄存器。其余 LDO 在 PM8150/PM8150L/PM8150A 上，走 RPMh。
6. **工时（一个熟悉内核的开发者、有效工作日；不含等 CI/TWRP 的日历时间）**：
   - C0 静态（本文件大半已完成）：1–2 天。
   - C1 上电+读全 5 个 ID：2–4 天（PM8008 不顺则 1 周）。
   - C2 前摄 4-lane 出 RAW 帧：3–6 天；C3 主摄 3-lane 出帧：3–7 天。
   - **到内核 RAW 帧（前摄/主摄）累计约 9–19 天（乐观 2–4 周，现实 3–6 周）**。
   - C4 Camera.app 实时预览：+5–10 天 → **累计乐观 3–6 周、现实 5–10 周**。
   - C5 静态拍照/基本画质：+5–10 天，风险高（HakiOS 的 MTK 16.5 路线在 BWGNR/VideoToolbox 卡住过；instantnoodle 16.5 则 HEIC 能拍）。**不要承诺“预览通了就能拍照”**。
   - C6 其余三摄+变焦：+5–12 天；C7 硬件 ISP/OIS/视频：月级，不在本期承诺。
7. **优先级：相机排在 WiFi / BT / GPU 之后**（详见 §5）。BT 有同 SoC 最接近先例且范围小；GPU 是全局收益、引用 M7 的 6–12 周估时、且 `camera_gpu.c` 的流畅预览要靠它；相机是剩余外设里集成风险最高、且与 iOS 16.5 私有 CMCapture 深度纠缠的一项。**C0 已基本完成；C1 是便宜的 go/no-go 探针；C2 以后不要提前开工**，除非给相机一个专职 owner 并接受 2–4 周以上连续投入。

---

## 1. 硬件与设备树（PDRM00）

证据：`hackios-pdrm00/device-report/fdt.dts`（vivo/OPPO dump，31,400+ 行）；`/root/work/fw-cos13/odmnt`（ColorOS13 ODM 解包，WSL EROFS loop 挂载，WSL 重启后会掉，需要重挂）。

### 1.1 角色与逻辑相机

`/odm/etc/camera/CameraHWConfiguration.config`：`ProjectID=20135`、`SensorNum=5`，8 个逻辑相机：

| logical id | 名称/用途 | 绑定物理 sensor 槽位 |
|---|---|---|
| 0 | 主摄 Wide / primary | sensor0 |
| 1 | 前摄 Front | sensor2 |
| 2 | 超广 UltraWide | sensor1 |
| 3 | 长焦 Tele | sensor3 |
| 4 | 单色/微距 Mono（Macro） | sensor4 |
| 5 | RTBUW（超广相关） | — |
| 6 | RTBT（长焦相关） | — |
| 7 | SAT（超广+主摄+长焦组合） | sensor1 / sensor0 / sensor3 |

`camera_engmode.xml`（ODM）列了 5 个 CameraId 配置：CameraId0 有 `imx686` 与 `imx766` 两份（都 available）、CameraId1 `imx481`、CameraId2 `imx616`（`isAvailable=false`）、CameraId3 `s5k3m5`。没有 ov02b / imx615 的条目。→ **engmode 不能用来定真机型号**，只能作旁证。

### 1.2 传感器模组：7 份 ODM 文件反解出的 I2C/ID

`/root/work/fw-cos13/odmnt/lib64/camera/com.qti.sensormodule.<name>.bin`，全部是 **"QTI Chromatix Header / Parameter Parser V2.0.0 (1910091319)"**（不是 OnePlus 8 那种 408-byte 元素的 V2.0.0，也不是 V3.0.1；见 §1.8）。以下由我们手写解析 `driver = <20Q>`（pool+0）得到并逐项核对：

| 模组文件（前缀） | 传感器 | 8-bit slave（7-bit） | addr/data 字节数 | ID 寄存器 | 芯片 ID | ID mask | 模式数 | lanes（q13） | C-PHY（q14） | tuned 文件 |
|---|---|---|---|---|---|---|---|---|---|---|
| `sunny_imx766` | Sony IMX766 50MP | 0x20（0x10） | 2 / 2 | 0x0016 | 0x0766 | 0xffff | 11 | **3** | 0 | 有（`com.qti.tuned.sm8250_sunny_imx766_20135`） |
| `sunny_imx686` | Sony IMX686 64MP（输出 50MP 级） | 0x20（0x10） | 2 / 2 | 0x0016 | 0x0686 | 0xffff | 9 | **3** | 0 | 有（`..._sunny_imx686_20135`） |
| `ofilm_imx481` | Sony IMX481 16MP 超广 | 0x34（0x1a） | 2 / 2 | 0x0016 | 0x0481 | 0xffff | 8 | 4 | 0 | 有（`..._ofilm_imx481_20135`） |
| `qtech_imx615` | Sony IMX615 32MP 前摄候选 | 0x20（0x10） | 2 / 1 | 0x0016 | 0x0615 | 0xffffffff | 6 | 4 | 0 | **无**（同一目录没有 imx615 的 tuned） |
| `qtech_imx616` | Sony IMX616 32MP 前摄候选 | 0x20（0x10） | 2 / 1 | 0x0016 | 0x0616 | 0xffffffff | 6 | 4 | 0 | 有（`..._qtech_imx616_20135`） |
| `qtech_s5k3m5` | Samsung S5K3M5 13MP 长焦 | 0x5a（0x2d） | 2 / 2 | 0x0000 | 0x30d5 | 0xffff | 7 | 4 | **1** | 有（`..._qtech_s5k3m5_20135`） |
| `shine_ov02b` | OmniVision OV02B10 2MP 微距 | 0x7a（0x3d） | 1 / 1 | 0x0302 | 0x002b | 0xfffff | 1 | **1** | 0 | 有（`..._shine_ov02b10_20135`） |

注：`slave` 是 8-bit 写地址（HakiOS `camsensor.py` 的 RWCTAB02 用这个；7-bit 在括号里）；S5K3M5 的 ID 寄存器是 0x0000（2 字节地址）。V2.0.0 的 `sensorDriverData` 里除 ID 外还有 `pwrup`/`pwrdn` 表、各分辨率 regSetting 等（C0 要解）。

**与 DTS 槽位的匹配（按 CCI 总线 + 地址唯一性）**：

- sensor0 = CCI0 M0 → 只可能是 **IMX766 或 IMX686**（0x20；两者不会同时装）。
- sensor1 = CCI0 M1（0x34）→ **IMX481**（0x34；与同总线的前摄不冲突）。
- sensor2 = CCI0 M1（0x20）→ **IMX615 或 IMX616**（同地址，二选一）。
- sensor3 = CCI1 M0 → **S5K3M5**（0x5a）。
- sensor4 = CCI1 M0 → **OV02B10**（0x7a）。
- 五槽位与 `CameraHWConfiguration` 的物理编号一致，全部四个后摄+前摄在 DTS 中 `status = "ok"`。

**真机很可能是哪套？** OPPO Reno5 Pro+ 5G（PDRM00）公开规格是 50MP 主摄 + 16MP 超广 + 13MP 长焦 + 2MP 微距 + 32MP 前摄；主摄/前摄的 ODM 同时留了 IMX766+IMX686、IMX615+IMX616 两套，其他项目/衍生型号可能用另一套。**不要凭规格表下结论**，必须 C1 读 ID。tuned 文件的有无也不完全一致（imx615 无而 imx616 有；但 engmode 把 imx616 标为不可用）⚠️。

### 1.3 五个 DTS 相机槽位（`qcom,cam-sensor0..4`，fdt.dts 约 L25978–26380）

所有节点：`compatible="qcom,cam-sensor"`，`clock-rates = <19200000>`（19.2 MHz 晶振），`clock-cntl-level = "turbo"`。`csiphy-sd-index` 即 CSIPHY 编号。

| 槽位（推测角色） | cell | CSIPHY | CCI（master；SDA/SCL GPIO） | MCLK（camcc ID；TLMM GPIO） | reset GPIO | 供电（DTS supply → 实际轨；电压） | 附属（DTS phandle） | roll/pitch/yaw |
|---|---|---|---|---|---|---|---|---|
| cam-sensor0（主摄） | 0 | **2**（0xac6e000） | CCI0 **M0**（101/102） | MCLK0（0x49=73；gpio94） | gpio90 | VIO→pm8150_l15 1.8V；VANA→pm8008_l3 2.9V；custom1→pm8008_l5 1.8V；VAF→pm8150a_l9 2.8V；VDIG→camera_dvig0 1.1V（gpio125）；cam_clk→titan_top_gdsc | actuator0 0x64e、flash0 0x64f、ois0 0x650、eeprom0 0x651 | 90/0/180 |
| cam-sensor1（超广） | 1 | **0**（0xac6a000） | CCI0 **M1**（103/104） | MCLK1（0x4b=75；gpio95） | gpio78 | VIO 1.8V；VANA→pm8008_l4 2.8V；VDIG→pm8008_l1 1.05V；cam_clk gdsc | eeprom1 0x652、flash1 0x653 | 90/0/180 |
| cam-sensor2（前摄） | 2 | **4**（0xac72000） | CCI0 **M1**（103/104） | MCLK2（0x4d=77；gpio96） | gpio76 | VIO 1.8V；VANA→pm8008_l6 2.9V；VDIG→camera_dvig0 1.1V；cam_clk gdsc | eeprom2 0x654 | 270/0/0 |
| cam-sensor3（长焦） | 3 | **1**（0xac6c000） | CCI1 **M0**（105/106） | MCLK4（0x51=81；gpio98） | gpio92 | VIO 1.8V；VANA→pm8008_l7 2.8V；VDIG→pm8008_l2 1.05V；VAF→pm8150a_l5 2.8V；cam_clk gdsc | eeprom3 0x655、actuator2 0x656、flash2 0x657 | 270/0/0 |
| cam-sensor4（微距） | 4 | **3**（0xac70000） | CCI1 **M0**（105/106） | MCLK3（0x4f=79；gpio97） | gpio130 | VIO 1.8V；VANA→pm8008_l4 2.8V；cam_clk gdsc | eeprom4 0x658、flash3 0x659 | 270/0/0 |

补充：
- DTS 标签：sensor3 的 MCLK 是 **CAMIF_MCLK4**（gpio98），sensor4 是 **CAMIF_MCLK3**（gpio97）；sensor4 reset 是 **CAM_RESET5**（gpio130）。务必按 DTS 编号，不要按槽位顺序猜。
- 五槽位 `gpio-req-tbl-flags = <1 0>`（MCLK 输出、reset 输出）；都有 active/suspend 两组 pinctrl。
- **sensor1（超广）没有 `actuator-src`**；只有主摄（actuator0，`cci-master=0`，作动器挂在 CCI0）和长焦（actuator2，cci-master=0，在 CCI1）有 AF 马达；OIS 只有主摄（`ois0`）。因此超广的 AF 需另查（可能固定焦或马达挂在别处）；做对焦先只考虑主摄/长焦。⚠️
- 闪光灯：4 个 `qcom,camera-flash0..3`（L33036 起，phandle 0x64f/0x653/0x657/0x659）共用 PMIC LED 源（`flash-source` 0x648/0x649、`torch-source` 0x64a/0x64b、`switch-source` 0x64c；`qcom,leds@d300` 下的 flash_0..2/torch_0..2）。sensor2 无 flash-src。**首次预览不需要做 flash/torch**；`hk_torch.c` 已有先例但 PDRM00 的 PMIC LED 驱动要另做，不要列入 C1–C4。
- 每个 sensor 还有自己的 `eepromN` 节点（S5K3M5/OV02B 等 EEPROM 地址未抄；C1 也不需要）。AWB/AF 工厂校准要读它，属于 C5/C6 的画质工作。
- `qcom,cam-res-mgr`、`qcom,cam-cpas` 等见 DTS；res-mgr 只是资源管理占位。

### 1.4 CCI、GPIOS、MCLK 的寄存器/时钟

| CCI | 地址/长度 | IRQ（DTS `interrupts=<0 IRQ 1>`） | 时钟（camcc ID） | GPIO（DATA/CLK×2） |
|---|---|---|---|---|
| CCI0 | 0xac4f000 / 0x1000 | 0x1cc | `cci_0_clk_src` 0x09、`cci_0_clk` 0x08（37.5 MHz：`clock-rates=<0x23c3460 0>`） | DATA0=101、CLK0=102、DATA1=103、CLK1=104 |
| CCI1 | 0xac50000 / 0x1000 | 0x10f | `cci_1_clk_src` 0x0b、`cci_1_clk` 0x0a | DATA2=105、CLK2=106、DATA3=107、CLK3=108 |

- HakiOS 的做法是 **bit-bang CCI**（如 `instantnoodle_camera.c` 的 `bus`/`i2c_transfer`；PM8008 也是 bit-bang I2C，见 §1.6）。instantnoodle 代码里的总线编号/引脚是 OnePlus 8 的；PDRM00 要换：主摄/超广/前摄在 CCI0，长焦/微距在 CCI1。bit-bang 需按 TLMM 读回/恢复；`instantnoodle` 的引脚驱动直接可搬。
- 每个传感器的 MCLK 是 19.2 MHz（DTS `clock-rates = <19200000>`）；camcc 驱动里 MCLKn RCG/branch 偏移（见 §1.5）：
  - RCG = 0x5000 + 0x1c·n；branch = +0x18（n=0 → 0x5000/0x5018；n=1 → 0x501c/0x5034；n=2 → 0x5038/0x5050；n=3 → 0x5054/0x506c；n=4 → 0x5070/0x5088；n=5 → 0x508c/0x50a4；n=6 → 0x50a8/0x50c0）。
  - **PDRM00 用的是 MCLK0/1/2/3/4**（无 MCLK5/6）：对应 sensor0/1/2/4/3。OnePlus 8 用 MCLK0–3；多一个 MCLK4（sensor3）。
  - 其中 **MCLK4 在 instantnoodle 的 RCG 表里可能没有**（其代码只用 MCLK0–3），C1 要补 `0x5070/0x5088` 的 `csi4`? 不，是 MCLK4；不要和 CSI4 混淆。HakiOS 的 `titan_rcgs` 表按需追加即可。

### 1.5 时钟/电源树：camcc、GDSC、CSIPHY、CSID、VFE、CPAS、SMMU

**camcc 与电源**
- `camcc@ad00000`（0x10000；compatible `qcom,camcc-kona-v2`；时钟源父节点 GCC `cfg_ahb`），hamoa?不，kona。PLL0（Lucid，Zonda 之外）等。Linux 对照：`drivers/clk/qcom/camcc-sm8250.c`（已下载到研究临时目录；文件名不是 camcc-kona.c，后者 404）。
- PDRM00 `titan_top_gdsc`：`gdsc@ad0c144`，状态 0xad0c148，GDSC 时钟 0xad0c16c；DTS 里各 sensor 的 `cam_clk-supply` 与 CSIPHY 的 `gdscr-supply` 都指向它（phandle 0x240）。
- CSIPHY 的 `mipi-csi-vdd-supply` = pm8150_l9 1.2V（`csi-vdd-voltage = <0x124f80>`）；`refgen-supply` = 0x88e7000（0xa0）；`regulator-names = "gdscr","refgen"`。CPAS/CPHY 还需要：GCC `cam_ahb_clk`（GCC 0x0b，地址 0xb008）、camcc `slow_ahb_clk_src`（0x6d）、CPAS ahb/core、camnoc axi 等（DTS 的 cam-cpas clocks；instantnoodle 的相机 init 里已按这些开关）。
- 相机子系统需要：GCC camera AHB on → camcc  GDSC 时钟 on → titan_top_gdsc on → refgen/PHY LDO；instantnoodle 的 `cam=1`/`cam=2` 验证过这些在 SM8250 上的写法。PDRM00 的差异：`camcc@ad00000` 的父/时钟 ID 与 OnePlus 8 同 SoC 应该相同（camcc-sm8250 驱动），但 **GDSC 的寄存器在 0xad0c144** 与 Linux `camcc-sm8250.c` 的 `cam_cc_gdsc` 对得上；不要照抄 redwood（SM7325/yupik）地址。

**CSIPHY（6 个，`qcom,csiphy-v1.2.1`，reg 0x2000 each）**

| PHY | 地址 | IRQ | clocks（ID，按 `cphy_rx_clk_src`, `csiphyN_clk`, `csiNphytimer_clk_src`, `csiNphytimer_clk`） | 用于 |
|---|---|---|---|---|
| 0 | 0xac6a000 | 0x1dd | 0x0e, 0x1b, 0x10, 0x0f | sensor1 超广（D-PHY 4-lane） |
| 1 | 0xac6c000 | 0x1de | 0x0e, 0x1c, 0x12, 0x11 | sensor3 长焦（C-PHY，4 trios ⚠️） |
| 2 | 0xac6e000 | 0x1df | 0x0e, 0x1d, 0x14, 0x13 | sensor0 主摄（D-PHY 3-lane） |
| 3 | 0xac70000 | 0x1c0 | 0x0e, 0x1e, 0x16, 0x15 | sensor4 微距（D-PHY 1-lane） |
| 4 | 0xac72000 | 0x56 | 0x0e, 0x1f, 0x18, 0x17 | sensor2 前摄（D-PHY 4-lane） |
| 5 | 0xac74000 | 0x59 | 0x0e, 0x20, 0x1a, 0x19 | 未用（PDRM00 五个 sensor 只用 0–4） |

（所有 PHY 都 `status="ok"`；表格 IRQ 是 DTS 原始值；注意 3/4/5 号 IRQ 不是连续的，别按序号推。）
- `camcc-sm8250` 的 csi timer RCG/branch 偏移（RCG, branch）：csi0 0x6000,0x6018；csi1 0x6020,0x6038；csi2 0x6040,0x6058；csi3 0x6060,0x6078；csi4 0x6080,0x6098；csi5 0x60a0,0x60b8；PHY 输出 branch：csiphy0 0x601c、csiphy1 0x603c、csiphy2 0x605c、csiphy3 0x607c、csiphy4 0x609c、csiphy5 0x60bc。
- **instantnoodle 现有 `titan_rcgs` 只有 csi0/csi2/csi3 + csiphy0/2/3 + MCLK0–3**（其驱动里 `CSIPHY3` 的超广、`CSIPHY2` 的前摄、`CSIPHY0` 的 C-PHY wide）。PDRM00 必须**新增 csi1/csi4 的 RCG、csiphy1/4 分支**，并去掉/重映射 csi0 的角色（PDRM00 的 csiphy0 是 D-PHY 超广，不是 OnePlus 的 C-PHY wide）。MCLK4 也要加。

**CSID / VFE（4 对，全部 `csid480`/`vfe480`；`csid-lite`/`vfe-lite` 是 lite 变体）**

| 节点 | 基址 / 尺寸 | IRQ | 主要时钟（camcc ID） | 备注 |
|---|---|---|---|---|
| csid0@acb5200 | 0xacb5200/0x1000 | 0x1d0 | ife_csid_clk_src 0x30, ife_csid_clk 0x2f, cphy_rx 0x0e, ife_cphy_rx 0x2e, ife_clk_src 0x2d, ife_clk 0x2c, ife_0_areg 0x2a, ife_0_ahb 0x29, ife_axi 0x2b | 配 ife0 |
| csid1@acc4200 | 0xacc4200/0x1000 | 0x1d2 | 0x39,0x38,0x0e,0x37,0x36,0x35,0x33,0x32,0x34（同序） | 配 ife1 |
| csid-lite0@acd9200 | 0xacd9200/0x1000 | 0x1d4 | ife_csid_clk_src 0x41, ife_csid_clk 0x40, cphy_rx 0x0e, ife_cphy_rx 0x3f, ife_clk_src 0x3e, ife_lite_ahb 0x3b, ife_clk 0x3d | **首帧走这对** |
| csid-lite1@acdb400 | 0xacdb400/0x1000 | 0x167 | DTS 名称顺序疑似有误（`ife_csid_clk_src` 0x41, `ife_lite_ahb` 0x40, `ife_csid_clk` 0x0e, …）；先不用 | 备用 |
| ife0@acb4000 | 0xacb4000/0xd000（+camnoc 0xac42000/0x8000） | 0x1d1 | ife_0_ahb 0x29, ife_0_areg 0x2a, ife_clk_src 0x2d, ife_clk 0x2c, ife_axi 0x2b | 全功能 |
| ife1@acc3000 | 0xacc3000/0xd000 | 0x1d3 | 0x32,0x33,0x36,0x35,0x34 | 全功能 |
| ife-lite0@acd9000 | 0xacd9000/0x2200 | 0x1d5 | ife_lite_ahb 0x3b, ife_lite_axi 0x3c, ife_clk_src 0x3e, ife_clk 0x3d | **首帧走这对**（RAW10 写入） |
| ife-lite1@acdb200 | 0xacdb200/0x2200 | 0x168 | 同 lite0 | 备用 |

- `qcom,cam-cpas@ac40000`：reg 0xac40000/0x1000 + camnoc 0xac42000/0x8000；IRQ 0x1cb；时钟：`gcc_ahb_clk`(GCC 0x0b)、`gcc_axi_hf_clk`(0x0c)、`gcc_axi_sf_clk`(0x0d)、`slow_ahb_clk_src`(camcc 0x6d)、`cpas_ahb_clk`(0x0d)、`cpas_core_ahb_clk`(0x0c)、`camnoc_axi_clk_src`(0x06)、`camnoc_axi_clk`(0x05)。camnoc 的 QoS 设置：instantnoodle 有 `camnoc_axi` 初始化可抄。
- `msm_cam_smmu_ife`（label `ife`）：iommus SIDs **0x800, 0x801, 0x840, 0x841, 0xc00, 0xc01, 0xc40, 0xc41**（context bank 0x400）；IOVA pool 0x7400000 长 0xd8c00000（DTS）。instantnoodle 实测：**只用 0x800/0x840；0x801/0x841 被 hypervisor 拒绝**。PDRM00 直接照这个结论先试 0x800/0x840。
- 首帧最小路径（instantnoodle 已走通并建议沿用的“短路径”）：**CSIPHY → CSID-lite0 RDI0 → IFE-lite0 write master 0 → apps SMMU（0x800/0x840）→ DRAM**，输出 RAW10；不走全功能 IFE/ICP/IPE/BPS/JPEG。这样只要配置 lite 的 RX/WM 和 SMMU，把数据放进 ring（外加 guard page）。后续全功能可换 CSID0/IFE0，但不是首帧必须。
- 其它：`jpeg-enc@ac53000` IRQ 0x1da、`jpeg-dma@ac57000` IRQ 0x1db、`icp`（a5）@ac00000、IPE/BPS 等都在；本期不用。

### 1.6 电源、PM8008 与关键 GPIO

**（a）RPMh 供电（PM8150/PM8150L/PM8150A）**：这些由 HakiOS 的 RPMh 投票驱动；`instantnoodle_camera.c` 的 `instantnoodle_supply()` 就是先例。PDRM00 的对应关系：

| 轨道 | 电压 | 付给谁（DTS phandle） |
|---|---|---|
| pm8150_l15 | 1.8 V | VIO（全部 5 个 sensor；0x9b） |
| pm8150_l9 | 1.2 V | CSIPHY mipi-csi-vdd（0x68） |
| pm8150a_l5 | 2.8 V | sensor3 VAF + actuator2（0x377） |
| pm8150a_l7 | 未抄 | sensor0 OIS `cam_vdig`（0x379） |
| pm8150a_l9 | 2.8 V | sensor0 VAF + actuator0（0x37a） |

**（b）PM8008（7 路 LDO + chip enable）**：在 **I2C SE2 `i2c@988000`**（QUPv3 SE2；400 kHz；gpio115=SDA?/gpio116=SCL? 以 DTS pinctrl 为准——`i2c@988000` 的 pinctrl 是 0x270/0x271，对应 pins gpio115/116；`qcom,pm8008@8` 在 reg 0x08、interrupt GPIO63；`qcom,pm8008@9` 是 regulator 页）。初始化：
- TLMM **gpio112**：pinctrl `pm8008_active`（output-high, pull-up, drive 2）→ 使能脚。**与 redwood 的 PM8008i 不同**（redwood：SE1 GPIO4/5，GPIO3 使能；OnePlus 8：没有 PM8008）。
- I2C 写/读 PM8008（地址 0x08 chip / 0x09 LDO），chip enable 在 `qcom,pm8008-chip@900` 的 `pm8008-chip-en`；LDO 寄存器 block 基址 0x4000 + (n−1)·0x100（DTS：l1@4000, l2@4100, …, l7@4700）。`pm8008_en-supply` 指向 chip-en。
- LDO 分配（DTS 反推）：
  - L1 1.05 V → sensor1 VDIG
  - L2 1.05 V → sensor3 VDIG
  - L3 2.9 V → sensor0 VANA
  - L4 2.8 V → sensor1 VANA、sensor4 VANA
  - L5 1.8 V → sensor0 CUSTOM1
  - L6 2.9 V → sensor2 VANA
  - L7 2.8 V → sensor3 VANA
- **可直接参考的代码**：`hk_camera.c`（HakiOS core redwood）已有 PM8008i 的 bit-bang I2C、LDO 电压设置、enable、读回、`MISC_CHIP_ENABLE` 等（`pm8008_get/pm8008_put`、`LDO_BASE`）；`instantnoodle_camera.c` 的 `camera.c` 里没有 PM8008。把 PM8008i 段迁到 PDRM00 时：换 SDA/SCL 引脚、使能脚 gpio112、确认 `0x08/0x09` 地址与寄存器表一致（PM8008 vs PM8008i 的寄存器兼容需 verify；DTS 的 regulator 子节点与同构，大概率兼容）。⚠️
- 另有一个 **`camera_dvig0_ldo` 固定 1.1 V**（`gpio-regulator@0`，`enable-active-high`，`gpio = <&tlmm 125 0>`，pinctrl `cam_sensor_vana1_default`）→ sensor0 和 sensor2 的 VDIG。走 TLMM gpio125 拉高即可（不走 PMIC）。

**（c）电源时序**：DTS 只给“有哪些轨、多少伏、谁用”，**真正的上电顺序在模组的 `pwrup`/`pwrdn` 表里**（V2.0.0 元素里）。OnePlus 8 的做法：解析 `powerSetting` → 每项按 kind（`VANA/VDIG/VIO/VAF/CUSTOM...`）与 unit 映射到自己的 rail 并设置；PDRM00 的模组表还没解（C0）。**不要手写一套固定上电顺序**；按模组表，配合 DTS 的 rail 对应关系。⏱️ 注意 PM8008 的 enable 必须早于任何读取；MCLK/reset 的时序也在表里。

**（d）复位**：每个 sensor 的 reset GPIO 见 §1.3 表（gpio90/78/76/92/130），TLMM 输出（通常先低/高再放）。CAM_RESET5=gpio130 是 sensor4。

### 1.7 模组文件 V2.0.0（1910091319）的特殊布局（C0 关键）

HakiOS 的 `tools/camsensor.py` 认两种：OnePlus 8 的 V2.0.0（408 字节分辨率元素、全部 u64）和 V3.0.1（196 字节元素）。**PDRM00 的模块是第三种**：头字串仍 `V2.0.0 (1910091319)`，但有 416 字节的分辨率元素（52×u64 = 104×u32），字段布局也不同；直接跑原 camsensor.py 会报：
- `ofilm_imx481`/`sunny_imx686`/`sunny_imx766`：`KeyError: 0`（`stream = struct.unpack_from('<8Q', value(w[2]))`）；
- `qtech_imx615`/`qtech_imx616`：regsetting 解析 `KeyError: 0`；
- `qtech_s5k3m5`：`struct.error: unpack_from requires a buffer of at least 64 bytes ... (actual buffer size is 40)`；
- `shine_ov02b`：解析到 lane 后，打印 power 名称时 `ValueError: not enough values to unpack (expected 3, got 1)`。

**已验证可用的部分**（手写 `driver = <20Q>` at pool+0）：
- 文件头 0x18 = 文件长；`0x98` 处 `(at,count)`，`at` 是 entry 表（每项 `{id u64, offset u64, size u64}`），entry[0] 是 symbol 表（72 B/条：`id u64, name[32], kind i64, parent i64, offset i64, size i64`），entry[1] 是 data pool（u64 字段仍按 8 字节对齐）。`sensorDriverData` 在 pool+0 起始，`driver[5..10] = slave, addr_bytes, data_bytes, id_addr, chip_id, id_mask`。
- `resolutionData`：每个模式 416 B；初步映射（OnePlus V2 对照 + 数据自洽）：
  - `q0` = CFA（0=BGGR, 1=GBRG, 2=GRBG, 3=RGGB，按 camsensor 的映射；PDRM00 数据：imx766/686/481/ov02b=0，imx615/616=3，s5k3m5=1）；
  - `q3` = ？模式相关小值（imx766 0x15, imx686 0x14, imx481 0x12, imx615 0x11, imx616 0x11, s5k3m5 0x14, ov02b 0x0c）——**未确认，C0 要解**；
  - `q4` = 定时像素时钟（imx766 0x4c4b4000=1.28 GHz，imx686 0x5f5e1000=1.6 GHz；其余为 0）；
  - `q5` = line length；`q6` = frame length（例：imx766 18432×6300；imx686 15168×7032；imx481 5120×3562；imx615 11480×5017；imx616 7192×4998；s5k3m5 4848×3314；ov02b 448×1221）；imx766 q4/(q5·q6)=11.02 = fps，自洽；
  - `q7`、`q8` = two blankings/其它（imx766 661, 86 等）；
  - `q9` = 输出像素时钟（imx766 0x2e7eec70 等）；`q10`、`q11` = binnings（均 1）；
  - **`q12` = fps（double，位于模式偏移 +96 字节）**；
  - **`q13` = lanes**；**`q14` = C-PHY 标志**（仅 s5k3m5=1；0 表示 D-PHY）。这两个与 `laneAssign` 的 nibble 数完全对应（0x210→3、0x3210→4、0x0→1），可信度高，但 C0 仍要对照 `streamConfiguration` 验证；
  - 之后是 0/1 小值、settle/stream 相关字段与 symbol id 序列（imx766 的 q15=0x16,q16=0x1e,q17=1,…）；**未完整解**。
- `laneAssign` 符号：8 字节 u64，取低 16 位：imx766/imx686 = **0x210**；imx481/imx615/imx616/s5k3m5 = **0x3210**；ov02b = 0x0。
- 各模组模式数（`len(resolutionData)/416`）：imx766 11、imx686 9、imx481 8、imx615 6、imx616 6、s5k3m5 7、ov02b 1。

**各模组模式 0 摘要**（CFA 为 camsensor 顺序；lane 为 q13；C-PHY 为 q14）：

| 模组 | modes | lane | C-PHY | fps(mode0) | CFA(q0) |
|---|---|---|---|---|---|
| imx766 | 11 | 3 | 0 | 11.02 | 0 (BGGR) |
| imx686 | 9 | 3 | 0 | 15.0 | 0 |
| imx481 | 8 | 4 | 0 | 30.0 | 0 |
| imx615 | 6 | 4 | 0 | 15.0 | 3 (RGGB) |
| imx616 | 6 | 4 | 0 | 24.0 | 3 |
| s5k3m5 | 7 | 4 | 1 | 30.0 | 1 (GBRG) |
| ov02b | 1 | 1 | 0 | 30.24 | 0 |

- 仍未解/需 C0：`streamConfiguration` 的实际宽高/data type（8 个元素的布局与 OnePlus 不同；不能照搬 `w[2]` 当 symbol id）、regSetting（element 大小、symbol 引用方式；可能是 80 B 或别的）、power 表、初始化和 stream-on/off 表的提取，以及接到 `RWCTAB02` 的输出。
- **这就是 C0 的主要工作**：fork 一份 `camsensor.py`（别改仓库里别人正在用的原版；先放自己工具目录），加 416-B 布局并对照全部 7 个模组验证，产出一份 `camtab` + 清单（mode 0 的 W×H、data type、初始/流开寄存器表）。完成后 `driver` 的 I2C 参数、lane 数、fps 都能自动给出。

### 1.8 PDRM00 vs OnePlus 8（instantnoodle）：同 SoC，不同板

| | OnePlus 8（instantnoodle-xnu 已通） | PDRM00（本机） |
|---|---|---|
| 主摄 | IMX586，CSIPHY0，**C-PHY 3 trios**，CCI0 M0 | IMX766 或 IMX686，**CSIPHY2，D-PHY 3-lane**，CCI0 M0 |
| 超广 | IMX481，CSIPHY3，D-PHY 4-lane，CCI1 M1 | IMX481，**CSIPHY0**，D-PHY 4-lane，CCI0 M1 |
| 前摄 | IMX471，CSIPHY2，D-PHY 4-lane，CCI1 M0 | IMX615/616，**CSIPHY4**，D-PHY 4-lane，CCI0 M1 |
| 长焦 | 无 | S5K3M5，**CSIPHY1，C-PHY 4 trios?**，CCI1 M0 |
| 微距 | GC2375，CSIPHY1，D-PHY 1-lane，CCI0 M1 | OV02B10，**CSIPHY3**，D-PHY 1-lane，CCI1 M0 |
| PMIC | PM8150/8150A + PM8009（GPIO1） | PM8150/8150L/8150A + **PM8008（SE2）** + dvig0(gpio125) |
| 槽位/极性 | 不同 | sensor0/1 roll 90；2/3/4 roll 270 |
| 已证代码 | 4-lane D-PHY（非 0 PHY）+ 3-trio C-PHY（PHY0）；CSID-lite0/IFE-lite0；SMMU 0x800/0x840 | 需泛化到 3-lane D-PHY、1-lane D-PHY、4-trio C-PHY；加 CSIPHY1/4 与 CSI1/4 时钟 |

vivo/OPPO 的 camera 配置不是照抄 OnePlus 能跑的原因：**主摄 lane 数、PHY 映射、PM8008 全部不同**。

---

## 2. 软件栈与先例

### 2.1 iOS 16 相机路径（理论上的真实路径）

- App：`Camera.app` → **AVFoundation**（`AVCaptureSession`、`AVCaptureDevice`、`AVCapturePhotoOutput`；含 `CAMCaptureEngine` 等私有框架）→ `mediaserverd` 的 **CMCapture / FigCapture** 图（`FigCaptureDevice`、`FigCaptureStream`、`FigCaptureSession`、`FigCaptureISPProcessingSession`；`BWFigCaptureDeviceVendor`、`BWFigVideoCaptureStream`、`BWStillImageCoordinatorNode`、`BWGNRNode` 等）。
- 真机 D22（iPhone X）/iOS 16.7.16 上，图里的相机设备来自 `H10ISP.mediacapture`（由 CMCapture 在 mediaserverd 里 dlopen；HakiOS 与 haxi0/iphont 的注释都用 D22 的 `H10ISP.mediacapture` 对象布局和 `D22/AVCaptureSession.plist` 格式表）。用户态经 `AppleH10CamInUserClient` 进 `AppleH10CameraInterface.kext`（IORegistry 类名 `AppleH10CamIn`），由 kext 控制 ISP（`isp,t8030`）和相机。公开证据：iPhone 11 的 IORegistry 里出现 `AppleH10CamIn`；`AppleH10CamIn` OOB write 分析文里把 kext 写作 `AppleH10CameraInterface.kext`。
- **不是 AppleH16CamIn**：`AppleH16CamIn` / `AppleH16CamInUserClient` 出现在 iOS 27 / V57AP（24A446）的 `UniXNU/FuxiCamera`（SM8550，Titan 780）里；这是另一代（H16）的纯内核协议。PDRM00 的 D22+iOS 16 目标是 H10 代。⚠️ 建议在解开 PDRM00 实际 rootfs 后先用 `ls /System/Library/Extensions` / 查 `H10ISP.mediacapture` 与 plist 确认一次（本研究没做 rootfs 解包）。这是低风险的确认，不影响路线选择。
- 结论：**iOS 16 在 PDRM00 上没有“AppleH16CamIn→HAL→VFE”这条现实路线**。想在 D22 iOS 16 上让 Camera.app 认出相机，只有两条路：
  1. **用户态替换 FigCaptureDevice（HakiOS/instantnoodle 路线）**——已被证明能在 iOS 16.5/16.7 上出 Camera.app 预览；不碰 Apple 的 camera kext。**推荐**。
  2. **纯内核仿真 AppleH10CamIn + 完整硬件 ISP**——没有 iOS 16/SM8250 先例；工作量按“月”计；参考 `UniXNU/FuxiCamera`（且它是 H16/SM8550/iOS27）。不推荐作为首条路线。

### 2.2 已走通的 iOS 16 用户态路线（HakiOS / instantnoodle）

数据流：
```
Camera.app
  → AVFoundation / mediaserverd (CMCapture, FigCaptureDevice/Stream)
  → [inject_media.c 替换 BWFigCaptureDeviceVendor 的 create → 自己的 FigCaptureDevice（camera_device.c）]
  → /dev/hk-camera（sys/hk_camera.h, RWFRAME 头：w/h/stride/format/bayer/black/seq/曝光/增益/…）
  → 内核 camera driver：sensor 上电初始化 + CSIPHY → CSID-lite0 → IFE-lite0 → SMMU → ring（RAW10）
  → camera_device.c 取帧 → camera_isp.c（CPU）或 camera_gpu.c（Mesa OpenGL ES 3）做 black level/LSC/AWB/CCM/sRGB gamma/zoom
  → 交给 FigCaptureStream 的 output buffer / 后续静态图路径
```
- **无需 Apple camera kext**；`H10ISP.mediacapture` 只被模仿**对象布局与格式名**（`camera_device.c` 头文件的注释）；`inject_media.c` 在 `mediaserverd`（libhackios-media.dylib）里换掉 `BWFigCaptureDeviceVendor` 的 create 函数。
- 内核 ABI：`/dev/hk-camera` + `sys/hk_camera.h`；boot args `cam=1..5`（1 查看/读寄存器；2 上电读 chip ID；3/4 测试帧/传感器帧；5 对 iOS 提供 `/dev/hk-camera`）；`cam_sensor=wide|ultra|front|macro` 选 sensor；还有 `cam_step`, `cam_pll2`, `cam_gain`, `cam_shutter`, `cam_focus`, `cam_keep`, `cam_cci_burst`, `campattern` 等（instantnoodle doc/T07）。PDRM00 应沿用同一套接口/参数名以减少用户态改动。
- 用户态 4 个组件：
  - `camera_device.c`：`FigCaptureDevice`/`FigCaptureStream`（CoreMedia 派生对象）；按 D22 `AVCaptureSession.plist` 给格式名。instantnoodle 版 2534 行（比 HakiOS apollo 里 1828 行的旧版多；含 `FigCaptureISPProcessingSession`? 或至少 16.5 需要的字段——移植要用 instantnoodle 这个版本，别用 apollo 的旧拷贝）。
  - `camera_isp.c`：CPU 图像管线（黑电平、LSC、AWB/AE 增益、CCM、sRGB gamma、变焦；无降噪）；静态图和预览都能用，90–140 ms/帧（OnePlus 8）。
  - `camera_gpu.c`：Mesa `libOSMesa.8.dylib`（Adreno 650 freedreno）OpenGL ES 3 做预览合成，12–13 ms/帧，约 30 fps；失败或单帧 >50 ms 回退 CPU；静态图和 LSC 仍留 CPU。
  - `inject_media.c` / `inject_camera.c`：注入到 mediaserverd / Camera.app（能力、缩放、图标等）。
- **PDRM00 的内核资源 ID（SMMU 0x800/0x840、CSI/IFE 架构）与 instantnoodle 同代**；相机内核框架大部分可平移。

### 2.3 先例与证据（按可复用度排序）

1. **`Evsio0n/instantnoodle-xnu`（OnePlus 8，SM8250，iOS 16.5，D22 rootfs）— 直接基础**
   - 仓库：<https://github.com/Evsio0n/instantnoodle-xnu>（2026-11-17 最后 push；基于 HakiOS 与 haxi0/iphont-xnu-kernel；xnu-8796.121.2；iOS 16.5）。
   - 文件（实测路径，来自其仓库）：
     - `xnu/files/bsd/dev/instantnoodle_camera.c`（4416 行，187,626 B；SM8250 的相机驱动。头注释列出：CCI、PM8008 无、CSIPHY、CSID 等；`cam=1..5`、boot args 见上）。
     - `xnu/files/bsd/dev/hk_camera.c`（4273 行，161,516 B；redwood 原版 PM8008i/相机驱动，在 `board=instantnoodle` 时把 `cam=N` 交给上者）。
     - `xnu/files/bsd/dev/hk_torch.c`（36,289 B）、`sys/hk_camera.h` 等。
     - `userland/src/camera_device.c`（2534 行，101,254 B）、`camera_isp.c`（1183 行，40,242 B）、`camera_gpu.c`（622 行，28,462 B）、`camera_gpu.h`、`camera_isp.h`、`inject_media.c`、`inject_camera.c`、`camera_avtest.m`、`camera_test.c` 等。
     - `tools/camsensor.py`（8536 B；V2.0.0/V3.0.1 解析器，含 OnePlus 的 408-B 布局）、`tools/camraw.py`、`tools/camtuning.py`（tuned 二进制 → `.isp` 参数表）。
     - 文档：`docs/subsystems/input-peripherals.md`（相机章节有完整的 OnePlus 8 硬件表、读 ID/帧路/相机 App 的实测记录与限制）；`docs/TODO.md` T07；`docs/KNOWN_ISSUES.md`。
   - 实测状态（README + docs，2026-11-04…11-15）：
     - `cam=2` 读出全部四个 chip ID：IMX586 0x0586、IMX481 0x0481、IMX471 0x0471、GC2375 0x2375。
     - 前摄 IMX471 的 4-lane D-PHY 帧路（CSIPHY2 → CSID-lite0/IFE-lite0 → SMMU）打通；`cam=5` 给 `/dev/hk-camera`；Camera.app 有 **1504×1128 实时预览**、快门出 **4032×3024 HEIC**（软件编码 3.4 s）、Photo/Video/Portrait 模式切换不崩 mediaserverd；软件 CPU 管线 + GPU 预览（12–13 ms，30 fps）；点按对焦：IMX471 无马达，是 no-op。
     - 0.5× 超广已并入（mode 6；IMX481 帧路打通）；主摄 IMX586（C-PHY）只做到 CSID-lite0 收到 4000×3000 RAW10 包（无 ECC/CRC 错），还没进内存/进 iOS；微距无路径；前摄无 tuning；视频/Live Photo 无；Portrait 无深度；超广/长焦等尚未全接。→ **不要以为 instantnoodle 五摄都通了；5 个里主要就 wide/front 用上，UW 后来部分打通**。
     - 头注释/代码限制：`instantnoodle_camera.c:2417` 左右明确 `hw->csiphy != 0 ? (cphy || lanes != 4) : (!cphy || lanes != 3)` → 只支持“非 0 PHY 的 4-lane D-PHY”与“PHY0 的 3-trio C-PHY”；`cam=3/4` 帧路与 `camera_gpu` 的 CPU fallback 都在。
   - **对 PDRM00 的价值**：内核框架（camcc/titan GDSC/CSIPHY/CSID-lite0/IFE-lite0/SMMU、/dev/hk-camera、boot args）与用户态整套（FigCaptureDevice/ISP/GPU/inject）几乎可照搬；需要改的是板级：sensor 表、管线 lane 配置、PHY/CCI 映射、PM8008、PLL/MCLK。

2. **HakiOS core（`oosexgang/hakios-xnu-kernel`，`common` 分支，2026-12-26）**
   - 已有完整 camera 子系统（`components/camera/` 13 个文件；`drivers/board/camera.c` 175,686 B；`include/board/camera.h` 4,424 B；`userland/userland/rc.jobs.camera*`；workbench 测试）。默认板是 **redwood/SM7325**；`docs/features.md` 的 `camera-sm7325` 能力要求：`spmi` channels、pins、clocks、rpmh、`smmu camera-stream`、`camera { pmic-pins, pmic-reset, sensors }`；boot arg `cam=N`。
   - `drivers/board/camera.c` 头注释直接写“SM7325 的相机块；在 redwood 上写……四个 sensor：OV02B10（2MP macro）、S5KHM2SD 108MP wide、OV16A1Q 16MP front、S5K4H7 8MP ultra-wide”；**没有 kona/SM8250 代码路径**。`README` 的可用功能列表没有 camera（照片、音频、Wi-Fi 等；相机属于“部分/未完成”）。
   - 本地 `/root/work/hakios` 是旧快照，`src/` 里没有 camera；当前 GitHub `common` 才有（HakiOS 有新相机；不能拿本地旧树当结论）。`docs/camera-x6826b.md` 在 `mtk` 分支；`main` 也有 camera 代码。
   - **对 PDRM00 的价值**：redwood 的 `hk_camera.c` 有 **PM8008i bit-bang**（PDRM00 需要的模块，OnePlus 8 版没有）；`components/camera` 是较新的组织方式；`mtk` 文档总结了 CMCapture 的坑。redwood 的 sensor 表/CSIPHY 代码对 PDRM00 不适用（SM7325 是 yupik，寄存器不同）。

3. **HakiOS apollo（`Ehgemus/hakios-apollo`，archived；小米 10T，SM8250）**
   - 仅有声/触/GPU/WiFi/电池；README 没把 camera 列入可用项。`xnu/files/bsd/dev/hakios.camera.c`（4264 行）+ `hk_userland/camera_device.c`（1828 行）/`camera_isp.c`（1033 行）是从 redwood **拷贝、未适配**的：文件头写的是 OV02B10/S5KHM2SD/OV16A1Q/S5K4H7 和 SM7325 寄存器；本机 `research/ref-apollo`/`/root/work/hakios-apollo` 的 README 明确 camera 未 port。**能参考的只有结构和旧接口，不是可运行的 PDRM00 驱动**。

4. **HakiOS `camera-x6826b.md`（Infinix Hot 20 X6826B，MT6768，iOS 16.5，mtk 分支，70,940 B 俄文）**
   - 走与 instantnoodle 相同的“用户态 FigCaptureDevice + mediaserverd 注入”路线，在非高通机上做到了 **Camera.app 实时预览**；但静态拍照卡在 `BWGNRNode`、视频卡在 VideoToolbox。价值极高（见 §2.5 的 CMCapture 清单），说明预览与拍照是两个独立难关。

5. **UniXNU 的相机成功案例（web，2026-12 月；未在本机验证）**
   - `UniXNU/FuxiCamera`（新建 2026-12-23，SM8550 Titan 780，小米 13 fuxi；纯内核 camera 子系统）：`kernel/FuxiAppleH16CamIn.cpp`（202,558 B）、`kernel/QcomCameraDarwin.cpp`（226,825 B）、`src/QcomCam*.c` 等；实现 **AppleH16CamIn + AppleH16CamInUserClient**（iOS 27.0.1 / V57AP，79-slot META）、CSIPHY/C-SID/CDM/IFE780/IPE/BPS/JPEG/SMMU/ICP、完整整数 Chromatix ISP（LSC/AWB/CCM/gamma）、PDAF/AF/OIS/EEPROM、PMIC flash。PR #2（12-24，H16 bridge）、#8（12-24，full V57AP protocol/多摄并发）。
   - `UniXNU/UniXNU-fuxi` README/状态：目标 iOS 27.0.1（24A446，V57AP）；相机“四摄 HEIC 拍照正常、后摄补全至 30× 变焦、修复取景器/视频偏色与长焦/前摄倒置，1080p/4K 录像仍在完善中”；文档 `docs/zh/devices/fuxi-kerfand.md` 的 camera 为 implemented；boot args `cam=1` 用纯内核 FuxiCamera。**SM8550、iOS 27、H16、Titan 780**。
   - `UniXNU/QcomCamera` + `UniXNU-sheng`（小米 Pad 6S Pro，SM8550）：PR #257（2026-12-20 合并）使 QcomCameraService IOUserClient + CMIOExtension 可用（前 S5KJN1/OV32D40，1920×1080 NV12 等）；面向 macOS 27 的 CoreMediaIO 路径（sheng 的 iOS/desktop）。
   - **SM8250 没有 UniXNU 相机成功案例**：`UniXNU/UniXNU` 的 `alioth`（Redmi K40，SM8250）camera 状态为 **planned**（依赖链：SoC clock/power → CCI/GPIO → module/EEPROM/actuator → ISP → OS service；firmware provenance gate，未记录相机固件 hash）；`pdx203` camera 为 ❌；`apollo` 仅触/GPU/音频/WiFi/电池。`UniXNU/QcomCamera` 目前是 SM8550 系。
   - 另外：`UniXNU/UniXNU` 的其他设备（如 munch, alioth）均无相机结果；`FuxiCamera` 的架构可学（尤其“纯内核 + 完整 ISP”的未来方向），**不能直接移植到 SM8250/Titan 480**。**结论：UniXNU 路线当前不适用于 PDRM00 的 iOS 16。**

6. **本地 `/root/work/unixnu-sheng`**：早先检查：没有 camera 驱动；`QcomIris` 是 VPU（视频编解码）不是相机；`capture-sheng-camera.sh` 仅从 macOS 主机 AVFoundation 抓流，不是设备相机。**不要误当相机先例**。（之后如果该树更新到含 QcomCamera，需重新检查。）
7. **本地参考**：`research/refs/instantnoodle*`（README、hw、failed、hackios patch）；`research/refs/instantnoodle.md` 是 README 快照；完整仓库已下载到 Windows 临时目录 `C:\Users\Elysia\AppData\Local\Temp\inst-full.tar.gz`（21,087,261 B；WSL `/tmp/inst-full/instantnoodle-xnu-main` 解压；`/tmp` 可能在 WSL 重启后丢，tar 在 Windows 侧持久）。`instcamsrc` 有相机源码副本。

### 2.4 用户态 CMCapture 的事实（来自 `camera-x6826b.md`；对 C4/C5 有直接指导）

1. **`tccd` 必须在运行**（相机权限）；否则设备创建后 5–7 秒被图拆掉，而且图不会调用 `RequestStreams`。
2. **`FigCaptureISPProcessingSession`**（设备类的 slot 1；图里用于输出引擎 `SessionType = 4`）必须实现：`FigCaptureISPProcessingSessionGetClassID`、`{version, prepare, process, flush}`、`SupportedOutputs`、`InputPixelBufferAttributes`、`OutputPixelBufferAttributes`、`DeferAdditionOfAttachments`、`DefaultProcessingParameters`、`OutputHandler`。没实现时图会在 `RequestStreams` 之前就放弃（“no answer for”日志）。
3. **`ModuleInfo`**：流要返回 `{sensorID, ModuleLensID/ActuatorID/IntegratorID/FocusID, ModuleIDSchemeVersion}`；图按 sensorID 查 `D22/CameraSetup.plist`。sensorID 不匹配 → `BWFigVideoCaptureStream init` 返回 nil，图每 ~30 ms 重试。需要用 D22 里真实存在的 sensorID/配置（不能随便编）。
4. **`VideoOutputsColorInfo`**：图在建图后无条件读取；读不到会拆掉整个图。返回空字典即可。
5. **发帧时机**：只在 `VideoOutputsEnabled` / 图真正 `Start` 之后；不要在 `RequestStreams` 里发帧（会在 libdispatch 里 SIGSEGV，~3 ms）。
6. **buffer 规格**必须来自图分配的 buffer pool（`VideoOutputConfigurations[out].BufferPool`、`RetainedBufferCount`、`CVPixelBufferPoolGetPixelBufferAttributes`），不要用自己的 Width/Height/PixelFormat。
7. **静态拍照路径**（HakiOS MTK 上到的位置）：快门 → `captureStillImageNowWithSettings:captureSettings:` → 帧经过 TimeMachineCoordinator → BufferRouter → StillImageCoordinator → **`BWGNRNode` 停住**；GNR 需要带 `MetadataDictionary`（`PortType`、`BracketedCaptureSequenceNumber`、`PreBracketingFrame`、`RequestedExposureBias`、`ProcessSequence`、`SynchronizedStreamsCaptureID`、`ProcessingType` 等）的附件；`FigCaptureISPProcessingSession`（SessionType 4）没被调用 → 无法完成 GNR/输出。HEIC 报 **`-12908`（`kVTCouldNotFindVideoEncoderErr`；没有 HW HEVC 编码器/VideoToolbox 插件）**；可在 CameraUI 里禁用 HEVC（`CAMCaptureCapabilities isHEVCEncodingSupported` / `CAMUserPreferences _preferHEVCWhenAvailable`）以走 JPEG；视频同样卡在 VideoToolbox 编码插件。
8. 相机图标：MobileGestalt 的 `still-camera` 标签来自设备树 `/product/camera` 与 `/arm-io/isp`；没有这两个节点时 SpringBoard 不显示 Camera 图标（HakiOS `libredwood-sb` 的 `show_camera_icon`/`setVisibilityOfIconsWithVisibleTags:` 是 workaround）。PDRM00 的 device tree 需不需要/有没有类似补丁要看现有 HakiOS 桌面实现。
9. **与 instantnoodle 的差异**：instantnoodle 的 README/docs（iOS 16.5）声称 HEIC 拍照成功（软编 3.4 s），`camera_device.c` 2534 行；HakiOS mtk（16.5）则停在 BWGNR/HEVC。两者在同一 CMCapture 框架下，说明 **能否拍照取决于 `camera_device.c` 是否补齐了 GNR 所需的附件/processing session，以及 rootfs 的编码能力**。PDRM00 的 16.7.16 需要实际跑 C5 才知道。→ 计划把 C5 单列并设时间盒；**C4 预览成功后必须向 lead 报告“还不能拍照”，不要静默地把预览当相机完成**。

### 2.5 HakiOS 的 `camera_device.c` 关键点（可在 instantnoodle 版里直接找）

- 类/对象：`FigCaptureDevice`（device class）、`FigCaptureStream`（streams）、`FigCaptureISPProcessingSession`（如上）；对象按 CoreMedia/CMCapture 的 `class` 派生布局；instance 用 `OSObject` 类似的内存分配；
- stream 的 `ModuleInfo` 用 `sensorID` 与 `CameraSetup` 匹配、`VideoOutputsColorInfo` 返回 `{}`、`VideoOutputsEnabled` 后才发帧、缓冲来自图池；
- `camera_device.c` 由 `mediaserverd`（注入的 `libhackios-media.dylib`）加载；`inject_media.c` 改 `BWFigCaptureDeviceVendor` 的创建函数；
- `camera_isp.c`（CPU）与 `camera_gpu.c`（OpenGL ES 3/Mesa/freedreno）是两条渲染路径；**PDRM00 若 GPU 没弄好，预览可先全 CPU**（instantnoodle：CPU 90–140 ms/帧，约 7–11 fps；GPU 12–13 ms/帧、30 fps）。重负载时 CPU 下掉到 15 fps 左右；用于验证够用，日常体验不行。

---

## 3. 缺口清单与最可行路线

### 3.1 可复用 vs 缺

| 项目 | 现状 | 说明 |
|---|---|---|
| 相机驱动架构、boot args、`/dev/hk-camera` 协议 | ✅ 有（HakiOS core / instantnoodle） | 直接移植；文件名/board 分发按 PDRM00 现状接入（`board=` 或取 `hk_camera.c` 的分发方式）。 |
| SM8250 的 CSIPHY/CSID-lite/IFE-lite/SMMU 驱动代码 | ✅ 有（instantnoodle，以 OnePlus 8 的接线） | 需重映射 PHY/CCI/时钟，泛化 lane。 |
| 用户态 FigCaptureDevice、ISP、GPU、inject | ✅ 有（instantnoodle `camera_device.c` 等） | 需换 sensor 名、tuning 名、sensor 选择；D22 rootfs 的 iOS 版本差异要测。 |
| PDRM00 `camsensor` 表（ID/初始化/流开/分辨率/power） | ❌ 缺 | 必须 C0 改解析器；否则没有可用的寄存器表。 |
| 真实 sensor 型号判定 | ❓ 未知（4 个候选二选一） | C1 `cam=2` 读 ID。 |
| PM8008 on SE2 + enable GPIO112 + dvig0 GPIO125 | ❌ 缺（需移植） | `hk_camera.c` redwood 有 PM8008i；需换 bus/pin/enable 并核对寄存器。 |
| PM8150/8150L/8150A RPMh 投票 | 部分/需确认 | instantnoodle 有 `instantnoodle_supply` 先例；PDRM00 若无相机相关 RPMh 调用需补。 |
| CSIPHY lane：3-lane D-PHY（主）、4-lane D-PHY（超广/前）、1-lane D-PHY（微距）、C-PHY 4 trios（长焦） | ❌ 缺（现有只支持 4-lane D-PHY 和 3-trio C-PHY） | 核心新代码。 |
| CSIPHY1/4 + CSI1/4 RCG/branch、MCLK4 | ❌ 缺（现有 RCG 表没有 csi1/csi4） | 加时钟项。 |
| Camera.app 预览（16.7.16 rootfs） | ❓ 未测 | 先例是 16.5；注意 16.7.16 的 CMCapture 差异。 |
| 静态拍照（HEIC/JPEG）、GNR 附件、HEVC 编码 | ❓ 高风险 | instantnoodle 16.5 通；HakiOS mtk 不通。按 C5 单独做与止损。 |
| 画质：LSC/AWB/CCM、tuning `.isp`、EEPROM 校准 | ❌ 缺（PDRM00 的 tuned 存在但没转） | `tools/camtuning.py` 能读 V2.0.0 tuned（cc13/lsc40/AWB）；PDRM00 tuned 格式是否同版需 C0 验证；前摄没有 tuned（imx615）更麻烦。 |
| AF/OIS | ❌ 缺 | 主摄 actuator0/长焦 actuator2、OIS 仅主摄；先不做或做简单 VCM。instantnoodle 的 IMX471 无马达所以 AF 是 no-op；主摄需要新做。 |
| 闪光灯/手电 | ❌ 缺（PDRM00） | `hk_torch` 有先例，但 PM8150L 的 LED 驱动是单独工作；不作为首帧/预览前提。 |
| 多摄切换/变焦、SAT、视频、Portrait 深度 | ❌ 缺 | 先例仅“部分”（FuxiCamera 有多摄；SM8250 无）。远期。 |
| 全功能硬件 ISP（完整 VFE + Chromatic/3A） | ❌ 缺，且无 SM8250/iOS16 先例 | FuxiCamera 是 SM8550/iOS27；不在本期。 |

### 3.2 三条路线

| 路线 | 内容 | 判据 | 评价 |
|---|---|---|---|
| **A. 用户态 FigCaptureDevice 替换 + 内核 RAW10 帧（推荐）** | 移植 instantnoodle 的内核相机帧路 + 用户态 Camera.app 栈；CPU/GPU ISP 在用户态 | Camera.app 预览、拍照 | 唯一在 iOS 16 上被证明过的路线；工作量集中在板级 bring-up + CMCapture 修补。 |
| B. 纯内核 AppleH10CamIn + 硬件 ISP | 仿真 H10 协议，驱动完整 IFE/VFE + Chromatix | 原生相机路径 | 无苹果侧接口资料、无 SM8250 先例；FuxiCamera（SM8550/iOS27/H16）可参考但不可直接搬；月级，不建议。 |
| C. 只做“内核拿到帧”的演示 | 只到 `/dev/hk-camera`/dump，不碰 iOS | 串口日志/raw dump | 无法让 Camera.app 看到相机；但它是 A 的 C1–C3 段，应作为阶段门，不是终点。 |

**推荐：A，并把 C 作为 A 的必经里程碑。** 不做“从零完整相机驱动”；复用 instantnoodle 的约 80% 框架，新增：

1. **C0**：`camsensor`（PDRM00 V2.0.0 416-B）解析 + 模式/power/reg 表。
2. **C1**：PM8008 SE2 + 电源 + MCLK + 读全 5 个 ID（先确认实际型号）。
3. **C2**：前摄（4-lane D-PHY on CSIPHY4）首帧——复用现有 lane 代码，改 PHY/时钟。
4. **C3**：主摄（3-lane D-PHY on CSIPHY2）——泛化 lane 配置，新增 CSIPHY/CSID 支持。
5. **C4**：用户态接入 → Camera.app 预览（先用前摄或主摄；建议先看前摄路径跑通时间线，主摄准备好后切主摄）。
6. **C5**：拍照/画质（单独时间盒）。
7. **C6**：超广（PHY0 as D-PHY 4-lane；改 PHY0 的 C-PHY 假设）、长焦（4 C-PHY）、微距（1-lane）；变焦/切换。
8. **C7**（可选，远期）：全硬件 ISP、OIS/PDAF、视频。

### 3.3 “最小可见功能”具体定义

- **最小内核里程碑**：一个 sensor（前摄优先；或主摄）的 RAW10 帧通过 CSIPHY→CSID-lite0→IFE-lite0→SMMU 落 DRAM，CRC/ECC 0 错、包计数正常，dump 能看出图像（非全零/非固定 pattern）；串口日志有 `cam=3`/`cam=4` 的阶段行。**先不碰任何 iOS 用户态**。
- **最小可见 iOS 里程碑**：Camera.app 打开 → 出 **主摄** 实时预览（可接受：无拍照、无变焦、无模式切换；CPU ISP 7–15 fps；点按对焦 no-op）；连续 5–10 分钟不崩 mediaserverd。到此才叫“相机预览可用”，不是“相机完成”。
- **最小可交付相机**：主摄预览 + 拍照（优先 HEIC；不行则 JPEG）、基础画质（LSC/AWB/CCM）；至少 Photo 模式；其余摄/视频 不在最小范围。
- **不建议的“最小”**：直接上 5 摄切换或先做硬件 ISP；也不建议先写全功能 IFE/JPEG 硬件编码。

### 3.4 未知数 / 风险（按影响排序）

| # | 未知 | 影响 | 怎么快速验证 | 失败时退路 |
|---|---|---|---|---|
| R1 | 真机主摄 IMX766 还是 IMX686；前摄 IMX615 还是 IMX616 | 选错模组表 = ID 读不到/初始化错 | C1 `cam=2` 读 ID（读 0x16 两次，选 mask 匹配） | 分别试两套模组表；ID 本身就能定 |
| R2 | PM8008 on SE2 在本项目 XNU 里能否 bit-bang / 使能 | 所有 sensor 的 VANA/VDIG 无电 → 全部读不到 | C1 先读 PM8008 chip rev / 写读一个 LDO；逻辑分析/回读；先单独测 gpio112/115/116 | 改由 RPMh 或固定供电不可行；若 PM8008 不通 → 停止，返回需要搞清 PMIC/I2C |
| R3 | 3-lane D-PHY（主摄）在 CSIPHY 1.2.1/CSID 480 的寄存器写法 | 主摄不能出帧；Camera.app 主摄预览受阻 | 用 Linux `camss-csiphy-3ph-1-0.c`/下游或 Android 寄存器；先读 Android 的 `cam_sensor`/CSIPHY 设定（ODM camera 配置/内核源码不可得）; 试验 lane enable mask / settle | 暂以前摄/超广帧充当 Camera.app 的“back”展示（instantnoodle 曾用前摄帧当 back），同时继续攻主摄 |
| R4 | 4-trio C-PHY（长焦）、1-lane（微距） | 仅影响 C6 | 分别 C6；拆开时间盒 | 放弃长焦/微距，仅 3 摄（主/超广/前） |
| R5 | PDRM00 iOS 16.7.16 的 CMCapture 与 16.5 的差异 | 用户态端口可能不认/崩溃 | C4 最小 bring-up：先跑 `inject_media` + 最小 device，看日志/图是否建；保留旧版 `camera_device.c` 对照 | 参考 HakiOS `mtk` 的已知失败点逐项补（tccd/ISP session/ModuleInfo/VideoOutputsColorInfo/发帧时机/buffer pool） |
| R6 | 静态拍照（HEIC/VideoToolbox/GNR） | 预览≠拍照；Camera.app 可能崩溃/存不了 | C5：先 JPEG fallback、关 HEVC；看 BWGNR 卡点；按 mtk 文档补附件 | 接受“预览 only”，或从其它 app/自定义导出实现；不要无限投入 |
| R7 | PDRM00 tuned `.bin` 与 `camtuning.py` 兼容性/前摄无 tuning | 颜色/曝光可用性 | C0/C5 用 `camtuning.py` 读 tuned 的 cc13/lsc40/AWB 段；先用默认/灰世界 | 先用 `camera_isp.c` 的灰世界 AWB + 默认 CCM；画质后置 |
| R8 | 设备树/ADT 缺 `/product/camera`、`/arm-io/isp` → Camera 图标不显示 | 仅 UI 可见性 | 参考 HakiOS `show_camera_icon`/`libredwood-sb` 的 workaround；或 SpringBoard visible tags 注入 | 已存在 HakiOS 侧 workaround，可复用 |
| R9 | 无 GPU：CPU ISP 帧率低（7–15 fps） | 体验差、发热 | `camera_gpu.c` 需要 Mesa/freedreno/GPU 初始化；与 GPU 计划（M12）对齐 | CPU-only 先行；预览做到能验收即可，GPU 后补 |

---

## 4. 分步计划（C0 → C7）

> 估时为**一个熟悉内核的开发者、专注有效工作日**，不含等 CI、等用户开 TWRP、构建排队；多人并行对板级调试基本不线性加速。每步结束都应有“明确的失败出口”，不许带着未验证假设进入下一步。

### C0 — 静态：把 PDRM00 模组变成可用的表（1–2 人日；本文件已完成大半）

- **做**：
  1. fork `instantnoodle-xnu/tools/camsensor.py` 到 PDRM00 私有工具（不要改原仓库文件）；加 416-B 分辨率元素布局（q0 CFA，q12 fps@+96，q13 lanes，q14 cphy，q4/q5/q6 时钟/行/帧长等）与 64-bit regSetting/power 解析；解掉 `streamConfiguration` 8 元组、power 表、初始化/流开/流关表、`res0..resN`。
  2. 对照 7 个 ODM 模组跑通；验证 driver 的 slave/ID 与 §1.2 一致；输出 `hdrtab`/清单（模式 0 的 W×H、data type、fps、lane、settle、寄存器表计数、power 表摘要）。
  3. 验证 `camtuning.py` 能否读 PDRM00 的 tuned 文件（只需确认哪些段可用；不在 C0 转全部）。
  4. 画一张“sensor 槽位 ↔ mode0 寄存器表 ↔ 上电表 ↔ CCI/PHY/MCLK/电源”的最终接线表。
- **判据**：全部 7 个模组解析成功（脚本无异常）；`camtab` 输出可被后续内核表格直接吃进；ID 无冲突；主摄可列出至少一个完整模式的 W×H/data type。
- **止损**：若 416-B 布局在 2 天内解不完整（尤其 stream/reg 表），改为“只解 ID + power + 找到 mode0 的 stream-on 表”继续 C1；reg 表可分工/延后，但别带着错误布局硬写初始化。
- **提示**：`sensorDriverData` 结构可先用 7 个模组的 `driver[5..10]` 反证；`resolutionData` 的 q13/q14 与 `laneAssign` nibble 数已互相吻合；`sensorDriverData` 后面是 `pwrup`/`pwrdn` 的 `(count, symbol)` 对（OnePlus V2 是 driver[15:19]，PDRM00 布局可能不同，要试）。

### C1 — 上电 + 读 ID（`cam=2` 等价；2–4 人日，含 PM8008 可达 1 周）

- **做**：
  1. 新建/改建 PDRM00 相机驱动文件（建议 `pdrm00_camera.c`，或复制 instantnoodle 的 `instantnoodle_camera.c` 改名；保留 `hk_camera.c` 原样，用 board/profile 分发，避免影响 redwood/QEMU）。
  2. 接资源：GCC camera AHB → camcc GDSC → titan_top_gdsc；RPMh 拉 pm8150_l15、pm8150_l9、pm8150a_l5/l7/l9（按需）；加 MCLK0–4 的 RCG/branch 到 camcc 时钟表。
  3. 实现/移植 PM8008：SE2 gpio115/116 bit-bang；gpio112 拉高；I2C 地址 0x08/0x09；按需要 enable chip-en 与 LDO；读回验证；`camera_dvig0_ldo` = gpio125 拉高。
  4. 写 `cam=1`（只查看/读寄存器）与 `cam=2`（上电→reset→读 ID→下电恢复）：按 DTS 槽位逐个读；日志以小写十六进制打印读到的 ID 与期望值，失败不 panic。
- **判据**：`cam=2` 在五个槽位读到与下表一致的 ID，且 `cam=1` 不写任何寄存器；电源/引脚在结束后复位；串口无 fault。
  - 期望：sensor0 ∈ {0x0766, 0x0686}；sensor1 = 0x0481；sensor2 ∈ {0x0615, 0x0616}；sensor3 = 0x30d5；sensor4 = 0x002b。
- **止损**：2–4 天无任一 sensor 的 ID → 优先查 PM8008 的 I2C/使能（先读 chip 寄存器/回读任一 LDO；用 `cam=1` 只读；不要盲写）；**累计 5–7 人日仍读不到任何 ID → 停**，回报 lead（需硬件/固件/PMIC 资料或换路线）。若只有主摄读不到：检查 0x20 地址分支（IMX766/686 两者同址）与 VANA（pm8008_l3）、dvig0（gpio125）、MCLK0。
- **注意**：不要在 C1 动 CSIPHY/CSID，只做 CCI/电源/GPIO/时钟/ID；这样问题可分。`hk_camera.c` 的 PM8008i 代码假设 SE1 gpio4/5 + PM8350C GPIO3，直接照抄会写错引脚。

### C2 — 首帧：前摄 sensor2（CSIPHY4，4-lane D-PHY）（3–6 人日）

- **为什么是前摄**：PDRM00 里它是唯一与 instantnoodle 已证的“4-lane D-PHY（非 0 PHY）”同形的槽位；改 CSIPHY4 基址/时钟即可，不需要新 lane 逻辑。
- **做**：
  1. 在驱动里加 CSIPHY4 基址 0xac72000、IRQ 0x56、csi4 RCG 0x6080/branch 0x6098、csiphy4 branch 0x609c、`csi4phytimer`；复用 instantnoodle 的 CSIPHY 上电与 4-lane D-PHY 寄存器表（`lane_regs_sm8250` 等）与 `csid_rx_cfg0` 的 lane 设置（`lanes-1=3 | lane_assign 0x3210 <<4 | phy 4 <<20`，cphy=0）。
  2. 用 C0 解析出的 sensor2 模组（IMX615 或 IMX616；若 C1 的 ID 定下）init 表 + mode0（或最接近 4-lane D-PHY 的 mode）→ stream on；电源按模组 power 表（VIO L15、VANA L6 2.9、VDIG dvig0 1.1；MCLK2 gpio96；reset gpio76；CCI0 M1 103/104）。
  3. 按 instantnoodle 的 `cam=3 cam_step=…` 流程：上电→sensor init→stream on→CSIPHY4→CSID-lite0 RDI0→IFE-lite0 WM0→SMMU（0x800/0x840）→ring；`cam=4` 抓一帧并 dump/校验；guard page。
  4. 检查 CSIPHY/CSID/IFE 的 packet/error 计数（EOT/SOT、ECC/CRC、FIFO overflow）；读回状态；模拟 1 ms 轮询/中断可先用 IRQ 轮询。
- **判据**：串口出现“sensor2 ID 0x615/0x616、4 lanes D-PHY、CSIPHY4、frame N”等；`cam=4` 抓到完整 RAW10 帧（非零、非全 0xAA；dump 有图样）；EOT/CRC/ECC/FIFO overflow 计数为 0；SMMU 无 fault；正常返回/可重复抓 10 帧。
- **止损**：3–6 天正常；若 7–10 天仍无帧：回查 lane 表（CSIPHY4 是否与 PHY2 使用相同的 lane 寄存器/时序）、settle 计算（`pixel_clock`/lanes 得 link）、mode 选择（是否选到了 C-PHY 模式——IMX615/616 的某些 mode 可能不是 D-PHY）、SMMU 映射、IF E-lite 的 WM 配置。**若前摄仍不通，先停，不进入 C4**。

### C3 — 主摄：3-lane D-PHY（CSIPHY2）（3–7 人日）

- **做**：
  1. 泛化 lane 配置：把“4-lane D-PHY（非 0 PHY）/ 3-trio C-PHY（PHY0）”的硬编码改成一个描述（`lanes`, `cphy`, `lane_assign`, `phy`）→ CSIPHY lane enable/寄存器表、CSID RX_CFG0。3-lane D-PHY 需要自己的 CSIPHY lane 寄存器写法（可参考 Linux `camss-csiphy-3ph-1-0.c` 的 lane enable/组合；或从 Android 的 cam_sensor 配置推导；q14=0、lane_assign=0x210）。
  2. 主摄 sensor0：按 C1 确定的 IMX766 或 IMX686 的模组表；供电 VIO L15、VANA:L3 2.9、custom1:L5 1.8、VAF(可选)、VDIG dvig0 1.1；MCLK0 gpio94；reset gpio90；CCI0 M0（101/102）；CSIPHY2（0xac6e000，IRQ 0x1df）。
  3. 复用 C2 的 CSID-lite0/IFE-lite0/SMMU；`cam_sensor=wide` 或新 `main` 别名；抓帧，验证 3-lane。
- **判据**：`cam=3 cam_sensor=wide` 或 `cam=4` 出主摄 RAW10 帧（W×H 与 C0 的 mode0 一致；如 3-lane 模式 fps/pixel clock 自洽）；错误计数为 0；图像内容正常（朝向按 roll 90）。
- **止损**：3–7 天；若 7–10 天 3-lane 仍不通：先确认是 CSIPHY lane 寄存器还是 CSID lane 配置（用已知能工作的前摄/超广做对照）；若无法解决，**把前摄帧暂时作为 Camera.app 的 back 流**先推进 C4（instantnoodle 早期也把前摄给 back），同时把主摄列回 C3b 继续；若主摄始终不通，向 lead 报告“预览只能前摄/超广”，按降级交付处理。

### C4 — 用户态：Camera.app 预览（5–10 人日）

- **做**：
  1. 移植 instantnoodle 的用户态源码与构建（`libhackios-media.dylib`/`camera_device.c`/`camera_isp.c`/`camera_gpu.c`/`inject_media.c`/`inject_camera.c` 等）到 PDRM00 的 userland 工程；确认使用当前 HakiOS core 的构建/加载方式（`rc.jobs.camera*`）。
  2. `camera_device.c`：sensor 名称、格式、ModuleInfo（D22 `CameraSetup.plist` sensorID 要与 `AVCaptureSession.plist` 对上）；VideoOutputsColorInfo 空字典；`VideoOutputsEnabled` 后发帧；buffer 从图池；`FigCaptureISPProcessingSession` 必须实现。
  3. 确认 `tccd` 在跑；Camera 图标（如需要，复用 HakiOS 的 show_camera_icon/visible tags 方案）。
  4. 先让 `/dev/hk-camera` 服务主摄（或先前摄，作为临时 back）；跑 Camera.app 看预览与日志；录制 `exctrace=1`/`log_launchd=1` 以备崩溃分析。
- **判据**：Camera.app 打开出实时预览，画面随场景动；连续 5–10 分钟不崩 mediaserverd；Photo/Video/Portrait 切换不崩（即使不拍）；串口无 kernel fault；帧率/CPU 记录（CPU 7–15 fps 可接受）。
- **止损**：累计 10–14 人日仍无预览，停在 C4，回到日志找 CMCapture 断点（按 §2.4 清单逐项查）；**若 16.7.16 的 rootfs 与 16.5 差异是根因，考虑是否已有可用的 D22 16.5/16.7 rootfs 方案（向 lead 报告，不要在 C4 内改 rootfs）**。

### C5 — 静态拍照 + 基础画质（5–10 人日；风险高，单独时间盒）

- **做**：
  1. 先试快门 → 看走的是 HEIC 还是 JPEG；如果 HEIC 报 `-12908`/VideoToolbox，按 mtk 文档禁用 HEVC（CameraUI 能力开关/`CAMUserPreferences`）以走 JPEG；或评估软件 HEIC 编码路径。
  2. 若卡在 `BWGNRNode`：按 §2.4 第 7 条补 `MetadataDictionary` 附件（`PortType`、`BracketedCaptureSequenceNumber`、`PreBracketingFrame`、`RequestedExposureBias`、`ProcessSequence`、`SynchronizedStreamsCaptureID`、`ProcessingType` 等），实现 processing session 的 `prepare/process/flush` 与 `OutputHandler`，让 GNR/输出引擎跑起来（或确认 Android 侧不需要 GNR 的简单路径）。
  3. 图像质量：`camera_isp.c` 基本标定（黑电平、LSC、AWB/AE、CCM、gamma）；用 `camtuning.py` 把 PDRM00 的 tuned `.bin` 转 `.isp`（先主摄；front 无 tuned 可先灰世界）；对照相机图/灰卡微调。LSC/AWB 取自 tuned；注意 tuned 的 `cc13` 可能是整机色卡矩阵。
- **判据**：Camera.app 快门后相册里出现可打开的静态照片（HEIC 或 JPEG）；颜色/亮度可接受；连拍 3–5 张稳定；`Photos` 可查看。若只到“JPEG + 基本可看”，即可宣布最小相机交付。
- **止损**：7–10 人日；若仍无法生成可保存的图片，**交付 C4 的“预览 only”**并把阻塞点写清（BWGNR / VideoToolbox / assetsd 等），不要耗成无底洞。

### C6 — 其余传感器与切换（5–12 人日，可拆）

- **超广（sensor1，IMX481，CSIPHY0，D-PHY 4-lane）**：把 PHY0 的 C-PHY 3-trio 路径改为可配 D-PHY 4-lane（`lane_assign 0x3210`）；CCI0 M1（103/104），MCLK1 gpio95，reset gpio78；电源 VIO L15、VANA L4 2.8、VDIG L1 1.05、dvig0? — 看 DTS：sensor1 VDIG 是 pm8008_l1（1.05）不是 dvig0；不要混。对焦先不做。
- **长焦（sensor3，S5K3M5，CSIPHY1，4-trio C-PHY ⚠️）**：C-PHY 4 trios 新代码（现有 `phy_cphy_up` 只 3 trio）；CCI1 M0（105/106），MCLK4 gpio98，reset gpio92；电源 VIO、VANA L7 2.8、VDIG L2 1.05、VAF L5 2.8；actuator2（AF 需另做）。
- **微距（sensor4，OV02B10，CSIPHY3，1-lane D-PHY）**：1-lane D-PHY 新代码（lane enable/CSID 配置 lanes=1, lane_assign=0）；CCI1 M0（与长焦不同地址 0x7a）、MCLK3 gpio97、reset gpio130；电源 VIO、VANA L4 2.8、VDIG 未给（看模组 power 表；可能靠 VIO/VANA 或其它 GPIO）。
- **切换**：用户态按当前 zoom/镜头切换 sensor 与 tuning；Camera.app 的 0.5×/1×/2×/3× 等；SAT 逻辑可以先不做，仅实现手动/自动按焦距选 wide/ultra/tele。**判据**：每个启用传感器能出 RAW 帧并在 `/dev/hk-camera` 路线中出图；镜头切换不崩。**止损**：每个 sensor 2–4 天时间盒；`camera_gpu` 与多流并发暂不做；微距、长焦可延后。若只能做到 3 摄（wide+ultra+front），可接受。
- 说明：sensor4 的 VDIG 在 DTS 没有；若模组 power 表要求 VDIG，可能由 VIO 或未列 GPIO 提供——C6 要重新查模组 power 表与 OPPO 配置，不能凭 DTS 漏项判断它没电。

### C7 — 远期（不计入本期；只在相机成为产品重点时启动）

- 全功能 VFE/IFE 硬件 ISP + 3A/Chromatix（FPN、demosaic、LDCI、GTM、MFNR 等）→ 需要 AppleH10CamIn/H10ISP 私有协议或继续在用户态做更多算法；无 SM8250 iOS16 先例。
- OIS、PDAF、4K/HEVC 硬编码、多摄并发/光变、Portrait 深度等。
- 参考 FuxiCamera（SM8550/iOS27）的架构与 `QcomCameraDarwin`，但所有 Titan 480 寄存器/Chromatix 需另对；工作量 2–6 个月，不建议在没有专门人手与产品需求时启动。

### 4.1 估时汇总与止损总表

| 阶段 | 内容 | 乐观–现实（人日） | 累计 | 止损/放行条件 |
|---|---|---|---|---|
| C0 | 解析模组 + 表 | 1–2 | 1–2 | 解析失败 2 天：缩到只需 ID+power+mode0 再进 C1 |
| C1 | 电源/PM8008/ID ×5 | 2–4 | 3–6（乐观）/ 4–8（现实） | 5–7 天无任何 ID → 停；读不全但主摄成功可继续 |
| C2 | 前摄 4-lane 首帧 | 3–6 | 6–12 / 8–14 | 7–10 天无帧 → 停，不碰 C4 |
| C3 | 主摄 3-lane 首帧 | 3–7 | 9–19 / 12–21 | 7–10 天不通 → 降级前摄预览 + 继续 C3b |
| C4 | Camera.app 预览 | 5–10 | 14–29 / 18–31 | 10–14 天无预览 → 停，列阻塞点 |
| C5 | 拍照 + 基础画质 | 5–10 | 19–39 / 24–41 | 7–10 天 → 交付“预览 only” |
| C6 | 其余 3 摄 + 切换 | 5–12 | — | 每摄 2–4 天时间盒；可降级到 3 摄 |
| C7 | 硬件 ISP/视频/OIS 等 | 月级 | — | 只有专门人手 + 产品要求才启动 |

说明：以上是“有效工作日”估时；实际日历时间要加上 CI 构建、等手机/用户进 TWRP、串口日志分析、失败回滚，通常在 1.5–2×。首次 Camera.app 预览的**现实预期是 5–10 周**而不是 2 周；先做 C1 的成本低（3–5 天）但必须接受 C2–C4 的后续投入才值得启动。

---

## 5. 与 GPU / BT 的优先级建议

依据：`notes/M9-precedents.md`（相机最后；GPU 6–12 周，见 `notes/M7-gpu-plan.md`）、`notes/next-session.md`（当前刚把 WiFi 拉起，GPU/BT 的专门研究（M11/M12）进行中）。相机的比较结论：

| 维度 | 相机（本计划） | GPU（M7/M12） | BT（M11） |
|---|---|---|---|
| 同 SoC 成功先例 | **无**（SM8250 没有；SM8550/iOS27 有但不可直接搬） | 有（HakiOS Adreno / UniXNU AdrenoMetal；A650 需适配） | 有（HakiOS apollo QCA6390；UniXNU QcaBluetooth） |
| 首次可见成果 | Camera.app 预览：乐观 3–6 周，现实 5–10 周；内核帧 2–4 周 | 6–12 周（M7 估）；分阶段 G0–G4，可先 G0 探针 | 预计小于相机；独立、范围小（M11 另估） |
| 全局收益 | 单项功能（相机）；预览流畅还得靠 GPU | 整机 UI/动画/性能；也是 `camera_gpu.c` 的前提 | 蓝牙耳机/手柄/传输等连接功能 |
| 风险 | **最高**：私有 CMCapture 静态拍照未解、PM8008、3-lane/C-PHY、5 摄 | 中高（A650 适配、Metal 私有 ABI；M7 已列） | 中低（先例最接近） |
| 依赖关系 | 依赖用户态启动稳定性；拍照受 HEIC/VideoToolbox/相机权限影响；GPU 可显著提升预览帧率，但 CPU 也能出预览（7–15 fps） | 不依赖相机 | 不依赖相机/GPU |

**建议顺序**：

1. **先做完 WiFi**（当前正在做；M10 已经到扫描/连接阶段，先把可用的网络稳定下来）。
2. **BT 在相机之前**：有同 SoC 先例（HakiOS apollo 的 QCA6390 / UniXNU QcaBluetooth），范围小、独立，不影响其他子系统；应排在相机前（也建议排在 GPU 前或与之并行，取决于 M11 估时与 owner 可用性）。
3. **GPU 在相机之前**：虽然 M7 估计要 6–12 周，但它是全局收益，并且相机预览要用 `camera_gpu.c`（Mesa/freedreno）才能到 30 fps、低发热；没有 GPU 相机仍可 CPU 预览（7–15 fps），所以不是硬阻塞，但把 GPU 放前面能避免“相机做出来了、体验却卡”的尴尬，也能给相机让路（GPU 的 a650 固件/驱动完成后，`camera_gpu.c` 只需适配）。
4. **相机最后**，但**先做 C0（本文件）+ C1 的低成本 go/no-go**可以排在 BT/GPU 之后、或在它们排队时用边角时间跑：
   - C0 已基本完成；
   - C1 只要 2–4 天，且能回答“真机主摄/前摄到底是哪颗”“PM8008 能不能通”这两个决定后续数十天人日的根本问题。**C1 通过 ≠ 要立刻做 C2–C4**；它只是把不确定变成确定，供 lead 决定是否给相机专职 owner 与 2–4 周时间块。
   - **不要**在 GPU/BT 未定、且没有专职 owner 的情况下启动 C2–C6：相机是连续调试的活，不会因“多人轮流看”而快。
5. 若用户明确把“相机可用”当近期硬指标：可把相机 C1–C4 提到 BT 之前，但必须接受它占用一个主 owner 3–6 周以上，并接受 C5 拍照可能失败；同时 GPU 仍应尽快排期。若只做“相机能出预览”的 demo，C0–C4 完成即可交付，但对外话术要写“预览已通、拍照/视频未完成”。
6. **不建议**的次序：先相机后 WiFi/GPU/BT；先 C4 后 C1/C2；或把 C0–C7 全部塞进一个迭代。

---

## 6. 参考与证据索引

### 6.1 本机文件（可直接查）

- 设备树：`hackios-pdrm00/device-report/fdt.dts`
  - cam-sensor0..4：约 L25978–L26380；CCI0/1：L25781/L26057；CSIPHY0..5：L25649–L25770；CSID/VFE：L27069–L27240；CPAS：L26529；SMMU：L26386；PM8008：L27538–L27690；gpio-regulator `camera_dvig0_ldo`：L33078–L33091；pm8008_active/gpio112：L16824–16849；camera-flash0..3：L33036 起。
- ColorOS13 ODM（WSL；需先挂载 `fw-cos13`）：
  - `/odm/etc/camera/CameraHWConfiguration.config`
  - `/odm/etc/camera/camera_engmode.xml`、`camera_unit_config` 等
  - `/odm/lib64/camera/com.qti.sensormodule.*.bin`（7 个）、`com.qti.tuned.*.bin`（6 个 tuned + 可能其它）、`com.qti.sensor.*.so`
- 本研究临时物（`C:\Users\Elysia\AppData\Local\Temp\` 下；WSL `/tmp` 可能丢）：
  - `inst-full.tar.gz`（21,087,261 B）：instantnoodle-xnu 全仓快照；解压后 `/tmp/inst-full/instantnoodle-xnu-main/`（当前还在）。其 `docs/subsystems/input-peripherals.md` 相机章节（约 L121–L229）是最重要的先例说明；`docs/TODO.md` 的 T07；`xnu/files/bsd/dev/instantnoodle_camera.c` 的 boot args/camera 头注释；`tools/camsensor.py`。
  - `instcamsrc/`（相机源码副本）。
  - `camplan/`：`camcc-sm8250.c`、`camcc-sm8250.h`（Linux 时钟驱动）；研究脚本 `probe*.sh`（模组解析/时钟/DTS 提取，可复用，但不要当正式工具）。
  - 注意：`/tmp/hk` 等 WSL 临时目录重启可能丢失；重要源码看 Windows 侧副本或从 GitHub 重新拉。
- 已有笔记：`notes/M9-precedents.md`（相机最后、交叉参考）、`notes/next-session.md`（当前状态、TWRP/CI 流程）、`notes/M7-gpu-plan.md`（GPU 6–12 周）、`notes/M14-sensors-haptic-plan.md`（传感器/触觉，正交）。

### 6.2 公开来源（网页；未在本机独立验证）

- HakiOS core：<https://github.com/oosexgang/hakios-xnu-kernel>（`common` 分支；`docs/features.md`、`docs/camera-x6826b.md`（`mtk` 分支）、`drivers/board/camera.c`、`components/camera/`、`userland/`）。
- instantnoodle-xnu：<https://github.com/Evsio0n/instantnoodle-xnu>；作者功能/状态文：<https://evsio0n.com/posts/oneplus8-ios-feature-status/>；相机章节同仓库 `docs/subsystems/input-peripherals.md`。
- UniXNU/FuxiCamera：<https://github.com/UniXNU/FuxiCamera>（PR #2、#8）；UniXNU-fuxi：<https://github.com/UniXNU/UniXNU-fuxi>；UniXNU docs：<https://github.com/UniXNU/UniXNU>（`docs/devices/alioth.md`、`docs/devices/apollo-ehgemus.md`、`docs/zh/devices/fuxi-kerfand.md`、`docs/devices/sheng-arlong8823.md`）；UniXNU-sheng PR #257：<https://github.com/UniXNU/UniXNU-sheng/pull/257>；UniXNU/QcomCamera：<https://github.com/UniXNU/QcomCamera>。
- iOS 相机栈公开证据：iPhone 11 IORegistry 样本 <https://srd.cx/wp-content/uploads/2022/04/srd-iphone11-ioreg-w0-l-i-sample-001.txt>（`AppleH10CamIn` 节点）；`AppleH10CamIn` 漏洞分析 <https://github.com/b1n4r1b01/n-days/blob/a076dfcbfc0dce8b0bf63a2dc567fa15ff32b275/AppleH10CamIn-OOBw/AppleH10CamIn-OOBw-Writeup.md>（`AppleH10CameraInterface.kext`）；haxi0/iphont `camera_device.c` 注释：<https://git.haxi0.com/haxi0/iphont/src/commit/cfa88ca49e0fffc1b6d59dc010333aa137d345d1/userland/src/camera_device.c>（H10ISP.mediacapture 布局/D22 格式）；OneiOS 硬件文档：<https://github.com/akshaynexus/OneiOS/blob/5c8d538f1271a61dc811ff86ccebe4a6e8e42e1b/docs/hardware.md>。
- UniXNU apollo：<https://github.com/Ehgemus/UniXNU-apollo>；pdx203：<https://github.com/shinyquagsire23/UniXNU-pdx203>；alioth 状态：<https://unixnu.com/devices/alioth>。

### 6.3 可直接抄的代码点（给下一班）

- PM8008i bit-bang + LDO：`hk_camera.c`（HakiOS core / apollo 的 `hakios.camera.c` 同样含）；搜 `PM8008_CHIP`、`pm8008_get`、`pm8008_put`、`MISC_CHIP_ENABLE`、`LDO_BASE`。改：SE2 gpio115/116（PDRM00；OnePlus/红木不同）、gpio112 使能、chip 0x08/regulators 0x09。
- CSIPHY 4-lane D-PHY / 3-trio C-PHY：`instantnoodle_camera.c` 的 `phy_cphy_up()`、`lane_regs_sm8250[]`、CSID `CSID_RX_CFG0` 计算、`csid_rx_cfg0` 写值与 `cam=3/4` 的调用序列。
- camcc RCG/branch：`titan_rcgs` 表（instantnoodle）；加 csi1/csi4/csiphy1/csiphy4/MCLK4 项；偏移见 §1.5。
- boot args & cmdline：instantnoodle 文档/`instantnoodle_camera.c` 头；PDRM00 现有 boot args 在 `notes/next-session.md`；不要改现有 boot 参数（新加 `cam=`、`cam_sensor=` 等）。
- 用户态：`camera_device.c`/`camera_isp.c`/`camera_gpu.c`/`inject_media.c`（instantnoodle）——以它为准；HakiOS core 的 `components/camera` 也保留（redwood 版），必要时对照 `camera-x6826b.md` 的 CMCapture 清单。
- 解析器：`tools/camsensor.py`（V2 408B / V3 196B 逻辑）先看 `symbols()` / `regsetting()` / 功率段；PDRM00 416B 分支需新写。

### 6.4 待办（给接手者）

1. C0 的 416-B 解析器（真实 stream/reg/power 表）——可立即在 WSL 静态做，不需手机。
2. C1 需要一次 `fastboot boot` + 串口窗口（按 `notes/next-session.md` 的 round 脚本流程）——在下一个 TWRP 窗口里带上 `cam=1/2` 内核；**先和 lead 对齐，不要擅自占手机**。
3. 在 C1 成功前，不写 CSIPHY/CSID 的 PDRM00 代码；不启动 C4。
4. 若 C1 发现 PM8008 不可达或主摄 3-lane 无法配置，如实回报，不扩大投入。
