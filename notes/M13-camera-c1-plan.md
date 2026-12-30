# M13-C1 · 相机 C1（只读识别模组/传感器 ID，不点亮）：可执行落地方案与首个实现设计

> 状态：前瞻研究 + 实现蓝图。**未写任何源码，未上机，未 commit**；本任务只新增本文件。
> 适用：OPPO Reno5 Pro+ PDRM00（SM8250 / kona，5 槽位），iOS 16.5、`fastboot boot` + TWRP、append-only 补丁。
> 证据标记：✅ = 本机 DTS/源码直接证据；🟡 = 同 SoC 先例或上游代码互证（强推断）；❓ = 必须上机/再核。
> 行号依据：`device-report/fdt.dts`（35535 行；与 WSL 里那份 fdt.dts 行号一致，已抽检 cam-sensor0/2、cci、pm8008@8、camera_dvig0_ldo、pm8008_active）。WSL 源树行号按 `/root/work/w3/xnu` 当前已应用 0188–0190 的树。
> 相关：`notes/M13-camera-plan.md`（总计划，C1 在 §4 L413；风险 §3.4 L382；可抄代码点 §6.3 L546）、`notes/next-session.md` 顶部“最新（12-30 19:45）”。

---

## 0. 结论（TL;DR）

1. **C1 值得现在开工，但分两段**：
   - **C1a（不需要新授权）**：新驱动 `sweetcam=1` 只读寄存器 + `sweetcam=2` 只读探测（读 PM8008 REVID/LDO 状态；不改 PMIC、不上电）。用于验 bit-bang 路径、摸清上电前状态。**这一段可以立即开实现子代理。**
   - **C1b（需要用户新授权）**：`sweetcam=3 sweetcam_pmic=1` 才真正给相机上电/解复位/读 ID。**只有 GPIO6 0x41 的旧授权不够**；需要 PM8008 写入（`0x08:0x0950` 芯片使能 + `0x09:0x4000..0x46ff` 的 LDO 配置）与 RPMh 新投票（`ldoa15` 1.8 V，失败兜底再加 `ldoc5`/`ldoc9` 2.8 V）。授权原文见 §1.6 / §5.1。
   - **前置依赖**：`0191`（io_map 16 MB，修 m7c11 的 8 MB `io_submap` panic）必须先 CI 成功并上机确认不 panic，C1 才能合并/上机。C1 自身新增映射约 2.07 MB（NORTH 1 MB + SOUTH 1 MB + camcc 64 KB + GCC 一页）。
2. **方案**：单文件 `bsd/dev/sweet_cam.c`（约 750–950 行），**TLMM bit-bang I2C**（照 `sweet_haptic.c` / `sweet_speaker.c` 的 H1 结构；时序抄 instantnoodle `instantnoodle_i2c.c`，已在本机读到手），**不移植 CCI 控制器**。五个传感器共用 `gpio101–108` 四对线；PM8008 走独立的 `gpio115/116`（原 `qup2` I2C）；`gpio112` 拉高 PM8008 EN，`gpio125` 给槽 0/2 的 DVIG 1.1 V。读 ID 用 `read_chip_id` 的两字节寄存器地址读法（OV02B10 例外，做多组合探测）。
3. **实测顺序**：先 **sensor2（前摄，IMX615）**——它是 C2 “前摄首帧”的入口，且在 PDRM00 最容易先通；然后 sensor0（主摄 IMX766）→ sensor1（超广 IMX481）→ sensor3（长焦 S5K3M5）→ sensor4（微距 OV02B10）。
4. **两个已知不确定点（设计里已吸收，不阻塞开工）**：
   - **sensor2 的 CCI 组**：节点挂在 `cci@ac50000`（CCI1）下，但自身属性 `cci-device=<0>`、`cci-master=<1>`，与同父节点下 sensor3/4 的 `cci-device=<1>` 矛盾——按“自身属性”是 CCI0 M1（gpio103/104），按“父节点”是 CCI1 M1（gpio107/108）。**两者都探**（`sweetcam_scan=1`，默认）。
   - **ID 寄存器宽度/字节序**：IMX615 的模组表是 `addr_bytes=2, data_bytes=1`（同型 IMX 通常回 0x0615 两字节），OV02B10 是 `0x0302` 配 `0x002b`；实现里每个 ID 探针同时尝试 2 字节地址/1 或 2 字节数据，**原始字节全打印**，按“命中任一合理组合即 PASS，否则打印 raw 供分析”。
5. **最大风险**：① PMIC 授权（排期/红线）；② PM8008 供电时序/rail 映射（想当然的 EN 或 LDO 号不对 → 全线 NACK）；③ TLMM tile/引脚号写错（会误动别的引脚——本方案逐引脚双人核对 + `look` 先读）。不是技术不可行，是“上电三件套”必须一次对。
6. **工作量**：2–4 人日（与 M13 §4 C1 一致）：实现+自检 1–1.5 天、构建/CI 0.5 天、真机 0.5–1.5 天。**建议：GO（先 C1a，实现子代理可立刻开；C1b 等授权+0191 验证后上机）。**

---

## 1. 硬件拓扑（PDRM00，事实与待核）

### 1.1 五槽位总表（DTS + C0 模组表反解）

| 槽 | 角色（M13） | 模组（C0 反解） | 传感器 | DTS 节点 | 7-bit 地址 | DTS 供电（sensor 属性） | reset gpio | MCLK gpio | CCI 组（按自身属性） | CSIPHY |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 | 主摄（后置广角） | `sunny_imx766`（备选 `sunny_imx686`） | IMX766（备 686） | cam-sensor0 L25978–26018 | **0x10** | VIO l15 / VANA **l3** 2.9 V / CUSTOM1 **l5** 1.8 V / VAF ldoc9 / VDIG DVIG0 1.1 V | **90**（SOUTH，CAM_RESET0） | **94**（MCLK0） | bus0（101/102） | 2 |
| 1 | 超广角 | `ofilm_imx481` | IMX481 | cam-sensor1 L26019–26054 | **0x1a** | VIO l15 / VANA **l4** 2.8 V / VDIG **l1** 1.05 V | **78**（NORTH，CAM_RESET1） | **95**（MCLK1） | bus1（103/104） | 0 |
| 2 | 前摄 | `qtech_imx615`（备选 `qtech_imx616`） | IMX615（备 616） | cam-sensor2 L26269–26304 | **0x10** | VIO l15 / VANA **l6** 2.9 V / VDIG DVIG0 1.1 V | **76**（SOUTH，CAM_RESET2） | **96**（MCLK2） | **bus1 或 bus3**（见 §1.2） | 4 |
| 3 | 长焦 | `qtech_s5k3m5` | S5K3M5 | cam-sensor3 L26306–26343 | **0x2d** | VIO l15 / VANA **l7** 2.8 V / VDIG **l2** 1.05 V / VAF ldoc5 | **92**（NORTH，CAM_RESET3） | **98**（MCLK4） | bus2（105/106） | 1 |
| 4 | 微距 | `shine_ov02b`（OV02B10） | OV02B10 | cam-sensor4 L26345–26379 | **0x3d** | VIO l15 / VANA **l4** 2.8 V | **130**（SOUTH，CAM_RESET5） | **97**（MCLK3） | bus2（105/106） | 3 |

说明：
- 节点均 `qcom,cam-sensor`；供电属性名 `cam_vio-supply` / `cam_vana-supply` / `cam_vdig-supply` / `cam_vaf-supply` / `cam_vcustom1-supply`。✅
- `gpios` 顺序已逐槽核对（L26005/26042/26291/26330/26366）：**index 0 = CAMIF_MCLKx，index 1 = CAM_RESETx**，与 `gpio-req-tbl-label` 一致；`gpio-reset = <1>` 指定下标 1 为 reset。**低 = 复位，高 = 运行**（与 instantnoodle 的用法一致；🟡 需在 look 模式读 IO 验证初始电平）。DTS 里 reset 引脚 flag 均为 0（无 `GPIO_ACTIVE_HIGH`），**按“高=解复位”**处理；若上机发现极性反，改 `reset_high` 极性开关即可（见 §2.3 常量）。
- 每个槽的模组名还带 `alt`（IMX766→IMX686、IMX615→IMX616）；驱动必须接受备选 ID，避免 PDRM00 实机混料时误报。
- MCLK 编号：DTS 里 slot 的 clock 引用是 camcc 的 MCLK0/1/2/4/3（clock id 0x49/0x4b/0x4d/0x51/0x4f），与 gpio94/95/96/98/97 一一对应（✅ DTS clocks；🟡 寄存器偏移见 §1.4）。

### 1.2 CCI 控制器与总线组（有 1 处必须上机裁决）

DTS 里有两个 CCI 控制器节点（`device-report/fdt.dts`）：

- `qcom,cci@ac4f000`（L25781–26055）：`cell-index = <0>`，reg `0xac4f000`；`gpios = <101 102 103 104>`（DATA0/CLK0/DATA1/CLK1）；下面挂 **cam-sensor0、cam-sensor1**。
- `qcom,cci@ac50000`（L26057–26380）：`cell-index = <1>`，reg `0xac50000`；`gpios = <105 106 107 108>`（DATA2/CLK2/DATA3/CLK3）；下面挂 **cam-sensor2、cam-sensor3、cam-sensor4**（另 actuator2、eeprom2/3/4 也在这段）。

各 sensor 的 `qcom,cci-master` / `qcom,cci-device` 属性：
| sensor | cci-master | cci-device（显式） | 节点父 CCI | 物理总线**最可能** |
|---|---|---|---|---|
| cam-sensor0 | 0 | 未写（默认 0） | CCI0 | **bus0 = 101/102** |
| cam-sensor1 | 1 | 未写（默认 0） | CCI0 | **bus1 = 103/104** |
| cam-sensor2 | 1 | **0** | **CCI1** | 自身属性 → **bus1（103/104）**；父节点/同组 eeprom2 用 `cci-device=0,master=1` → **bus3（107/108）**。**两者都探** |
| cam-sensor3 | 0 | 1 | CCI1 | **bus2 = 105/106** |
| cam-sensor4 | 0 | 1 | CCI1 | **bus2 = 105/106** |

- 结论：bus0/1/2 的映射比较确定；**只有 sensor2 有歧义**。默认 `sweetcam_scan=1`：先按“自身属性”的 bus 读，NACK 再依次扫全部 4 组（bus0..3）。`sweetcam_bus=N` 可强制。
- 旁证：sensor3/4 的 cci-device=1 说明 `cci-device` 就是 CCI 控制器编号，那么 sensor2 的 `cci-device=0` 把它指向 CCI0；但节点却被放在 CCI1 下，且同组的 eeprom2 是 `cci-device=0,master=1`。**这是 DTS 自身矛盾，只能上机裁决**，不要试图靠推理定死。✅ 属性原文；❓ 实际总线。
- **不需要 CCI 控制器本身**：C1 用 TLMM bit-bang 直接驱动 CCI 的 SDA/SCL 引脚（把对应 pinmux 从 `cci_i2c` 切到 `gpio`）。CCI 控制器寄存器/时钟（`cam_cc_cci_0_clk` 等）全部不碰。见 §3.3。

### 1.3 供电 rails 与 PM8008（全部 DTS 核实）

**7-bit I2C 地址**：PM8008 主地址 `0x08`（`pm8008@8`，L27538；chip@900 L27553、revid@100 L27566）；LDO 块地址 `0x09`（`pm8008@9`，L27592）。I2C 引脚 `gpio115`(SDA)/`gpio116`(SCL)（`i2c@988000` L27520→`qupv3_se2_i2c_active` L15125–15141，功能 qup2）。使能脚 `gpio112`（`pm8008_active` L16839–16853：gpio、pull-up、output-high、2 mA）✅。

DTS phandle → rail 映射（逐一核对过）：

| rail | 来源 / 类型 | 设定 | 用在 |
|---|---|---|---|
| `pm8150_l15`（phandle `0x9b`） | RPMh **ldoa15**，固定 1.8 V（L6042–6057，init 1.8 V） | 1.8 V | **所有 sensor 的 cam_vio** |
| `pm8008_l1`（`0x59b`） | PM8008 LDO1，0x100590 = 1.05 V | 1.05 V | sensor1 VDIG |
| `pm8008_l2`（`0x59c`） | PM8008 LDO2，1.05 V | 1.05 V | sensor3 VDIG |
| `pm8008_l3`（`0x59d`） | PM8008 LDO3，0x2c4020 = 2.9 V | 2.9 V | sensor0 VANA |
| `pm8008_l4`（`0x59e`） | PM8008 LDO4，0x2ab980 = 2.8 V | 2.8 V | sensor1 VANA、sensor4 VANA（共享） |
| `pm8008_l5`（`0x59f`） | PM8008 LDO5，0x1b7740 = 1.8 V | 1.8 V | sensor0 CUSTOM1 |
| `pm8008_l6`（`0x5a0`） | PM8008 LDO6，1.5–2.9 V；**DTS 写成 `@4400` 是笔误**（reg `"E"`，应是 0x4500） | 请求 2.9 V | sensor2 VANA |
| `pm8008_l7`（`0x5a1`） | PM8008 LDO7，1.5–2.8 V；**DTS 也写成 `@4400`**（reg `"F"`，应是 0x4600） | 请求 2.8 V | sensor3 VANA |
| `camera_dvig0_ldo`（`0x64d`） | `gpio-regulator@0`，fixed 1.1 V（0x10c8e0），active-high，**gpio125**，ramp 0x87=135 µs；pinctrl `cam_sensor_vana1_default` L14554（gpio125/function gpio/pull none/2 mA） | 1.1 V | sensor0 VDIG、sensor2 VDIG |
| `pm8150a_l5`（`0x377`） | RPMh **ldoc5**，1.8–2.8 V（L6281–6296，init 1.8 V） | 2.8 V | sensor3 VAF（**ID 阶段可先不开**） |
| `pm8150a_l9`（`0x37a`） | RPMh **ldoc9**，2.704–2.958 V（L6350–6365，init 2.704 V） | 2.8 V | sensor0 VAF（**ID 阶段可先不开**） |

**PM8008 寄存器模型**（抄 redwood `hk_camera.c`，L630–640/689–694/715–790/1313–1384；redwood = 同 SM8250 的 OnePlus 8T，先例）：
- `PM8008_CHIP_ADDR = 0x08`；`PM8008_LDO_ADDR = 0x09`。
- `REVID`：`0x0100`（`0x08`，4 字节）。
- `MISC_CHIP_ENABLE`：`0x0950`（`0x08`），bit0 = chip enable；读-改-写 `|= 1`。
- LDO n（1..7）基址 `0x4000 + 0x100*(n-1)`：`0x40` VSET_LB（mV 低字节）、`0x41` VSET_UB（高字节）、`0x45` MODE_CTL1（低 3 位 = 7 表示 normal）、`0x46` ENABLE（bit7 = on）、`0x08` STATUS1（bit7 = ready，bit5 = OCP，bit1:0 = mode）。
- 写：`0x09` 下 **仅** 白名单 `LDO_BASE(n)+{0x40,0x41,0x45,0x46}`；`0x08` 下仅 `0x0950`。写后回读校验。I2C 传输：2 字节大端寄存器地址（写：`[addr>>8, addr&0xff, data...]`；读：先写 2 字节地址，repeated-start，再读 n 字节）。重试 4 次、间隔 1 ms（redwood 遇到过上电瞬间 NACK）。
- `ldo_on(n, mv)`：先读 ENABLE 与 MODE；**已 on 就不碰**（幂等，省写、评审批次最小）；否则写 VSET_LB/UB、MODE_CTL1、ENABLE|=0x80，轮询 STATUS1 bit7（超时约 20 ms 量级：redwood 用 `20 + mv*1000/38400 + 1` µs/次、最多 10 次；status==0xff 重试；OCP bit5 置位等 2 ms 再读）。
- 下电：`ENABLE &= ~0x80`，回读。
- `chip_enable`：读 REVID；读 `MISC_CHIP_ENABLE`，若 bit0==0 则写 `|1`；再读回确认。
- redwood 还通过 PM8350C GPIO3 的 pinctrl 释放 PM8008 复位——**PDRM00 不用**（这里 EN 是 TLMM gpio112）。
- ⚠️ PM8008 LDO6/7 的 DTS 地址笔误，**代码里不要用 DTS 的 `@4400`**；按 `0x4000+0x100*(n-1)` 与 `reg="E"/"F"` 走。

**C1 每槽“最小上电集合”**（不带 VAF；VAF 只在 T2 兜底）：
| 槽 | PM8008 LDO（写） | TLMM gpio 高 | RPMh |
|---|---|---|---|
| 0 | l3 2.9 V、l5 1.8 V | gpio125 1.1 V | ldoa15 1.8 V（VIO） |
| 1 | l4 2.8 V、l1 1.05 V | — | ldoa15 |
| 2 | l6 2.9 V | gpio125 1.1 V | ldoa15 |
| 3 | l7 2.8 V、l2 1.05 V | — | ldoa15 |
| 4 | l4 2.8 V | — | ldoa15 |
- 加 `gpio112` 拉高使能 PM8008（全部槽共享，进入扫描前一次）。
- 其余都不需要：**不碰** CSIPHY、CSID、VFE、CPAS、SMMU/ISP、IFE、CCI 控制器时钟、camcc 其它 GDSC；不配 CSI lane；不产帧——这就是“不点亮”。
- 每槽收尾：reset 拉低 → 关本槽 PM8008 LDO（只关我们开的、且非共享到后续槽的；实现简单起见每槽全关，重开也只是一次 I2C 写）→ DVIG gpio125 低 → 关 MCLK branch/RCG → 引脚 CFG 还原成进入前的值。全部槽结束：关 PM8008 EN？**保留 boot 原状**（若进入前 EN 是低，我们拉高过，收尾恢复低；若是高，保持高）。ldoa15 的 RPMh 投票**没有释放 API**（`sweet_rpmh_vreg_enable` 只 enable），若投了就保持开启（写入 `SWEET CAM:` 日志明示，BT 的 `smpa6` 等也是同样先例）。因此推荐自动阶梯：**先不投 ldoa15**，失败才投（见 §2.2）。

### 1.4 时钟（camcc / GCC），寄存器偏移已与上游互证

- GCC：`GCC_PHYS=0x100000`，`GCC_CAMERA_AHB_CBCR=0xb008`（map 0x1000 @ `0x10b000`；bit0 enable，bit31 = 0 表示 on）。🟡（instantnoodle 对 SM8250 的写法）
- camcc：`CAMCC_PHYS=0xad00000`，size 0x10000。
  - `CAM_CC_GDSC_CBCR = 0xc16c`；`TITAN_TOP_GDSCR = 0xc144`；`TITAN_TOP_GDSC_CFG = 0xc148`（bit16 = up complete）。
  - MCLK RCG（`cmd_rcgr`）偏移：**MCLK0 0x5000、MCLK1 0x501c、MCLK2 0x5038、MCLK3 0x5054、MCLK4 0x5070**（✅ 上游 `drivers/clk/qcom/camcc-sm8250.c` 的 `cam_cc_mclkN_clk_src` 逐个对过：0x5000/0x501c/0x5038/0x5054/0x5070）。
  - MCLK branch CBCR：`0x5018 / 0x5034 / 0x5050 / 0x506c / 0x5088`（规律 +0x1c；instantnoodle 用过 MCLK3=0x5054/0x506c；MCLK0/1/2 按同 stride；MCLK4=0x5070/0x5088 为 🟡，上机 `look` 读回验证）。
  - 频率：全部 19.2 MHz（camcc RCG 源 `bi_tcxo`；模组表 `clock-rates` = 0x124f800 = 19.2 MHz；instantnoodle 的 `mclk_up(19200)` 同款）。
- 上电顺序（照 instantnoodle；SM8250 同 SoC）：`camera_ahb_up()` → `gdsc_up()` → `mclk_up(slot)` → 供 rail → 释放 reset。任一环失败就打印并跳过该槽，**绝不在时钟没起来时硬解复位**。
  - `camera_ahb_up`：读 `GCC 0x10b008`；若 bit31=1（off）或 bit0=0，置 bit0，轮询 bit31==0（超时上限 500 µs 量级）。
  - `gdsc_up`：读 camcc 0xc16c；若 bit31=1（off）→ 置 bit0，轮询 bit31==0；读 0xc144；若 bit0(collapse)=1 或 bit31=0（未 on）→ 清 bit0，轮询 0xc148 bit16==1。
  - `mclk_up`：记录原 CFG/CBCR/MND。若 CBCR bit0==1 且 bit31==0：**已有人开着**——C1 记录日志“pre-on (bootloader?), reuse as-is”并直接用，不动它；否则记 `found`，先确认 branch off（CBCR bit0=0），写 RCG `CFG = (found_cfg & ~0x371f) | 1`（source=0 晶振、div=1，无 M/N），写 `CMD_UPDATE |= 1` 等 bit0 自清；写 `CBCR |= 1` 等 bit31==0。然后把 MCLK 引脚 pinmux 切到 cam_mclk（mux=1）+ 2 mA。
  - `mclk_off`：按记录值还原 RCG（写回 cfg + CMD_UPDATE）与 CBCR；MCLK 引脚 CFG 还原；若来时 pre-on 则不动。
  - `gdsc/ahb` 下电：C1 不必关（保持 on 到下次 boot；instantnoodle 也不还原 GDSC/GCC）；但 RCG/branch 要还原。
- 这些写入都在 `sweetcam=3` 且 `sweetcam_pmic=1` 时才发生；`sweetcam=1` 只读。

### 1.5 TLMM：引脚 → tile → 物理地址（C1 要动的全部引脚）

`pinctrl-sm8250.c` 的 tiles：west `0x0f100000`、south `0x0f500000`、north `0x0f900000`；每 pin 0x1000 字节（CFG @ +0，IO @ +4）；每 tile 映射 1 MB（0x100000）即可覆盖 0..255。instantnoodle 的 `instantnoodle.h` 确认 `INSTANTNOODLE_TLMM_WEST/SOUTH/NORTH = 0x0f100000/0x0f500000/0x0f900000`（WSL 全仓 tar 里也核对过）。✅ 上游 pinctrl + 先例双证。

| pin | 用途 | tile | 物理地址 | 备注 |
|---|---|---|---|---|
| 76 | reset sensor2 | SOUTH | `0x0f54c000` | CAM_RESET2 |
| 78 | reset sensor1 | NORTH | `0x0f94e000` | CAM_RESET1 |
| 90 | reset sensor0 | SOUTH | `0x0f55a000` | CAM_RESET0 |
| 92 | reset sensor3 | NORTH | `0x0f95c000` | CAM_RESET3 |
| 130 | reset sensor4 | SOUTH | `0x0f582000` | CAM_RESET5 |
| 94 | MCLK0（s0） | NORTH | `0x0f95e000` | 功能 `cam_mclk` = 1 |
| 95 | MCLK1（s1） | NORTH | `0x0f95f000` | 功能 `cam_mclk` = 1 |
| 96 | MCLK2（s2） | NORTH | `0x0f960000` | 功能 `cam_mclk` = 1 |
| 97 | MCLK3（s4） | NORTH | `0x0f961000` | 功能 `cam_mclk` = 1 |
| 98 | MCLK4（s3） | NORTH | `0x0f962000` | 功能 `cam_mclk` = 1 |
| 101/102 | CCI0 M0 数据/时钟 | NORTH | `0x0f965000` / `0x0f966000` | bit-bang 用 gpio(0)，不改 mux=1 |
| 103/104 | CCI0 M1 | NORTH | `0x0f967000` / `0x0f968000` | 同上 |
| 105/106 | CCI1 M0 | NORTH | `0x0f969000` / `0x0f96a000` | 同上 |
| 107/108 | CCI1 M1 | NORTH | `0x0f96b000` / `0x0f96c000` | 同上 |
| 112 | PM8008 EN | NORTH | `0x0f970000` | gpio 输出高（原 pm8008_active：gpio/pull-up/output-high/2 mA） |
| 115/116 | PM8008 SDA/SCL | NORTH | `0x0f973000` / `0x0f974000` | bit-bang gpio；原 qup2 |
| 125 | DVIG0 EN（1.1 V） | SOUTH | `0x0f57d000` | gpio 输出高（原 cam_sensor_vana1_default） |

- 引脚 → tile 映射来源：`pinctrl-sm8250.c` 的 `sm8250_pinctrl_groups` + `sm8250_pinctrl_functions` 解析（`PIN(76, SOUTH)` 等）；功能表确认：94–98 的 function 数组 `[1]=cam_mclk`；101–108 `[1]=cci_i2c`；115/116 `[1]=qup2`；112 `[1]=cci_timer3, [2]=cci_async`；gpio 统一为 0。**west 一个都不用。** ✅
- TLMM 字段（本机 sweet_haptic/instantnoodle 双证；上机 look 复核）：CFG[1:0] pull（0 none、1 down、2 keeper、3 up）；[5:2] function；[8:6] drive（(mA/2)-1，2 mA = 0、8 mA = 3）；[9] output enable；IO[0] = 输入电平（pad），IO[1] = 输出值（写 2 = 高，0 = 低）。有现成 `sweet_haptic.c` 的 `pinmux`/`gpio` 小函数与常量（`0x0f500000` 等）可照抄成 `sweet_cam.c` 自己的静态函数。
- **冲突核对**：当前 w3/xnu 里已知占用 TLMM 的 sweet 驱动：haptic 47/60/61/72；speaker 44/45；bt 16–19/21/124；wifi 20/79/80/81。与相机 76/78/90/92/94–98/101–108/112/115/116/125/130 **无重叠**。bootloader 可能预配过 101–108（cci_i2c）或 112/115/116（qup2），`look` 会打印进入前 CFG/IO，退出还原。still：**写 CFG 前必须核对 pin 号与 tile**（§4 风险 R5）。
- 写时序注意：切 reset 输出时**先写 IO 值再开 OE**（避免毛刺）；切外设功能（MCLK）时先 `CFG = (cfg & ~0x3ff) | (1<<2) | (2mA)`（OE=0，输入态）；bit-bang 用开漏式：拉低 = 输出 0（`IO=0; CFG=gpio,out,2mA`），放开 = 输入+上拉（`CFG=gpio,in,pull-up`），读 SDA/SCL 用 IO bit0。

### 1.6 C1 的 PMIC 授权边界（重要，写给用户/主代理）

| 操作 | 对象 | 现状 | 说明 |
|---|---|---|---|
| 读 PM8008 REVID / LDO ENABLE / STATUS / MODE、读 TLMM/camcc/GCC | PMIC/SoC 读 | ✅ 允许 | 红线允许“PMIC 只读”；`look`/`probe` 只做这个 |
| **写** PM8008 `0x08:0x0950`（MISC_CHIP_ENABLE bit0） | PMIC I2C 写 | ❌ **未授权，需申请** | 芯片使能；可能 boot 已为 1，先读后写 |
| **写** PM8008 `0x09:0x40xx..0x46ff`（LDO1..7 的 0x40/0x41/0x45/0x46） | PMIC I2C 写 | ❌ **未授权，需申请** | 上电/下电与电压设置；写后回读 |
| **RPMh ACTIVE 投票** `ldoa15=1800 mV`（VIO），失败兜底 `ldoc5=2800`、`ldoc9=2800` | PMIC 调节器（经 RPMh） | ❌ **未授权，需申请（首次用于相机）** | 既有 BT/touch 有 RPMh 投票先例（smpa6 等），但 ldoa15/ldoc5/ldoc9 是相机首次；需明确列入授权 |
| SoC TLMM：gpio112/125 拉高、reset/MCLK/CCI 引脚 pinmux | SoC 引脚（非 PMIC 寄存器） | 不触犯“PMIC 写”红线，但会真实上电/解复位 | 仍建议在授权申请里一并列明 |
| PMIC GPIO6 `0x41`（D2 VIN） | SPMI 写 | ✅ 此前已授权（0183/0184/0185） | **与本任务无关，不能当 C1 授权用** |

**结论**：C1b 必须有新的明确授权；只拿 GPIO6 0x41 的旧授权不够。授权请求写法见 §5.1。若用户不批 PMIC 写：C1 只能停在 `sweetcam=1/2`（读状态），**不能读 ID**（没有 rail/reset 时 sensor 不 ACK；除非 bootloader 恰好已给某槽上电——`probe`（mode 2）可验证这个“万一”）。

---

## 2. 实现设计：`bsd/dev/sweet_cam.c`（首个实现）

### 2.1 文件、接入点、补丁

- 新文件：`bsd/dev/sweet_cam.c`（单文件；约 750–950 行；不拆文件——C1 体量小，和 `sweet_haptic.c` 一样单文件最省补丁面）。
- 接入（append-only，新补丁 **0192**，在 0191 之后；**不 commit，交主代理/CI**）：
  1. `bsd/conf/files`（+1 行）：在 `sweet_haptic.c standard` 之后加 `sweet_cam.c standard`；
  2. `bsd/dev/sweet_ufs.c`（+2 行）：在 `extern void sweet_haptic_init(void);` 附近加 `extern void sweet_cam_init(void);`；在 `sweet_haptic_init();` 之后加 `sweet_cam_init();`（位置见 W1/H1 先例：`sweet_bt_init()`、`sweet_haptic_init()` 一带；当前 0190 后 `sweet_ufs.c` 里已有 `sweet_haptic_init()` 调用，行号以当前树为准）；
  3. 可选：`xnu/patches/0192-sweet-cam-c1.patch`（由实现子代理生成 `git diff`，纯新增文件 + 上述 3 行改动）。
- 不依赖其他新文件；不动 `sweet_ufs.c` 以外任何现有代码；不动 fdt。
- 编译自检：clang `-fsyntax-only` 对 `sweet_cam.c` / `sweet_ufs.c` 0 error 0 warning（H1 先例可用 WSL 里 clang 18.1.3）；再 `patch -p1 --forward` / `git apply --check`。完整链接/上机由主代理走 CI + 用户。

### 2.2 boot-arg（仿 H1：不带参数=零副作用；分档可测）

| boot-arg | 默认 | 作用 |
|---|---|---|
| `sweetcam` | `0` | `0`：完全不执行（不打印、不映射、不动任何寄存器）；`1`：**look**——纯只读 MMIO dump（22 个引脚 CFG/IO + camcc/GCC 相关寄存器 + 当前 `sweetcam_pmic` 门状态），**不发 I2C、不写任何寄存器**；`2`：**probe**——bit-bang 只读探测（读 PM8008 REVID/LDO 状态；尝试读各槽 ID 的当前状态，**不写 PMIC、不开时钟、不动 reset**）；`3`：**C1 ID run**——必须 `sweetcam_pmic=1`，否则拒绝并打印原因 |
| `sweetcam_pmic` | `0` | 显式授权闸门。`1` = 用户已授权 §1.6 白名单的 PM8008 写 + RPMh 投票 + 引脚上电动作；`0` 时 `sweetcam=3` 直接 `SWEET CAM: refused: sweetcam=3 needs sweetcam_pmic=1 (PMIC/PM8008 writes not authorized); run sweetcam=1/2 for read-only` |
| `sweetcam_slot` | `-1` | `0..4` 只测该槽；`-1` = 全部（顺序 2,0,1,3,4） |
| `sweetcam_bus` | `-1` | `0..3` 强制 CCI 总线组（调试）；`-1` 按表 |
| `sweetcam_scan` | `1` | `1`：计划总线 NACK 后扫其余 3 组；`0`：只探计划总线 |
| `sweetcam_rpmh` | `1` | `0`：永不投票；`1`：**auto**（T0 不投 → 失败后投 ldoa15 重试 → 再失败投 ldoc5/ldoc9 重试）；`2`：一开始就投 ldoa15（+VAF） |
| `sweetcam_delay` | `20` | reset 释放后等 ms（再读 ID；sensor boot 时间一般 ≤10 ms，留余量） |
| `sweetcam_nopd` | `0` | `1`：测完不关 MCLK/不拉低 reset/不下电（仅调试、有人看着）；默认 0 一定收尾 |
| `sweetcam_noi2c` | `0` | `1`：look 模式下连 probe 的 I2C 都跳过（纯寄存器）；默认 look 本来就不碰 I2C，保留给对照 |

解析：照 `sweet_haptic.c` 的 `getenv`/`PE_parse_boot_argn` 先例（`sweetcam=...` 字符串或整数；看 H1 实现里 `sweetht`/`sweethtdelay` 的解析方式直接复用）。
日志前缀统一 **`SWEET CAM:`**（`printf`；首行 `SWEET CAM: mode=%d ...`；错误 `SWEET CAM: ERROR ...`；成功 `SWEET CAM: slot N PASS ...`；汇总 `SWEET CAM: DONE pass=5/5 fail=0`）。
**关闭（=0）时一行日志都不打**（仿 `sweetht`/`sweetbt` 约束）。

### 2.3 代码结构（建议顺序）

```
sweet_cam.c
├─ 常量：TLMM tiles、camcc/GCC 寄存器、PM8008 地址/寄存器/白名单、引脚表、槽位表、ID 探针表
├─ 小工具：rd32/wr32、tlmm_cfg(pin)、pin_save/restore（每引脚 {cfg,io} + 是否碰过）
├─ TLMM：pin_gpio_out(pin, level, pull, ma)、pin_input(pin, pull)、pin_func(pin, fn, pull, ma)、pin_read(pin)
├─ bit-bang I2C：i2c_start/stop/restart、tx_byte（返回 NACK）、rx_byte、read_at(addr, reg, reg_bytes, buf, n)、write_at
│                 （时钟由 line() 控制：低=输出0；高=输入+上拉；scl_high 轮询 25 ms，超时 ETIMEDOUT；延时 delay(4)≈100 kHz）
├─ PM8008：pm8008_read/write（2 字节地址；重试 4×1 ms）、chip_enable()、ldo_on(n,mv)、ldo_off(n)、dump_status()
├─ 时钟：cam_ahb_up()、gdsc_up()、mclk_up(slot)/mclk_off(slot)（表：rcg/cbcr/pin）
├─ 电源：slot_power_on(slot, tier) / slot_power_off(slot)（幂等；记下本次开了哪些 LDO/gpio）
├─ 扫描：slot_read_id(slot, bus, &raw...)（按 ID 探针表逐组合读，返回 PASS/FAIL + 命中探针/原始字节）
├─ 主流程：sweet_cam_init() → 解析 boot-arg → mode 1/2/3 → 打印汇总
└─ 收尾：sweet_cam_teardown()（还原引脚 CFG、MCLK、reset 低、关本次开的 rails；`nopd` 除外）
```

#### 2.3.1 引脚表（实现直接照抄）

```c
struct camera_slot {
    const char *name;           /* "main" "ultrawide" "front" "tele" "macro" */
    const char *module;         /* C0 模组名（日志用） */
    uint8_t addr;               /* 7-bit I2C 地址 */
    uint8_t bus_primary;        /* 0..3 */
    uint8_t mclk_idx;           /* 0..4 → rcg/cbcr/pin 表 */
    uint16_t reset_pin;         /* TLMM pin */
    uint8_t ldos[4];            /* PM8008 LDO 号：VANA、VDIG(0=无)、CUSTOM1、… */
    uint16_t ldo_mv[4];
    uint8_t need_dvig;          /* 1=拉 gpio125（DVIG0 1.1V） */
    uint8_t phy;                /* CSIPHY 号，仅日志 */
};
/* 引脚：tile 由 pin→tile 函数给（本表只列 pin；tile 表见 §1.5；务必断言 pin 在已知表内，未知 pin 拒绝写） */
```

槽表（`sweetcam_slot=0..4`）：
| slot | name | addr | bus | mclk pin | reset pin | PM8008 LDO（VANA/VDIG/CUSTOM1） | DVIG |
|---|---|---|---|---|---|---|---|
| 0 | main | 0x10 | 0 | 94 | 90 | l3 2900 / — / l5 1800 | 是 |
| 1 | ultrawide | 0x1a | 1 | 95 | 78 | l4 2800 / l1 1050 / — | 否 |
| 2 | front | 0x10 | **1?** | 96 | 76 | l6 2900 / — / — | 是 |
| 3 | tele | 0x2d | 2 | 98 | 92 | l7 2800 / l2 1050 / — | 否 |
| 4 | macro | 0x3d | 2 | 97 | 130 | l4 2800 / — / — | 否 |

MCLK 表：`{rcg, cbcr, pin}` = `{0x5000,0x5018,94} {0x501c,0x5034,95} {0x5038,0x5050,96} {0x5054,0x506c,97} {0x5070,0x5088,98}`（idx 0..4；slot 用 idx = s0→0、s1→1、s2→2、s3→4、s4→3）。
CCI 总线表：`{sda,scl}` = `{101,102} {103,104} {105,106} {107,108}`。
引脚→tile 表：`SOUTH={76,90,125,130}`，`NORTH={78,92,94,95,96,97,98,101..108,112,115,116}`；实现里放一个显式 `pin_tile()` switch/数组，**不在本表内的 pin 一律 BUG/拒绝**（防手滑写错 tile）。地址 = `tile + pin*0x1000`，用 `ml_io_map(addr, 0x1000)`；每 pin 保存 `{orig_cfg, orig_io}`，收尾还原（对 115/116/112/125/94–98/76/78/90/92/130 都还原；101–108 若被 bit-bang 过也还原）。
`pinmux` 解析细节：`look` 打印 `pin=NN tile=NORTH addr=... cfg=0x... io=0x... (fn=.., pull=.., drv=.., oe=.., in=..)`，便于对照 §1.5 与 pinctrl 预期。

#### 2.3.2 bit-bang I2C（复用 `sweet_haptic.c` / instantnoodle 结构）

```c
/* 2026-12 本机 sweet_haptic.c 已验证可行：ml_io_map(TLMM tile+pin*0x1000, 0x1000)，
   CFG/IO 如前。sweet_cam 复用同一套写法（复制小函数，不跨文件共享符号）。 */
#define CAM_I2C_US 4            /* delay(4)≈4us；instantnoodle 同款 ≈100kHz */
static void sda_lo(slot/bus):  pin_gpio_out(SDA, 0, PULL_NONE, 2);
static void sda_rel():         pin_input(SDA, PULL_UP);          /* 释放=输入上拉 */
static void scl_lo():          pin_gpio_out(SCL, 0, PULL_NONE, 2);
static void scl_rel():         pin_input(SCL, PULL_UP);
static int  scl_high():        /* 释放 SCL，等它真的变高；25 ms 超时 → -ETIMEDOUT（clock stretching 保护） */
```
- `i2c_read_at(bus, addr7, regaddr, reg_bytes, buf, n)`：START（SDA 高→低 while SCL 高）→ tx `addr7<<1` → 若 NACK 返回 -ENXIO → tx `reg_bytes` 字节大端 → repeated START → tx `(addr7<<1)|1` → rx n 字节（每字节 ACK，末字节 NACK）→ STOP。`reg_bytes` 支持 0/1/2。`i2c_write_at(bus, addr7, regaddr, reg_bytes, data, n)` 类似。
- 传输后做 bus recovery（若 SDA 被从机拉低，发 9 个 SCL 脉冲 + STOP；最多几次）。instantnoodle 有 `recover()` 可抄。
- 所有上层（PM8008、sensor）重试 4 次、1 ms 间隔；总超时保护（单次读 ≤ 30 ms）。
- 注意：PM8008 的两字节 `0x0950` 地址要真正按 `[0x09,0x50]` 发出；sensor 的 16 位寄存器如 `0x0016` 发 `[0x00,0x16]`。若 sensor2 实为 1 字节地址，用独立探针（§2.5）。

#### 2.3.3 PM8008（写白名单 + 幂等 + 回读）

```c
#define PM8008_CHIP 0x08
#define PM8008_LDOS 0x09
#define PM8008_REVID 0x0100
#define PM8008_CHIP_ENABLE 0x0950
#define PM8008_LDO_BASE(n) (0x4000 + 0x100 * ((n) - 1))    /* n=1..7；l6=0x4500, l7=0x4600（非 DTS 的 0x4400！） */
/* only these writes are allowed: */
/* 0x08: 0x0950; 0x09: LDO_BASE(n)+{0x40,0x41,0x45,0x46} for n=1..7 */
```
- `pm_cam_chip_enable()`：`pm_read(0x08,0x0100,4)` 打印 REVID；`pm_read(0x08,0x0950,1)`；若 bit0==0 写 `|1` → 读回 → 打印 `PM8008 chip enable 0->1`。若 REVID 读失败：打印错误并返回；**不**继续写（避免对不存在/未使能芯片乱写）。
- `pm_cam_ldo_on(n, mv)`：读 ENABLE/MODE/（可选 VSET 读回）；若 `ENABLE & 0x80` 且 `MODE & 7 == 7`（或已 on 就按“已在运行”处理：先读回 VSET 校验是否 ≈ mv，不等才写 VSET，避免降别人电压）→ 直接成功。否则：写 `VSET_LB = mv & 0xff`，`VSET_UB = (mv >> 8) & 0xff`，`MODE = (mode & ~7) | 7`，`ENABLE |= 0x80`；轮询 STATUS1 bit7（≤10 次，间隔约 `20 + mv*1000/38400 + 1` µs；`status==0xff` 重试；`OCP` bit5 → 等 2 ms 再读）；超时返回 -ETIMEDOUT。
- `pm_cam_ldo_off(n)`：读 ENABLE；若 bit7 置位写 `&= ~0x80`，回读。
- `pm_cam_dump()`：REVID、CHIP_ENABLE、各 LDO 的 VSET/MODE/ENABLE/STATUS1 一表（mode 2 的核心输出）。
- **写后回读校验**：每一步 1 字节写后读回，不等则 `ERROR` 并停该槽（上电半途失败要做 `slot_power_off` 回滚）。

#### 2.3.4 电源阶梯（T0 → T1 → T2，默认 auto）

`slot_power_on(slot, tier)` 只做幂等动作并记录“本次哪些 LDO 是我开的”：
- 公共：若之前没使能过 PM8008 → `chip_enable()`（`gpio112` 要先拉高：`pin_gpio_out(112, 1, PULL_UP, 2)`；若进入前 cfg 不是 gpio 输出，记录）。
- **T0**：PM8008 LDO（VANA/VDIG/CUSTOM1）；DVIG（`gpio125` 高，等 ≥200 µs 让 1.1 V 爬升，DTS 说 ramp 135 µs）。**不投 RPMh。**
- **T1**：T0 + `sweet_rpmh_vreg_enable("ldoa15", 1800)`（VIO）。
- **T2**：T1 + VAF：sensor0 `ldoc9` 2800、sensor3 `ldoc5` 2800（其他槽无 VAF，T2=T1）。
- `sweetcam_rpmh=0` → 只 T0；`=2` → 直接 T1/T2；`=1`（默认）→ 先 T0 跑全部失败槽，再 T1 重试失败的，再 T2 重试仍失败的（每槽打印 `tier=T0/T1/T2`）。成功即停在该 tier 供后续槽沿用（投票全局只做一次，用 `static int rpmh_ldoa15_done` 等缓存）。
- 电平/顺序细节：进入时**所有 MCLK 关闭、reset 低（先写 IO=0 再开 OE，防毛刺）**；上电时先 rail 再时钟再解复位；T1 追加的 ldoa15 在 PM8008 之后、reset 之前投（投票后等 1 ms）。
- `slot_power_off(slot)`：reset 低（等 1 ms）→ 关本槽开的 PM8008 LDO（未开的、进入前就 on 的不动；若进入前 on 且我们“复用”，打印但可保留下电？——稳妥：只要本次没改它就不关，避免影响别人）→ 若本槽用 DVIG 则 `gpio125` 低 → （所有槽结束后）`mclk_off`；PM8008 EN 恢复进入前状态（若进入前低→拉低）。
- 每步打印：`SWEET CAM: slot2 power: l6=2.9V on (readback 0x2c/0x40, STATUS1=0x8f)`, `SWEET CAM: slot2 mclk 19.2MHz up (rcg@0x5038)`, `SWEET CAM: slot2 reset gpio76 -> high`, 等。

#### 2.3.5 ID 探针与判据（`read_chip_id`）

通用探针（16 位寄存器地址）：
```
probe16(addr, reg, want, want_alt):
  for tries in 0..3:
    rc = i2c_read_at(bus, addr, reg, 2, buf, 2)
    if rc==0: id = (buf[0]<<8)|buf[1]; print raw; if id==want or id==want_alt → PASS
    else if rc==-ETIMEDOUT: print; delay(2); continue
    else break
```
每槽的“探针清单”（按顺序尝试，命中即 PASS；全部失败把每一步 raw 都打出来）：
| 槽 | 期望型号（备选） | 主探针 | 备选探针（宽度/地址歧义） |
|---|---|---|---|
| 0 | IMX766 `0x0766`（备 IMX686 `0x0686`） | reg `0x0016`，2 字节地址，读 2 字节 | 同 reg 读 1 字节（打印） |
| 1 | IMX481 `0x0481` | reg `0x0016`，2 字节地址，读 2 字节 | — |
| 2 | IMX615 `0x0615`（备 IMX616 `0x0616`） | reg `0x0016`，2 字节地址，读 2 字节 → `06 15` | ① 同 reg 读 1 字节（高字节 `0x06` 或低 `0x15`）；② 2 字节地址读 `0x0017` 1 字节 → `0x15` |
| 3 | S5K3M5 `0x30d5` | reg `0x0000`，2 字节地址，读 2 字节 | 同 reg 读 1 字节（打印） |
| 4 | OV02B10 `0x002b` | 见下 | 见下 |

OV02B10（模组表 `id_addr 0x0302, id 0x002b, addr_bytes=1, data_bytes=1`；不同 vendor 驱动读法不一）：
1. 8 位地址 `0x02` 读 1 字节 → 期望 `0x00`（高字节）；2. 8 位地址 `0x03` 读 1 字节 → 期望 `0x2b`；3. 8 位地址 `0x02` 读 2 字节 → 期望 `0x002b`；4. 16 位地址 `0x0302` 读 1 字节 → 原始值打印（可能 0x2b 或 0x02）；5. 8 位地址 `0x0302` 的低字节 `0x02` 读 1 字节。
判定：命中 `(2)==0x2b`，或 `(3)==0x002b`，或 `(4)==0x2b`，或 `(1)==0x00 && (2)==0x2b` → PASS；否则 FAIL + raw。**不要为了“通过”放宽到任意 0x2b**（0x2b 单字节在别的寄存器到处有）；必须带地址语义判断。若模组实为 OV02B10 但读法全不中，回退：打印 0x00–0x0f 寄存器小 dump 供人工比对（仅 `sweetcam_dump=1` 时，最多 16 次读）。

判据输出（每槽一行 + 明细）：
```
SWEET CAM: slot2 front: PASS chip=0x0615 (IMX615) at 0x10 reg 0x0016 bus=1 probe=16bit/2B; tries=1
SWEET CAM: slot4 macro: FAIL: probes=4, last rc=-ENXIO (NACK); raw: 02->?? 03->?? 0302->??; tries=4
```
汇总：`SWEET CAM: C1 RESULT: 5/5 PASS; ids: s0=0x0766 s1=0x0481 s2=0x0615 s3=0x30d5 s4=0x002b`（或列出 FAIL 槽与最后错误码/raw）。**任何一槽 PASS 都要打印实际读到的 raw 值**，不掩盖备选/异常。

#### 2.3.6 扫描流程（`sweetcam=3`）

```
sweet_cam_init():
  if (!sweetcam) return;                        // 0 = 完全静默
  parse args; print "SWEET CAM: mode=%d slot=%d scan=%d pmic=%d rpmh=%d"
  if mode==3 && !sweetcam_pmic: print refused; return;
  if mode==1: look_dump(); return;              // 只读
  map pages（TLMM NORTH/SOUTH、camcc、GCC camera 页）；失败 → 打印并返回（不 panic）
  save pins（§2.3.1 全部；cfg+io）
  if mode==2: probe_dump(); restore_pins(); return;
  // mode==3
  if (!pm_cam_ldo_present() ...) // 先拉 gpio112、chip_enable；读 REVID 失败 → 打印并收尾
  for slot in order {2,0,1,3,4}:
     if (sweetcam_slot>=0 && slot!=sweetcam_slot) continue;
     for tier in {T0,T1,T2} per sweetcam_rpmh:
        ok = try_slot(slot, tier)             // mclk/ahb/gdsc up; rail on; reset low→high; delay; read id
        if ok: break
     slot_power_off(slot)                     // reset low; ldo off (only ours); dvig low; mclk off/restore
     if (!ok && !scan) break
  teardown: mclk off, restore pins, PM8008 EN restore; print summary
```
- `try_slot` 的顺序（照 instantnoodle + 最小改动）：`camera_ahb_up()` → `gdsc_up()`（一次成功后可缓存）→ `mclk_up(slot)` → 把 reset 引脚先设 low → `slot_power_on` → 等 50–200 µs × rails → `reset high` → `delay(sweetcam_delay)` → `read ID`（bus_primary，失败且 scan 则 bus0..3 依次，跳过已试的）。
- 每槽的 bus 尝试顺序：`bus_primary` → 若 scan：`0,1,2,3`（去重；sensor2 primary 建议 = 1，于是先 1 再 0/2/3；或把 primary 设为 -1 直接按 0..3 最快？——建议 sensor2 的 primary 仍写 1（自身属性），但 scan 顺序里把 3 提到第二：`{1,3,0,2}` 专为 sensor2；实现里可给每槽 `bus_order[4]`）。
- **MCLK 失败处理**：若 `mclk_up` 失败（RCG 不更新/超时），打印并跳过该槽（不要解复位）；已开的 AHB/GDSC 留着（不影响后续槽，因为后续槽同样需要）。
- 若 sensor2 在 bus 1 与 bus 3 都没 ACK，但仍完成全流程：打印 raw 结果并标记 FAIL；不要因为前摄失败就阻断其它槽的 ID 扫描（它们能提供电源/总线正确性的交叉证据）。
- `probe_dump()`（mode 2）：读 `pm_cam_dump()`（需 bit-bang 115/116，仅读）；还原引脚；再对每槽在“当前状态”尝试一次 ID 读（不写 PMIC、不改时钟/reset；只观察是否恰好 bootloader 已给电）。打印 `SWEET CAM: probe: PM8008 revid=0x??, chip_enable=..; l1..l7 ENABLE/STATUS ...; current-state IDs: ...`。若 PM8008 无应答也正常打印，提示“需要 sweetcam=3 + 授权上电”。
- `look_dump()`（mode 1）：不碰 115/116，不发 I2C。打印：`GCC 0x10b008`、camcc `0xc144/0xc148/0xc16c`、5 组 `RCG/CBCR`（MCLK0..4）当前值；22 个引脚的 CFG/IO 解码。用于确认：① tile 地址都读得通；② reset 初始电平/极性；③ 112/115/116 是否已被 bootloader 配成 qup2/gpio；④ 有无已开的 MCLK（避免“抢别人时钟”）。**不改任何东西**（连 `ml_io_map` 也不写）。

### 2.4 `/dev` 节点与 HAL

- **C1 不需要 `/dev` 节点**：无 HAL、无帧、无用户态消费者；调试全走 boot-arg + 串口日志（与 H1 `sweetht` 一致；`/dev/hakios-haptic` 是 H1 后续 configure 阶段才加，C1 没这需求）。
- 若后续想从用户态触发：等 C2 后再考虑 `sweetcam` 只读字符设备（或保留 boot-arg 即可）。**C1 明确不做**，减少补丁面/攻击面。

### 2.5 与 sweet_haptic / sweet_speaker / instantnoodle 的复用点

| 需要的东西 | 抄哪里 | 说明 |
|---|---|---|
| TLMM 映射、cfg/io 小函数、H1 驱动骨架（boot-arg、init 挂点、日志风格、无参零副作用） | `w3/xnu/bsd/dev/sweet_haptic.c`（H1，0190；TLMM bit-bang I2C 在 SOUTH tile；`sweetht=1/2/3`、`sweethtdelay`、`/dev/hakios-haptic`） | **首选模板**。复制小工具函数，不回改 sweet_haptic.c |
| 上电/读 ID 的 bit-bang 时序、`read_at`、recover、`line()` | `sweet_haptic.c` 现有 + instantnoodle `instantnoodle_i2c.c`（L185–292, L785–880） | 100 kHz、25 ms clock-stretch 超时、NACK→ENXIO |
| PM8008 寄存器/上电/下电/重试/回读 | redwood 的 `hk_camera.c`（`%TEMP%\hk_camera.c`；同 SM8250 的 OnePlus 8T） | 常量/流程直接抄（已核对与 DTS 兼容）；PM8008_GOES=4、STATUS1 ready 轮询 |
| camcc/GCC/MCLK/GDSC 上电序列 | instantnoodle `instantnoodle_camera.c`（`mclk_up`/`gdsc_up`/`camera_ahb_up`；已读） | 仅借过程；不要搬它的 4 路相机模块表/电源表 |
| 槽位/引脚/rail 映射 | 本文件 §1 表 + DTS；**不要**照搬 instantnoodle 的引脚（redwood 的 reset 145/144 等与本机不同） | 本机引号已逐条核对 |
| CCI 控制器 | **不用**（无先例需要；instantnoodle 也没用 CCI 控制器） | 见 §3.3 |

---

## 3. 最小扫描策略与失败 triage

### 3.1 读 ID 的最小扫描（一句话）

不需要相机 ISP/CSI：**拉高 PM8008 EN（gpio112）→ 给目标槽 PM8008 LDO（+ DVIG0）→ camcc/GCC: AHB+GDSC+MCLK(19.2 MHz) → reset 高 → `i2c_read_at(addr, 0x0016, 2, 2)`（OV02B10 走多组合）→ 下电/还原**。先 sensor2，tier 从 T0 开始，失败自动升级 T1（ldoa15 1.8 V）、T2（VAF）。

最小上电集合（每槽）与“C1 不必动”的清单见 §1.3；C1 **只需**：
1. SoC：TLMM 10 个功能引脚组（94–98、76/78/90/92/130、101–108 按需、112、115/116、125）+ camcc/GCC 4 个寄存器组（AHB CBCR、GDSC CBCR、TITAN GDSCR/CFG、MCLK RCG/CBCR）。
2. PMIC：PM8008 EN + 上表 LDO；RPMh 仅 ldoa15（兜底 ldoc5/ldoc9）。
3. 不碰：CSIPHY/CSID/VFE/CPAS/SMMU/ISP/CCI 控制器/其它 GDSC；不配 lane；不读帧；不建 /dev。

### 3.2 失败 triage（现象 → 最可能原因 → 下一步）

| 现象（`SWEET CAM:` 日志） | 最可能原因 | 下一步 |
|---|---|---|
| `look`: `ml_io_map` 返回 0 / 读回 `0xffffffff`/`0` 全一样 | 0191 没进内核（io_submap 8 MB 不够）；或 tile 地址/页错 | 确认 m7c11+ 已含 0191（16 MB），重试；对照 §1.5 地址；`sweetcam=1` 应无 panic（只有 map 成功才读） |
| `look`: 某 pin `cfg` 全 0 或 0xffffffff，其余正常 | pin→tile 错（SOUTH/NORTH 反了）或 pin 号错 | 对照 §1.5 表与 `pinctrl-sm8250.c` 的 `PIN(n, TILE)`；**不要凭猜写**；先修表再上机 |
| `look`: reset 脚 IO 初始为 1 / cfg 是输出高 | bootloader 已解复位/上电（或极性反） | 记录并在日志打印；不影响 mode3（先拉低再高），但要注意若 boot 已给 rail 上电，“关”动作要按“只关本次开”的逻辑 |
| `look`: MCLK CBCR bit0=1/bit31=0 | 有人已开该 MCLK（bootloader/其他驱动） | 记录 `pre-on, reuse as-is`，不重配 RCG；若 PID 之后又变 0，说明别人在动，需查冲突（目前无其它 sweet 驱动用这些 pin） |
| `probe`: PM8008 REVID 重试后 `-ETIMEDOUT`（SCL 一直低） | ① 115/116 没切到 gpio（cfg 写失败）② 无外部上拉/引脚接反（SDA/SCL 对调）③ EN 低 | 对照 `look` 的 115/116 cfg；检查 EN（gpio112）是否低——低就是正常“未使能”；跑 mode3 先拉高；尝试 `sweetcam_bus` 无关；确认 PM8008@8 地址 0x08（DTS 为 @8 与 @9） |
| `probe`: PM8008 REVID = 0x??（有 ACK）但 LDO 全 0 | PM8008 未使能（EN 低）但 I2C 可通（不太可能） | 拉 EN 后重读；不要写 PMIC（mode2） |
| `probe`/`mode3`: `pm_cam_chip_enable`: 读 REVID 失败 | I2C 物理层问题（上一条）或 PM8008 供电/复位异常（见 redwood 的 PM8350C GPIO3 复位；PDRM00 无此路径） | 先确认 bit-bang 能读通（可以拿 PM8008 的 REVID 当“bit-bang 自检”）；用万用表/逻辑分析仪不现实时，试 `sweetcam_delay` 加长、I2C 延时从 4µs 调到 10–20µs、pull-up 改 8 mA |
| `mode3`: PM8008 ACK，但 `ldo_on` 读回不等/STATUS1 一直不 ready | LDO 号错（尤其 l6/l7 的 0x4400 笔误）；VSET 单位/字节序错；rail 短路/OCP | 打印原始 VSET/MODE/ENABLE/STATUS1；对照 redwood 代码；OCP bit5=1 → 停，不要反复 retry；先单测一槽（`sweetcam_slot=2`） |
| `mode3`: LDO 都 ready，sensor ID 全 NACK | ① reset 未解/极性反/引脚错；② MCLK 没出（rcg 写错/没 GDSC）；③ rail 不够（缺 VIO/CUSTOM1/VAF）；④ 总线不对 | 逐项对照：`look` 的 reset cfg/IO（解复位后 IO bit0 应 1）、tier 升到 T1/T2、`sweetcam_scan=1` 扫 4 条总线；若单槽换成前摄先跑（C2 入口） |
| `mode3`: ID ACK 但值不对（如读到 0x0000/0xffff/0x0614） | 读法/字节序（1 vs 2 字节、大小端）、传感器尚在 standby/复位未完全释放、clock 频率不对 | 看 raw；试 `data_bytes=1`/`reg 0x0017`；加长 `sweetcam_delay`；确认 19.2 MHz；**不要改期望值硬凑**（记录备选 IMX686/IMX616 才合法） |
| `mode3`: 前摄 PASS 但某后摄 NACK | 该槽 rail/reset/总线问题；或 l4 共享关断逻辑 bug | 单槽 `sweetcam_slot=N` 重跑；检查 l4 在 s1 后被关、s4 重新开时是否幂等；查 VAF/T2 |
| `mode3`: 一切正常但 `sweetcam=3` 直接拒绝 | `sweetcam_pmic` 未设=1 | 正常行为：先取得用户授权，再加 `sweetcam_pmic=1` |
| 任意：`sweetcam` 未设置 | — | 应完全静默、零副作用；若出现 `SWEET CAM:` 说明 init 在 `sweetcam` 解析前就干了事——bug |

### 3.3 CCI 控制器路径 vs bit-bang；instantnoodle 的 CCI 用法要不要移植？

- **instantnoodle 的 CCI 用法**：它的 `instantnoodle_camera.c` 在红木上做的是**TLMM bit-bang**（`cci_buses[4]` 全在 NORTH tile：101/102、103/104、105/106、107/108；`instantnoodle_i2c.c` 的 CCI 总线 `geni=NULL`，走 `bb_tx/bb_rx`；`read_chip_id` 也是 `instantnoodle_i2c_read_at` 读 0x0016/0x0000 等）。**没有用 CCI 控制器寄存器**（控制器时钟/队列/中断在 its camera 电源表里作为“CAM_CC_CCI_*”只可能被 enable，但 ID 读取路径是 bit-bang）。→ **C1 只需移植 bit-bang 那一层，不需要移植 CCI 控制器。**
- 什么时候才需要 CCI 控制器？C2+ 要稳定地读写 sensor 寄存器（曝光/增益/流控）时，理论上用 QUP/CCI 控制器更快、可中断；但 iOS 侧没有公开的 CCI 驱动，Linux `i2c-qcom-cci` 也没在 XNU 移植过（无先例）。bit-bang 已足够读写寄存器（instantnoodle 的相机通路/HEIC 先例已经走通）。所以：**C1–C6 都优先 bit-bang**；CCI 控制器列为“只有 bit-bang 稳定性和速度成为瓶颈时再考虑”的备选。
- 需要注意：切换 SDA/SCL 为 bit-bang 期间，camcc 的 CCI 控制器可能被 bootloader 配过；我们不碰其寄存器，但 pinmux 归我们（`cci_i2c` → `gpio`），退出时还原 cfg。没有其他驱动在跑 CCI（XNU 侧无 camera 驱动），故无并发问题。

---

## 4. 预计工作量、阶段门与风险

### 4.1 工作量（2–4 人日，含等待；纯实现约 1–1.5 天）

| 项 | 估时 | 说明 |
|---|---|---|
| C1-pre：向用户取授权；确认 0191 CI/上机；核对 `sweet_ufs.c`/`files` 行号 | 0.25–0.5 d | 授权可并行；0191 是关键路径 |
| `sweet_cam.c` 实现（mode 1/2/3，~800 行）+ patch 0192 | 1–1.5 d | 一个实现子代理；可先交 mode 1/2 再补 mode 3（同一文件） |
| 静态自检（clang `-fsyntax-only`、patch apply 演练）+ commit + CI | 0.5 d | 照 H1/190 流程 |
| 真机迭代（lead/用户）：`sweetcam=1` → `2` → `3 sweetcam_pmic=1`；triage | 0.5–1.5 d | 至少 2–3 次 boot；sensor2 先通 |
| 汇总更新 M13/next-session | 0.25 d | C1 结果表 + raw + 后续 C2 输入 |
| **合计** | **2–4 d** | 与 M13 §4 C1（2–4 人日，含 PM8008 可达 1 周）一致；若 PMIC 未授权则悬置，仅 C1a |

### 4.2 阶段门（gate）

- **G0（上游/地基）**：0191（16 MB io_map）CI 成功，且 m7c11 或 m7c12 真机启动不 panic（至少看到正常 shell/`SWEET FB: display on`）。未过则 C1 不合并。
- **G1（实现就绪）**：0192 补丁 `git apply --check` 通过；clang 0 warning；带 `sweetcam=0` 的核在真机上无 `SWEET CAM:` 行；带 `sweetcam=1` 打印全部引脚/时钟寄存器且无 panic、无副作用（再 boot 一次对照）。
- **G2（bit-bang 自检）**：`sweetcam=2` 能读通 PM8008 REVID（有 ACK；若 EN 未使能则 NACK 属正常，记录）；`look` 的引脚表与预期一致（尤其 reset 初始电平、94–98 的 mux、115/116 的原 mux）。
- **G3（C1 通过，C2 入口）**：用户授权后 `sweetcam=3 sweetcam_pmic=1`：**sensor2（前摄）读到 `0x0615`（或 0x0616），bus 已确定**；且电源/时钟/引脚收尾后 `look` 复查恢复原状。→ 放行 C2（前摄帧：CSIPHY4/CSID 方向）。
- **G4（C1 完成）**：5 槽全部 PASS（或每槽有明确 FAIL 原因 + raw）；结果写入 M13/next-session；`sweetcam=0` 默认零副作用。
- **止损**：若 G2 在 1 天内解决不了 bit-bang（REVID 始终无 ACK），先回退用 H1 已跑通的同一 bit-bang 模式对标（haptic 的 60/61 已 proven），检查引脚/上拉/EN；若 PM8008 在硬上不可达（硬件 EN 不受 gpio112 控制等），记录阻塞并请用户/硬件资料，不盲试其它 PMIC 写。

### 4.3 风险清单（按影响排序）

| # | 风险 | 级别/概率 | 缓解 |
|---|---|---|---|
| R1 | **PMIC 新授权未获批**（PM8008 写 + RPMh 投票） | 高 / 中 | 先 C1a（无写）；把授权清单写成一页（§5.1）；不拿旧 GPIO6 授权当默许；若不批 → 停在 bit-bang/状态读取，C1b 挂起并如实汇报 |
| R2 | PM8008 上电时序/rail 映射不对（EN 不生效、LDO 号/地址错、DTS l6/l7 笔误照抄） | 高 / 中 | 按 §1.3 公式（不照抄 DTS `@4400`）；幂等读-改-写 + 回读 + STATUS1；失败自动 `slot_power_off`；一次只动一槽（`sweetcam_slot=2`）先验证 |
| R3 | sensor2 CCI 总线歧义（bus1 vs bus3） | 中 / 确定存在 | 默认全扫 4 组；日志打印命中 bus；`sweetcam_bus` 强制；不影响其它槽 |
| R4 | ID 读法歧义（IMX615 data_bytes=1；OV02B10 `0x0302/0x02/0x03`） | 中 / 中 | 多组合探针 + 原始字节；接受 vendor 备选 IMX686/616；不硬凑期望；失败给 raw dump；`sweetcam_dump=1` 可选小 dump |
| R5 | **TLMM tile/引脚号写错，误动别的引脚**（如把 90 当 NORTH、把 76 当 78） | 高 / 低-中 | §1.5 表逐项对 `pinctrl-sm8250.c` + `fdt.dts`；实现里 pin→tile 显式表（未知 pin 拒绝）；只写白名单 pin；`look` 先读；收尾逐 pin 还原；review 子代理对照复核 |
| R6 | MCLK4/branch 偏移推断错（0x5070/0x5088）、RCG 不锁 | 中 / 低 | RCG 偏移已上游确认；branch 在 `look` 读回核对；`mclk_up` 写后读回验证，失败跳过该槽并打印（不硬解复位） |
| R7 | 0191 未过/io_map 仍不足；C1 新增 ~2.07 MB 映射 | 中 / 低-中 | 依赖 0191；C1 只 map 必须的 4 段（NORTH 1 MB、SOUTH 1 MB、camcc 64 KB、GCC 4 KB）；`ml_io_map` 返回 0 就报错退出，不 panic；CI 前先确认 0191 已合入 |
| R8 | 引脚与既有驱动/bootloader 冲突（101–108 或 112/115/116 被别处使用） | 中 / 低 | 已核 sweet 驱动无重叠；`look` 记录初始 cfg；进入/退出成对还原；MCLK pre-on 复用不抢；bootloader 若占 112/115/116，用 `look` 判断后决定动作 |
| R9 | 上电后未收尾（发热/耗电）；`sweetcam_nopd=1` 留开 | 中 / 低 | teardown 用统一出口（`goto out`）；每槽 power_off；EN 恢复；`nopd` 仅显式调试，日志醒目警告 |
| R10 | 上电瞬间 sensor/PM8008 I2C NACK（redwood 有先例）、clock stretching 超时 | 中 / 中 | 4× 重试 1 ms；25 ms stretch 超时；上电后先等 rail settle；`sweetcam_delay` 可调；增加 bit-bang 延时；bus recovery 9 clk |
| R11 | 未授权误写 PMIC（工程红线） | 高 / 低 | 单一闸 `sweetcam_pmic=1` 才进写路径；写白名单硬编码 + 断言；mode 1/2 只读；代码审查 + 日志逐笔打寄存器值/回读；不做“顺手”其它 PMIC 写 |
| R12 | 真机操作/CI 约束 | — | 本任务不碰手机/USB/adb/fastboot/CI；实现子代理只产 patch；上机由 lead/用户执行 |

---

## 5. 给主代理的下一步动作清单

### 5.1 现在就要做的两件事

1. **向用户申请 C1b 授权**（建议原文，替换 `[ ]`）：
   > “相机 C1 读 ID 需要给 sensor 上电。请授权：① 写 PM8008（I2C 0x08/0x09）的 MISC_CHIP_ENABLE(0x0950 bit0) 与 LDO1–LDO7 的 VSET/MODE/ENABLE（0x40/0x41/0x45/0x46），先读后写、只写白名单、写后回读；② 通过 RPMh 投票 ldoa15=1.8 V，失败时追加 ldoc5=2.8 V、ldoc9=2.8 V；③ SoC 侧拉高 PM8008 EN(gpio112)、DVIG0(gpio125)，并操作相机 reset/MCLK/CCI 引脚（gpio76/78/90/92/94–98/101–108/115/116/125/130）。不写其它 PMIC 寄存器，不改 boot/system/super，不改其它代码。若授权，将用 `sweetcam=3 sweetcam_pmic=1` 上电读各 sensor ID 后立即下电。”
   - 明确写：**旧授权（GPIO6 0x41）不涵盖这些**；不批就只做 `sweetcam=1/2`。
2. **确认 0191 状态**：`xnu/patches/0191-sweet-io-map-16mb.patch` 是否 CI 成功、m7c11/m7c12 真机是否验证过（无 8 MB panic）。若 0191 尚未验证 → 先催 0191；C1 补丁以 0191 为前置。同时确认 `w3/xnu` 当前 HEAD = 0190 已提交状态，`sweet_ufs.c`/`files` 行号（实现子代理会现场读）。

### 5.2 是否值得先做实现子代理：**值得，立刻开（1 个实现 + 可选 1 个复核）**

- **实现子代理 `camera-c1-impl`**（可立即启动，不依赖授权）：
  - 输入：本文件 + DTS 行号 + instantnoodle/hk_camera 素材（`%TEMP%\instcamsrc\instantnoodle_camera.c`、`instantnoodle_i2c.c`、`hk_camera.c`；`%TEMP%\pinctrl-sm8250.c`、`camcc-sm8250.c`；若 `%TEMP%` 没保留，从 `%TEMP%\inst-full.tar.gz` 或 GitHub `Evsio0n/instantnoodle-xnu` 重取）+ H1 0190 补丁/源（`sweet_haptic.c`）。
  - 产出：`bsd/dev/sweet_cam.c`（新增；含 mode 1/2/3，`sweetcam_pmic` 硬闸）、`xnu/patches/0192-sweet-cam-c1.patch`（对 0191 之后的树 `git diff`）、自检记录（clang `-fsyntax-only` 0 warning；`git apply --check`；`sweetcam=0` 无日志的静态检查；不 commit）。
  - 范围约束：只新增/追加（新文件 + `files` 1 行 + `sweet_ufs.c` 2–3 行 + patch 文件）；不改现有逻辑；不碰手机/USB/CI；`sweetcam_pmic` 未设绝不写 PMIC。
  - 先交 mode1/2（0.5–1 天）以便主代理尽早安排一次 “空转” 上机验证 bit-bang/引脚读；mode3 同 patch 内完成。
- **复核（可选，建议做）**：一个 reviewer 对照本文件 §1 表 + `pinctrl-sm8250.c` + `fdt.dts` 逐行核 `sweet_cam.c` 的 pin/tile/地址/寄存器/白名单/写路径（重点：76↔SOUTH、78↔NORTH、90↔SOUTH、92↔NORTH、97↔MCLK3(s4)、98↔MCLK4(s3)、l6=0x4500、l7=0x4600、sensor2 bus 双探）。一个子代理足够；不用 workflow 多代理。

### 5.3 还需要的数据（已有 vs 待补）

**已拿到/已核对**（无需再查）：
- 5 槽 DTS 全部节点/属性/行号；CCI 两控制器与 4 组引脚；全部 rail/PM8008/ldoc phandle；PM8008 寄存器常量（redwood 先例已读）；upstream `pinctrl-sm8250` 的 pin→tile/function；upstream `camcc-sm8250` RCG 偏移（0x5000/0x501c/0x5038/0x5054/0x5070）；instantnoodle `i2c/camera` 的 bit-bang、MCLK/GDSC 代码；H1/0190 接入点与 patch 流程；0191 已在树中（待 CI/上机确认）。
- 证据文件本地位置：`%TEMP%\pinctrl-sm8250.c`、`%TEMP%\camcc-sm8250.c`、`%TEMP%\instcamsrc\instantnoodle_camera.c`、`instantnoodle_i2c.c`、`hk_camera.c`、`%TEMP%\inst-full.tar.gz`。

**待补/待确认**：
1. ❗ 用户授权（§5.1）——唯一的硬阻塞（只阻塞 C1b）。
2. ❗ 0191 CI + m7c11/12 真机结果。
3. `sweet_ufs.c` 当前 `sweet_haptic_init()` 调用行号、`files` 当前 `sweet_haptic.c` 行号（实现子代理现场 `grep -n` 即可；本文件不硬编码，以免 0190 后行号漂移——WSL 源树已含 0190）。
4. 模组文件 `pwrup`/`pwrseq` 精确序列（C0 1910091319 的 5 个 `.bin`）：**可选**——DTS 的 rail 表已足够先跑；只有 T2 仍失败/OCP 时才需要按模组时序微调（哪个 rail 先、延时多少）。不需要现在解析。
5. （可选，上机前）`data/` 里是否有 PDRM00 的传感器 OTP/EEPROM 映射（C4+ 才用，C1 不需要）。
6. 不需要：CCI 控制器寄存器/时钟、CSIPHY/CSID/VFE、camcc GDSC 表其他项、HAL/Camera.app。

### 5.4 上机脚本/步骤（给 lead 的参考，不由本任务执行）

1. 实现子代理交 0192 → 主代理合并/commit → CI → 构建新内核（含 0191+0192；boot-arg 末尾加 `sweetcam=1`）。
2. 用户进 TWRP → `fastboot boot` → 串口采集 → 看 `SWEET CAM:`：
   - 先 `sweetcam=1`（无授权可跑，只看寄存器；预期 22 pin 表 + camcc/GCC 读数 + 无 panic）。
   - 再 `sweetcam=2`（无写；看 PM8008 REVID/LDO 状态，可能 NACK——即 EN 未开，正常）。
3. 授权后：`sweetcam=3 sweetcam_slot=2 sweetcam_pmic=1` 先只测前摄；看是否 `slot2 front: PASS chip=0x0615`。
4. 全槽：`sweetcam=3 sweetcam_pmic=1`（默认顺序 2,0,1,3,4）；记录每槽 PASS/FAIL + raw + 命中 bus/tier。
5. 收尾验证：同一次 boot 内可再 `sweetcam=1` 看 pin 恢复（或另一次 boot 对照），确保 `sweetcam=0` 完全静默。
6. 把结果回填 `notes/M13-camera-plan.md` C1 段与 `notes/next-session.md`。

---

## 附录 A：关键常量速查

```
TLMM_NORTH=0x0f900000  TLMM_SOUTH=0x0f500000  (TLMM_WEST=0x0f100000 不用)
CAMCC_PHYS=0x0ad00000 (0x10000)   GCC_PHYS=0x00100000
GCC_CAMERA_AHB_CBCR=0x10b008 (page 0x10b000, 0x1000)
CAM_CC_GDSC_CBCR=0xc16c  TITAN_TOP_GDSCR=0xc144  TITAN_TOP_GDSC_CFG=0xc148(bit16)
MCLK RCG:  0x5000, 0x501c, 0x5038, 0x5054, 0x5070
MCLK CBCR: 0x5018, 0x5034, 0x5050, 0x506c, 0x5088
PM8008: chip=0x08 (REVID 0x0100, CHIP_EN 0x0950 bit0); ldo=0x09; base 0x4000+0x100*(n-1)
        +0x08 STATUS1(bit7 ready,bit5 OCP), +0x40 VSET_LB, +0x41 VSET_UB, +0x45 MODE_CTL1(7), +0x46 ENABLE(bit7)
TLMM cfg: [1:0]pull [5:2]fn [8:6]drive((mA/2)-1) [9]OE; IO[0]=in, IO[1]=out
pin/tile: SOUTH={76,90,125,130}; NORTH={78,92,94,95,96,97,98,101..108,112,115,116}
reset: s0=90,s1=78,s2=76,s3=92,s4=130;  MCLK: s0=94(M0),s1=95(M1),s2=96(M2),s3=98(M4),s4=97(M3)
CCI buses: {0:101/102, 1:103/104, 2:105/106, 3:107/108}
PM8008 EN=gpio112; PM8008 I2C=115(SDA)/116(SCL); DVIG0=gpio125 (1.1V, s0/s2)
I2C: 0x10=IMX766/615, 0x1a=IMX481, 0x2d=S5K3M5, 0x3d=OV02B10
IDs: 0x0766(766, reg0x0016) 0x0481(481,0x0016) 0x0615(615,0x0016; alt 0x0616) 0x30d5(3m5,0x0000) 0x002b(ov02b10, 0x02/0x03/0x0302)
```

## 附录 B：证据索引（本机/DTS 行号）

| 内容 | 位置 |
|---|---|
| cam-sensor0/1/2/3/4 节点 | `device-report/fdt.dts` L25978 / L26019 / L26269 / L26306 / L26345 |
| cci@ac4f000 / cci@ac50000 | fdt.dts L25781–26055 / L26057–26380 |
| sensor2 属性 `cci-device=0, cci-master=1` | fdt.dts L26297–26298（sensor3 L26336–26337；sensor4 L26372–26373） |
| pm8008@8 / pm8008@9 / i2c@988000 | fdt.dts L27538 / L27592 / L27520 |
| pm8008_active（gpio112） | fdt.dts L16839–16853 |
| qupv3_se2_i2c_active（115/116 qup2） | fdt.dts L15125–15141 |
| cam_sensor_vana1_default（gpio125） | fdt.dts L14554–14567 |
| camera_dvig0_ldo（gpio125, 1.1V, ramp 135µs） | fdt.dts L33078–33091（节点名 L33081） |
| pm8150_l15（ldoa15 1.8V） | fdt.dts L6042–6057 |
| pm8150a ldoc5 / ldoc9 | fdt.dts L6281–6296 / L6350–6365 |
| PM8008 LDO 定义（l1..l7） | fdt.dts L27538–27681（l6/l7 的 `@4400` 笔误在内） |
| M13 总计划 C1 / 风险 | `notes/M13-camera-plan.md` L413 / L382；§1.6 电源 L155、§1.4 CCI/GPIOS L101、§6.3 可抄代码点 L546 |
| 0191 io_map 16MB | `xnu/patches/0191-sweet-io-map-16mb.patch`；H1 接入点参考 `xnu/patches/0190-sweet-haptic-h1.patch` |
| TLMM/pinctrl 上游 | `%TEMP%\pinctrl-sm8250.c`（GitHub `torvalds/linux` `drivers/pinctrl/qcom/pinctrl-sm8250.c`） |
| camcc MCLK RCG 偏移 | `%TEMP%\camcc-sm8250.c`（`cam_cc_mclk0..4_clk_src`：0x5000/0x501c/0x5038/0x5054/0x5070） |
| instantnoodle 相机/I2C（先例） | `%TEMP%\instcamsrc\instantnoodle_camera.c`、`instantnoodle_i2c.c`；`%TEMP%\inst-full.tar.gz`（全仓，含 `instantnoodle.h` tile 基址） |
| redwood hk_camera.c（PM8008 先例） | `%TEMP%\hk_camera.c` |
| RPMh 投票 API | `w3/xnu/bsd/dev/sweet_rpmh.c:407 sweet_rpmh_vreg_enable()`（只 enable，无 release） |
| 已占用 TLMM 的 sweet 驱动 | haptic 47/60/61/72；speaker 44/45；bt 16–19/21/124；wifi 20/79/80/81 |

## 附录 C：改哪个文件 / 不改哪个

- **本任务只新增本文件** `notes/M13-camera-c1-plan.md`；未改任何源码、未 commit、未碰手机/USB/adb/fastboot/CI、未改 `w3/xnu`。
- 下一阶段（实现子代理）预期只碰：新增 `bsd/dev/sweet_cam.c`、`bsd/conf/files` +1 行、`bsd/dev/sweet_ufs.c` +2–3 行、新增 `xnu/patches/0192-sweet-cam-c1.patch`。其余一律不动。
