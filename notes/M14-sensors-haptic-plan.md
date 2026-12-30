# M14 振动（AW8697）与传感器（SLPI/SSC）前瞻计划 — PDRM00 (kona)

写于 2026-12-30。状态：**只读调研完成，未写补丁、未上机、未改任何其它文件**。工作区 `hackios-pdrm00`；参考树 `/root/work/hakios-apollo`（Mi 10T, kona）、`/root/work/hakios`、`/root/work/unixnu-sheng`、`/root/work/w3/xnu`（补丁到 0187）。

标记：✅ = 本次读过 DTS / 源码 / 文件实测；🔍 = 推断或待上机/待拉取核实。

## 0. 结论先行（TL;DR）

1. **振动（AW8697）可行、独立、投入最小，建议作为下一个 quick win。** 驱动逻辑直接复刻 apollo 的 `hakios.apollo_haptic.c`（50 KB，寄存器序列/固件格式/播放策略/增益/占空比全套现成）；唯一要换的是 I2C 传输：apollo 用自己初始化的 SE11 GENI，而 PDRM00 上 SE11 大概率没被 ABL 载好 I2C 固件（同 SoC 的 touch SE13 已踩过：`fw=0x303 proto=3 rcg=0 branch halted`），所以照 `sweet_speaker.c` 用 **TLMM bit-bang（GPIO60/61，0xf500000 tile）**。设备节点必须是 **`/dev/hakios-haptic`**（我们现有 HAL 只 open 这个名字，apollo 的驱动也建这个名字；apollo userland 是先试 `/dev/apollo-haptic` 再退回，我们不需要）。固件 `aw8697_haptic.bin` 放 root 镜像的 `/fw/`（`sweet_adsp_fw_file()` 直接读）。预计 **H0–H4 共 3–4 个上机日**（H1–H3 最少 2–3 次构建/上机），风险低，不碰 PMIC/其它总线。
2. **传感器没有"纯 I2C"直接路线。** PDRM00 DTS 里**没有任何** sensor 的 AP 侧 I2C 子节点，`sensor_arch=qcom_sensor_see`；加速度/陀螺/磁力计/ALS+prox/后置色温全部由 **SLPI 上的 SSC（Snapdragon Sensor Core）** 管理。DTS 有完整 `qcom,ssc@5c00000`（PIL：pas-id 12、smem-id 424、fw "slpi"、内存在 `0x90600000`/21 MB）+ `dsps` GLINK 边（remote-pid 3、IPCC 0x76 mbox 4、`qcom,slpi_qrtr` net-id 2）+ `qcom,smp2p-dsps`。要做传感器 = 新写 **SLPI PIL → dsps GLINK → QRTR → SNS_CLIENT QMI → 内核/用户态通道 → 虚拟 HID 服务（0xFF00/3,9,0a,4,8）→ CoreMotion/SPU**。三棵参考树（apollo / unixnu-sheng / hakios core）**都没有传感器实现**；唯一公开完整先例是 redmi-k90 的 HakiOS 移植（SM8750、iOS 26.6.2，且 kona 的传感器在独立 SLPI 而 K90 在 ADSP，不能直接搬，只能借协议与 HID 契约）。估计 **10–16+ 人日**，iOS 16 侧兼容性未知，**排在 BT 之后**；现在只值得做 **S0（拉 SLPI 固件 + 反汇编确认）** 与最多一个"SSC 心跳"探针。
3. **指纹**：屏下光学，独立 TEE/SPI 路线，HakiOS 无先例；不包进本计划，优先级最低。
4. **相对优先级**：BT（只差 WPA2 JOIN）→ **振动（H，小而稳、用户可感）** → GPU / 相机（各自大块，且已有桌面/显示基础）→ 传感器（S，大且不确定）→ 指纹。不要为了自动旋转/自动亮度现在就开 SLPI。

---

## 1. 振动：硬件与 DTS（全部 ✅，除非注明）

### 1.1 连接（`device-report/fdt.dts`）

| 项 | 值 | 证据行 |
|---|---|---|
| 芯片 | Awinic AW8697（AW8697CSR？OPPO 驱动 `awinic,aw8697_haptic`） | `fdt.dts:28053-28062` |
| I2C 总线 | `i2c@a8c000`（`compatible="qcom,i2c-geni"`，reg `0xa8c000` len `0x4000`，irq `<0 0x164 4>`，clocks `<gcc 0x70 0x86 0x87>` ="se-clk","m-ahb","s-ahb"，`qcom,wrapper-core=<0x293>`；**该 bus 上唯一子节点**） | `fdt.dts:28036-28063` |
| 7-bit 地址 | `0x5a`（`reg=<0x5a>`） | `28055` |
| Reset | `reset-gpio=<0x51 0x48 0>` → TLMM（phandle `0x51`=pinctrl@f000000）**GPIO 72**，active-high 出复位 | `28056` |
| IRQ | `irq-gpio=<0x51 0x2f 0>` → **GPIO 47**；`pinctrl-0=<0x4b6>`=`aw_irq_gpio_default`（只配了它：gpio 功能、2 mA、input、bias-pull-up） | `28057, 28060-28061` |
| QUP | QUPv3_1；`qcom,qupv3_1_geni_se@ac0000`（`0xac0000`, reg 0x2000） | `27955-27964`, `28049` |
| pinmux（SCL/SDA） | gpio60/61 由 i2c 的 `pinctrl-0=<0x29b>`（qup11 active）管，DTS 里没给 aw8697 单独配；bit-bang 必须自己把 60/61 改成 GPIO 模式 | `28047-28048`；`16475-16492` |
| 供电 | aw8697 节点**没有** `vdd-supply`。板级 `regulator-haptics-boost`：`regulator-fixed`、`regulator-name="vdd_hap_boost"`、`startup-delay-us=<1000>`、`enable-active-high`、无 GPIO、`status="ok"` → 推测 bootloader/默认常开；PMIC 侧有 `qcom,haptics@c000`（LRA、`vmax-mv=0xe10`、`vdd-supply=<0x635>` 即这个 boost）但 OPPO 并未用它（LRA 硬件是备用/未贴），**不要写 PMIC（红线：PMIC 只读）** | `fdt.dts:32795-32802`、`4741-4753`、`32795` |
| `qcom,device_id` | `<0x341>`（OPPO 项目标识，驱动不需要） | `28059` |

- `aw_haptics` 整组 pinctrl 只包含 `aw_irq_gpio_default`（gpio47）；**reset（72）、SCL/SDA（60/61）没有默认 pinctrl**，因此驱动必须自己配 TLMM（apollo 也是这么做的：`hardware_reset()` 开头 `wr(pin(PIN_INT),3)`）。
- TLMM 地址（✅ 经验证）：南 tile 基址 **`0x0f500000`**，`pin 寄存器 = 0x0f500000 + 0x1000*pin`（touch 36/37 → 0xf524000/0xf525000、speaker 44/45 均已在真机跑通；apollo 对 60/61、129/130 也是用 `0xf500000 + 0x1000*pin`）。所以本机：
  - GPIO47 (IRQ) → `0xf52f000`
  - GPIO60 (SDA) → `0xf53c000`
  - GPIO61 (SCL) → `0xf53d000`
  - GPIO72 (RESET) → `0xf548000`
  - H1 时先按 `sweet_speaker.c`/`sweet_touch.c` 的 `bb_cfg_off/bb_io_off` 偏移读 `CFG` 与 `IN/OUT` 打印确认（若 tile 不对，读出来会全 0/全 F）。
- I2C 上拉：apollo 的 DTS 给 qup11 的配置是 2 mA、无内部上拉；PDRM00 的 qup11 pinctrl 同理（外部上拉应在）。若 H1 读不到 ACK，先看 SDA/SCL 空闲电平；无外部上拉时用内部上拉（触摸经验：`pull=3` 可用但上升慢，必要时再降速）。

### 1.2 固件（`research/fw-pdrm00/haptic/`，sha256 见 `notes/M10-firmware-source.md`）

| 文件 | 大小 | 用途 / 格式判断 |
|---|---|---|
| **`aw8697_haptic.bin`** | **5,765 B** | **唯一需要加载的**：Android AW8697 RAM 波形容器。前 2 字节大端 = 其后所有字节 16-bit 和的校验：`file[0..1]=0x25ab`，`sum(file[2:])=0x25ab` ✅；`file[2..3]=0x0800` → RAM 基址 `0x0800`，载荷 5,761 B。结构：version、每段波形的起止地址表、波形数据。 |
| `awinic_haptic_params.bin` | 3,980 B | Android awinic 驱动的参数表（`aw8697_haptic_params`）；**不是** RAM 容器（首 2 字节 `0x0813` ≠ 后文和 `0xb013`） |
| `awinic_haptic_gun_params.bin` | 1,536 B | "gun"（短促）参数表；非容器 |
| `aw8697_listen_pop_53.bin` | 48,000 B | 听筒 pop 音 RTP 波形（首字 0x0000）；非容器 |
| `aw8697_reserved_108.bin` / `_109.bin` | — | OPPO 预留 RTP 效果；非容器 |
| `aw8697_haptic_170.bin` / `_235.bin`（odm） | — | OPPO 游戏/场景 RTP 波形；H0–H4 不需要 |
| `tfa98xx.cnt` 等 | — | 功放，不相关 |

→ **H2 只加载 `aw8697_haptic.bin`**；其它参数/波形文件在 OPPO 的 awinic 驱动里用于 vibrator 参数、短促/游戏效果和听筒 pop；一个单波形马达不需要它们。若后续要更丰富的触感可再引入 `awinic_haptic_params.bin` 的 `gain`/`gain` 校准或 RTP 游戏波形，但不阻塞。

---

## 2. 传感器：硬件与连接

### 2.1 结论：全部经 SLPI/SSC，不在 AP I2C 上 ✅

- `fdt.dts` 全文没有 `lsm6/bmi2/ak09/mmc5603/tcs3701/tcs3408/sns_` 任何 sensor 子节点；AP 侧 20 个 i2c 节点里 `status` 为 ok/okay 的只有 7 个：**`i2c@984000`（NFC：nq@28）、`i2c@988000`（PM8008 PMIC）、`i2c@994000`（mp2650 充电）、`i2c@884000`（audio：tfa98xx/ak4376/fsa4480/rtc6226）、`i2c@888000`（充电/电量：da9313/bq27541/rk826）、`i2c@a8c000`（aw8697）、`i2c@a94000`（touch：s6sy792/synaptics）**（其余 13 个 disabled）。没有任何加速度计/陀螺/ALS 的 AP 总线。
- `/root/work/fw-cos13/odmnt/etc/sensor/sensor_config.json`（2,679 B）：`"sensor_arch": "qcom_sensor_see"`；`sns_reg_config`：`output=/mnt/vendor/persist/sensors/registry/registry`、`config=/odm/etc/sensor/config`。
- Android 侧用户态栈为 Qualcomm SEE/SSC：`vendor/lib64/sensors.ssc.so`、`libsnsapi.so`、`libsns_registry_skel.so`、`libssc.so`、`sensors@2.0-ScopedWakelock.so` 等（均为 arm64 Android bionic 库，**不能**直接给 Darwin 用）；`vendor/lib64/libsnsapi.so` 里是 `sensors-see/ssc` 的 protobuf（`sns_client`、`sns_suid`、`sns_std_sensor`、`sns_registry`、`sns_oplus_iface`、`sns_proximity`、`sns_cal`…）。→ 通信协议是 protobuf 消息的 QMI `SNS_CLIENT`，与 K90（SEE）一脉相承。
- OPPO 的 `oplus_sensor`（`fdt.dts:33306-33410`，`compatible="oplus,sensor-devinfo"`）是旧式 sensor-devinfo：`gsensor@0/1`、`msensor@0/1`、`lsensor@0`、`psensor@0`、`cctrsensor@0`、`pickup_detect`、`lux_aod`、`fp_display`。它的 `sensor-name` 数字、`bus-number=<5>`、`irq-number=<129>` 是 OPPO 旧框架的 calibration/特性参数，**对不上** DTS 里任何 AP i2c 或中断，说明实际不走 AP（只用于出厂校准/功能开关）；不要据此去 bit-bang 传感器。

### 2.2 候选芯片（从 ODM/vendor 配置推断；精确型号待 SSC 证实）🔍

`sensor_config.json`（key `20135_20139_20235`）：
- accelerometer / gyroscope：`lsm6dso|bmi26x`（两个候选；ODM 配置集含 `kona_qrd_lsm6dso.json`、`kona_qrd_bmi26x_0.json`、`kona_qrd_icm4x6xx.json`）
- magnetic_field：`ak0991x|mmc5603x`
- light + proximity：`tcs3701`（`qti.sensor.wise_light` 也指 tcs3701）
- rear RGB / flicker：`tcs3408`（`kona_qrd_cct_rear.json`）
- 其它：`kona_bu52053nvx_0.json`（充电?）、`kona_qrd_sx933x_0.json`（SAR）、`kona_qrd_cct.json`；`step_counter` 为虚拟、`sensor_logger` 为 QTI 调试。
- 具体哪颗贴在 PDRM00 上：配置是备选清单，需读 SLPI registry/日志或 OPPO kernel 才能定；**对路线不影响（都归 SSC）**。若将来走直连 I2C 才需要精确型号 + 总线 + 地址（当前无 AP 总线，故不推荐）。
- 指纹：`fp_display`、`oplus_sensor` 的 `fp_display` 只是校准；屏下光学指纹模组（Goodix/FocalTech 类）+ TEE/SPI，不在 sensor_see 里。HakiOS 无先例，另案评估。

### 2.3 SSC/SLPI 的 DTS 事实（✅）

| 项 | 值（`fdt.dts` 行） |
|---|---|
| `qcom,ssc@5c00000` | `compatible="qcom,pil-tz-generic"`；`reg=<0x5c00000 0x4000>`；`clocks=<0x15 0>`、name "xo"；**`qcom,pas-id=<0x0c>`**；`proxy-timeout-ms=<0x2710>`(10000)；**`qcom,smem-id=<0x1a8>`(424)**；`qcom,sysmon-id=<3>`；`qcom,ssctl-instance-id=<0x16>`(22)；**`qcom,firmware-name="slpi"`**；`memory-region=<0x8e>`；`qcom,signal-aop`；`qcom,smem-states=<0x90 0>`、`smem-state-names="qcom,force-stop"`；`mboxes=<0x02 0>`、`mbox-names="slpi-pil"`；`interrupts-extended=<0x61 0x09 4, 0x8f 0 0, 0x8f 2 0, 0x8f 1 0, 0x8f 3 0>`（wdog/err-fatal/proxy-unvote/err-ready/stop-ack） | `7721-7748` |
| `qcom,msm-ssc-sensors` | `compatible="qcom,msm-ssc-sensors"`、`qcom,firmware-name="slpi"`、`vdd-supply=<0x91>`、`vddio-supply=<0x92>`、phandle `0x396` | `7750-7756` |
| `pil_slpi_region@90600000` | `no-map`、`reg=<0 0x90600000 0 0x1500000>`（**21 MB**）、phandle `0x8e` | `33639-33644` |
| `qcom,glink` → `dsps` | `qcom,remote-pid=<3>`、`transport="smem"`、`mboxes=<0x76 0x04 0>`（IPCC 客户端 4）、`interrupt-parent=<0x76>`、`interrupts=<4 0 1>`、`label="slpi"`、`qcom,glink-label="dsps"`、phandle `0x78` | `6809` 起，`6872-6900` |
| `qcom,slpi_qrtr` | `qcom,net-id=<2>`、`qcom,glink-channels="IPCRTR"`、`qcom,low-latency`、`qcom,intents=<0x800 5, 0x2000 3, 0x4400 2>`（与 ADSP 的 QRTR intents 相同） | `6883-6887` |
| `qcom,smp2p-dsps` | `qcom,smem=<0x1e1 0x1ae>`、`remote-pid=<3>`、`master-kernel`(phandle 0x90)、`slave-kernel`(0x8f)；`qcom,smem-states` 的 `0x90` 就是 `master-kernel` | `16940-16960`；`7746` |
| `qcom,qmp-aop@c300000` | `compatible="qcom,qmp-mbox"`、`reg=<0xc300000 0x1000>`、`#mbox-cells=1`、phandle **0x02** → `ssc` 的 `slpi-pil` mailbox 就是它（与 ADSP 的 `adsp-pil` 同一 QMP/AOP 通道；`sweet_adsp.c` 已实现） | `6973-6987` |
| `qcom,ipcc@408000` | `compatible="qcom,ipcc"`、`#mbox-cells=2`、phandle **0x76** → dsps GLINK / smp2p-dsps 的 mbox 控制器 | `5635-5643` |
| glink aliases | `glink_slpi="/soc/qcom,glink/dsps"`；`ssc_sensors="/soc/qcom,msm-ssc-sensors"` | `34205, 34217` |

### 2.4 SSC 固件在哪

- SM8250/kona 的 SSC 跑在 **SLPI**（独立低功耗岛，remote-pid 3），不是 ADSP（lpass，pid 2）；K90/SM8750 把传感器放 ADSP，所以 K90 的 `annibale_adsp_apps_std.inc`（apps_std 载入 SSC）在 kona 上不适用；kona 要 **SLPI PIL**（上面的 `qcom,ssc@5c00000`）。
- 固件在设备的 **modem 分区（FAT，挂载后 `/image/`）**：`slpi.mdt` + `slpi.b00…bNN`（可能还有 `slpi.elf` 或直接分段；kona 一般是 `slpi.mdt` + `.bNN`）。依据：上次 `research/fw-pdrm00/pull-log.txt` 里 modem 分区挂在 `/tmp/pull-fwmnt`，`/tmp/pull-fwmnt/image` 下有 `adsp.mdt/adsp.b00..b18`、`amss20.bin`、`m3.bin`；`slpi.*` 没在候选里被 pull（脚本只筛了 adsp/amss/m3/acdb/a650）。**S0 需要在 TWRP 下 `ls /tmp/pull-fwmnt/image | grep slpi` 并 pull**（预期同目录，约 20–40 个文件、几十 MB）。
- 已排除：ColorOS vendor/odm dump（`/root/work/fw-cos13/mnt`、`odmnt`）没有 slpi 固件；`rfs/{mdm,msm}/slpi` 只是 SLPI 的远端文件系统运行时目录（空壳）；`research/fw-pdrm00` 目前只有 adsp、amss、a650。**先要拿到 `slpi.*` 才能开始 S1。**
- 放法：与 ADSP 相同——拷进 root 的 `/fw/`（`sweet_adsp.c` 的 `image_file()` 读 `/fw/adsp.mdt`）；SLPI 约 21 MB 内存 + 固件若干 MB，root 镜像 `/fw` 空间够（root30 17 GB）。
- SLPI 运行时配置（非固件）：`/mnt/vendor/persist/sensors/registry/registry`、`/odm/etc/sensor/config/*.json` 是给 Android sensors HAL 用的，我们不走 Android HAL，**不需要**；但 `registry` 里可能记录实际传感器型号，可作 S0 的旁证（需从 ColorOS 设备/备份里取）。

---

## 3. 先例调查

### 3.1 apollo（Mi 10T, kona）振动：完整实现 ✅

文件：`/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c`（50,051 B，约 1231 行；设备 overlay，编码进 `devices/mi-10t/xnu/files/`，不在 apollo 的公共 `xnu/files/bsd/dev/` 里）。

- **设备节点**：`/dev/hakios-haptic`（`serve()` 里 `cdevsw_add` + `devfs_make_node(..., 0666, "hakios-haptic")`，`828-833`；`haptic_cdevsw` 只有 open/close/write；`haptic_open` 1006、`haptic_write` 965）。
- **启动/参数**：`apollo_haptic=1..5`（1 仅 ID、2 …、5 给 iOS 的完整服务；`apollo_haptic_effect=N`、`apollo_haptic_after=MS` 默认 15000 ms）；`prepare()` 在 1199 行附近。它按 `apollo_haptic=5` 起 `serve` 线程。
- **传输**：自己初始化 **QUPv3_1 SE11**（`0xac0000` wrapper，SE `0xa8c000`；`rcg_rate` 238、`branch_on` 259、`bus_clocks_on` 268、`se_clock_on` 285、`i2c_init` 379、`i2c_recover` 419、`i2c_xfer` 441；`pin()` 164、`show_pins` 170、`reset_pin` 193、`reset_is_high` 201）。**这部分我们不要照搬**（见 §4.1）。
- **寄存器访问**：`regs_read/regs_write` 494/500（`AW_RAMDATA` 32 字节批量）；`get/put/upd` 570/581/603（读-改-写并回读校验）；`healthy()` 616、`chip_answers` 655、`show_registers` 669。
- **复位**：`hardware_reset()` 694-707：`wr(pin(PIN_INT), 3)`（gpio47→gpio、2 mA、pull-up、input）→ reset 高 5 ms → 低 5 ms → 高 5 ms；`reset_pin` 193-199 写 GPIO72 的 OE/OUT。
- **配置序列**（`configure()` 716-765，逐条对应 Android `aw8697_haptic_init()`）：
  1. 写 `AW_ID(0x00)=0xaa` 软复位 → 等 2 ms → 读 `AW_ID` 应为 **0x97**。
  2. `to_standby()` 709-714：`SYSINTM |= 0x20`；`SYSCTRL |= 0x01`（STANDBY）。
  3. `PWMDBG[6:5]=2`（24 kHz）；`BSTDBG1=0x30`、`BSTDBG2=0xeb`、`BSTDBG3=0xd4`；`TSET(0x4d)=0x12`；`R_SPARE(0x5d)=0x68`；`ANADBG[3:2]=3`；`BSTCFG[2:0]=5`（3.5 A）；`DETCTRL|=0x20`（保护关）、`DETCTRL[0]=1`（offset 诊断）；`PWMPRC[7]=0`、`PRLVL[7]=0`（马达保护关）；`BST_AUTO[2]=0`。
  4. offset 校准：`SYSCTRL|=0x20`（RAMINIT）→ `DETCTRL|=0x01` → 轮询 `DETCTRL[0]` 清零（≤500 ms）→ `SYSCTRL&=~0x20` → `ADCTEST(0x66)|=0x40`。
  5. BEMF：`BEMF_VTHH_H(0x74..0x77) = {0x00,0x08,0x03,0xf8}`；`BSTDBG4[5:1]=BST_VOL_RAM<<1`（`BST_VOL_RAM=0x11`，即 `0x22`）；`healthy("after the configuration")`。
- **固件加载**（`load_waveforms()` 790-864）：
  1. 读 `aw8697_haptic.bin`；校验 `sum(file[2:])`（16-bit）== `BE(file[0:2])`；`base=BE(file[2:4])`；`length=size-4`；`ae=base>>2`；`af=base-(base>>2)`。
  2. `wait_standby(250)` → `SYSCTRL|=0x20`（RAMINIT）。
  3. `BASEADDRH/L = file[2],file[3]`；`FIFO_AEH/L=ae>>8,ae`；`FIFO_AFH/L=af>>8,af`；`RAMADDRH/L = base`（2 字节大端）。
  4. 从 `file+4` 起每 32 B 写 `AW_RAMDATA(0x42)`（`regs_write`）；写完重设 `RAMADDR`。
  5. 读回：每 32 B 读 `AW_RAMDATA` 与源比对；失败 `give_up`（复位并放弃）。
  6. `SYSCTRL&=~0x20`（RAMINIT 关）；`healthy()`；日志 `"the waveforms are in the chip's RAM and read back as written"`。
  7. 文件内存**不释放**（apollo 用 `hakios_image_file` 可能指向镜像内页，free 曾 panic；我们 5.7 KB 也不释放）。
- **播放**（`start_waveform()` 877-912、`halt()` 865-875、`play_effect()` 914-953）：
  - 单次：`WAVSEQ1=waveform`、`WAVSEQ2=0`、`WAVLOOP1=0x00`、`SYSCTRL[3:0]=0x02`（RAM 模式 + active + boost）、清 `SYSINT`、`SYSINTM[5]=0`、`DATDBG=gain`、`GO=1`；等 `GLB_STATE(0x46)[3:0]==0`（最长 `HAPTIC_MAX_MS=1000`）；`halt()`：`GO=0` → 等 standby（≤200 ms）→ `to_standby()`。
  - 循环：`WAVLOOP1=0xf0`、`SYSCTRL[3:0]=0x00`（bypass）、`GO=1`；`halt()` 同上。`wait_standby(250)` 每 2 ms 读 `GLB_STATE`。
- **iOS 服务逻辑**（`serve()` 1039-1197，`gain_for()` 1031、`chip_state()` 1019）：
  - `/dev/hakios-haptic` write() 收 **int16 单声道 48 kHz**（HAL 写的）；`haptic_write` 记录 `heard_us/quiet_us/onset_us/heard_peak`（`SILENT_BELOW=256`）。
  - 状态机：一次"突发"（onset 后 `SETTLE_US=8000` 取峰值）→ **tap：播波形 1 一次**；若持续超过 `TAP_US=60000` 且仍有声 → **转 loop：播波形 11 循环**，每 `FOLLOW_US=20000` 跟随 iOS 峰值调增益；静音后停。
  - 增益：`ANDROID_GAIN=0x80`；`gain_for(peak)`：峰值 ≥ 32767/3 → 0x80；否则 `0x50 + (0x80-0x50)*peak/(32767/3)`（0x50..0x80）。
  - 占空比：`DUTY_WINDOW_MS=2000`、`DUTY_SLOT_MS=100`、`HAPTIC_MAX_MS=1000` → 任意 2 s 内驱动 ≤1000 ms；超限 `halt` + 休息 1000 ms。
  - 故障处理：`give_up()` 560 复位并置 `broken`（本次运行不再用芯片）；`healthy()` 读芯片状态/`SYSINT_FAULTS`。
  - 波形语义（Android 默认表）：**波形 1–10 = 短效果（`effect-1`），波形 11 = 长循环**；apollo 用 1 做 tap、11 做 loop。
- **它不依赖中断**：IRQ(GPIO47) 仅配置，无中断服务；全靠轮询 `GLB_STATE`。我们可以连 GPIO47 都不配（但配了也无害，DTS 默认已是 input pull-up）。
- **结论：寄存器序列、波形加载、播放/服务策略全可照搬；工作量集中在"传输换成 bit-bang + 集成进我们的内核"。**

### 3.2 HakiOS / apollo 的 iOS 侧振动路径：Audio HAL "Actuator"，不是 IOHIDEvent ✅

- HakiOS 核心：`/root/work/hakios/src/hakios.audio.c:359` 在音频初始化里调 `hakios_haptic_init()`；`/root/work/hakios/src/README.md:28`：`| haptic/ | hakios.haptic.c | haptic= | the vibration motor |`。核心仓快照里**没有** `hakios.haptic.c`（`src/` 仅 audio/sound/guard/mic/speaker/bt/wifi/…），实际实现就是 apollo 的 `hakios.apollo_haptic.c` 那一套；apollo 用 `haptic=5` 开完整服务。
- 用户态 HAL：`/root/work/hakios/ul/src/audio_plugin.c`（41.5 KB）与 apollo 的 `/root/work/hakios-apollo/userland/src/audio_plugin.c` 都定义 `"Actuator"` 输出（`OBJECT_ACTUATOR`，`audio_plugin.c:26-28`、`:220-221`）、`actuator_write()`（`:974-1006` 附近）：把 iOS 写给 Actuator 的样本原样 `write()` 到 `/dev/hakios-haptic`（apollo 先试 `/dev/apollo-haptic`，失败退回 `/dev/hakios-haptic`；`1005-1007`）。
- **iOS 链路**：UIKit 反馈生成器 / `CoreHaptics`（`CHHapticEngine`/`CHHapticPattern`/`CHHapticEvent`）/ 系统提示音与铃声振动 → 音频服务器 → `HakiosAudio.driver`（AudioServerPlugIn，`/System/Library/Audio/Plug-Ins/HAL/`）的 **Actuator** 流 → `/dev/hakios-haptic`（int16 mono 48 kHz）→ 内核按"短促=tap→波形1、持续=loop→波形11"驱动 AW8697。**HakiOS 方案里没有走 IOHIDEvent / AppleHaptics / IOKit 振动类**；它是把 Taptic Engine 当音频输出设备接的（HAL 注释提到 iOS 音频拓扑 `d22_actuator_general`）。
- **PDRM00 已经具备 HAL 侧**：`hal/audio_plugin.c`（1,050 行，来自 `oosexgang/hakios-xnu-kernel` + 本地改动）**已经包含 Actuator**：`26-28` 注释、`220-221` 设备表、`976-1006` `actuator_write()`（`997` open `"/dev/hakios-haptic"`，`1000-1001` write）、`1026` 调用点；`hal/README.md` 说装到 `/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/`。产物 `research/artifacts/hal/out/HakiosAudio` = 68,416 B、md5 `f153ff21a8caa9f7e546e2fe9f02ae29`，strings 含 `Actuator`、`hakios-haptic`。→ **驱动只需建 `/dev/hakios-haptic`，HAL 大概率不用重编**（H0 核对 root 里装的是否同一个 md5）。
- 测试工具：`/root/work/hakios/ul/src/sound_test.c`（`haptic [SECONDS]` 用 CoreHaptics：tap + 持续振动 + 三连 tap；`21-22` 注释、`250-350` 实现）；apollo 用 `userland/rc.jobs.haptic`（`haptic=5` + 系统音 1519/1520/1521/4095 + `sound_test haptic`）/`rc.jobs.haptic2`（真实触摸反馈）验证。我们 root30 是否有 `sound_test` 待 H0 查；没有就先用系统 UI 触感（长按图标/设置开关/键盘触感）验证，必要时再编一个小测试工具。

### 3.3 其它参考树

- `/root/work/hakios`：仅音频/声音/麦克风/保护/蓝牙/WiFi，**无 haptic 实现、无传感器**。
- `/root/work/unixnu-sheng`（SM8550）：**未发现可用振动/传感器实现**（无 haptic/sensor 驱动文件；不能作为先例）。
- apollo 的传感器相关只有 `userland/src/inject.c:545-580`：CoreBrightness 启动时 `-[BLControl waitForALSArrival]` 要等 ALS HID 服务 5 s；apollo 把方法换掉，改为等自己的触摸/按键 HID 服务就绪（`wait_for_als_arrival` 563-570，`brightness_fixes()` 用 `method_setImplementation`，注释明说"没有 ALS，也不会有"）。所以**没有 ALS 也能开机进桌面**（我们已进桌面即同理）；但自动亮度不会有。
- **外部先例（唯一完整）**：`iola1999/hackios-redmi-k90-annibale`（REDMI K90，SM8750，XNU 12377，iOS 26.6.2）——文档 `docs/plan/2026-12-20-sensors-imu-als-design.md`、`docs/plan/2026-12-21-p14-device-motion-provider-design.md`、`docs/analysis/2026-11-30-ro-sensor-hid-contract.md`、`docs/analysis/2026-11-30-ro-sensor-kernel-services.md`、`docs/analysis/2026-12-01-rca-p14-sensors-last-mile.md`、`docs/analysis/2026-11-30-ro-k90-sensor-inventory.md`、`docs/analysis/2026-12-27-wave5-truetone-color-als.md`；代码 `xnu/files/bsd/dev/annibale/annibale_sensors.c`、`annibale_sensors_ssc.inc`、`annibale_adsp_apps_std.inc`、`xnu/files/iokit/Kernel/AnnibaleSPU.cpp`、`userland/src/services/input26_service.c`。
  - 注：只是搜索引擎摘要（全文抓取被网络阻断：`raw.githubusercontent.com`/`github.com` ECONNRESET，WSL curl rc=35）；**S0 第一件事是 clone 该仓并读真代码**，以下细节需复核。
  - K90 做法：kernel 里 QMI `SNS_CLIENT` over QRTR 查 SUID（名字 `ambient_light`/`proximity`/`registry`/`accel`/`gyro`/`mag`/`cct_front`），订阅（msg 514 空 payload 订 ALS/prox；msg 513 带 sample rate 订 accel；GLINK 发送遇 EAGAIN/ENOMEM 重试；SSC 重启需重新查 SUID）；userland daemon 通过 `IOHIDVirtualServiceClientCreateWithCallbacks` + `IOHIDVirtualServiceClientDispatchEvent` 发布虚拟 HID 服务：**accel 0xFF00/3、gyro 0xFF00/9、mag 0xFF00/0a、ALS 0xFF00/4、prox 0xFF00/8**，`Built-In=true`、`DeviceUsagePairs` 必填、`ReportInterval` µs。
  - iOS 侧（K90 记录，iOS 26.6.2）：`AppleSPUHIDDriver` 按 usage 分发 accel(0xFF00/3)/gyro(0xFF00/9)（Transport=SPU、dispatchAccel/dispatchGyro）、ALS(0xFF00/4)→AppleSPUALS*/AppleALSColorSensor、prox(0xFF00/8)；CoreMotion 匹配 `DeviceUsagePairs {0xff00,3}`/`{0xff00,9}` 且 Built-In=true（只查 DeviceUsagePairs）；`CMMotionManager` 原始 accel/gyro/mag 与自动旋转可用虚拟 HID 服务；**`CMDeviceMotion` 融合**还需 SPU provider：虚拟服务 `0xff0c/0x0005` 发 52 字节 type-3 vendor-defined 事件 → `IOHIDVirtualServiceClientDispatchEvent` → CoreMotion 的 `CLSensorFusionServiceSPU::populateDeviceMotion`；CoreMotion 的 `CLSPUHIDDriverInterface` 按 registry ID 找 `AppleSPUHIDDevice/Driver/Service/UserClient` 并 FastPath open（K90 在 `AnnibaleSPU.cpp` 内建这些类/配对）。
  - 旁证：`akshaynexus/OneiOS`（每类一个 `AppleSPUHIDDevice`：accel {0xff00,3}、gyro {0xff00,9}、orientation {0x20,0x8a}、compass {0xff00,0x0a}）；iPhone18,2 的 `CMWakeGestureManager` 会开 `{0xff0c,3}`（缺失可能 abort SpringBoard，iOS 16 未必）；Apple Silicon macimu（`taigrr/apple-silicon-accelerometer`）：HID Sensor page 0x20、accel usage 3、gyro 9、IMU report 22 B。
  - **iOS 16 适配性必须复核**：以上是 iOS 26.6.2 的事实；iOS 16.5 是否已有 `AppleSPUHIDDriver`/`AppleSPUALS*`/`CLSensorFusionServiceSPU`、`CMWakeGestureManager` 是否要求 0xff0c/3，要在 S0 从 `ios16` rootfs 的 dyld shared cache / `/System/Library/Extensions` 里查（`strings`/反汇编找 `AppleSPU`、`CLSPU`、`DeviceUsagePairs` 等）。

---

## 4. 缺口与最可行路线

### 4.1 振动传输：为什么 bit-bang，不用 `sweet_geni.c` / 不搬 apollo GENI

| 方案 | 评估 |
|---|---|
| **A. TLMM bit-bang（推荐）** | `sweet_speaker.c`（TFA9874，同 tile，GPIO44/45）与 `sweet_touch.c`（36/37）已在 PDRM00 真机跑通，代码可直接抄 `bb_*`/`spk_*`（`sweet_speaker.c:68-253`，`sweet_touch.c:128-330`）。GPIO60/61 在同 tile `0xf500000`（见 §1.1）。100 kHz 级 bit-bang：5,761 B 固件加载 ≈ 0.5–0.7 s（一次性，开机做），寄存器读写几 ms；播放只写 ~6 个寄存器，无性能问题。**不需要 GCC/SE 时钟、不依赖 ABL 载 I2C 固件**，风险最小。 |
| B. 现有 `sweet_geni.c` | 它要求 "ABL 载好的 SE I2C 固件 + SE 不忙 + FIFO 空"（`sweet_geni.h` 头注释、`sweet_geni_setup` 286）；touch SE13 已证明 ABL 没载（M5：`se fw=0x303 proto=3 rcg=0 branch halted`）。SE11 只有 apollo 的"自己写 RCG + GCC branch + SE init"（`i2c_init` 379 等）能起，那是要连 GCC 时钟寄存器一起搬的大段代码 —— 只作为 H6 可选优化。 |
| C. PMIC `qcom,haptics@c000` | 硬件是 PM8150B 的 LRA 驱动（`wf_0..` 正弦波形），OPPO 板上实际马达接 AW8697（DTS 中 aw8697 独立 I2C 节点、PMIC haptics 可能未用），且写 PMIC 触红线。**不做**。 |

### 4.2 驱动集成（H 系列）关键设计

- 新文件 `xnu/files/bsd/dev/sweet_haptic.c`（约 900–1100 行；照 apollo 的 `hakios.apollo_haptic.c` 裁掉：GCC/SE/`i2c_init/rcg/branch`、`hakios_image_file`、`apollo_*` 依赖；保留：寄存器表、configure/load/play/halt/serve/gain/duty 逻辑）。头文件不需要（自包含）。
- `xnu/files/bsd/conf/files` 追加 `bsd/dev/sweet_haptic.c standard`（该文件 sweet 条目现为 107–130 行：`sweet_speaker.c` 129、`sweet_mic.c` 130；新条目追加在其后，如 131 行，保持字母/逻辑顺序）。**补丁 = 追加 `xnu/patches/0188-sweet-haptic.patch`（当前尾 0187，勿改旧补丁上下文）**，走既有 CI → `tools/build-m7cX.ps1` → `round29wXX.ps1` 流程（只为后续实现者说明；本文件不执行）。
- 入口：`sweet_ufs.c:663-668` 的 init 序列（`sweet_keys_init(); sweet_touch_init(); sweet_usb_probe(); sweet_adsp_init(); sweet_audio_init(); sweet_wifi_init();`）里，在 `sweet_audio_init()` 之后加 `sweet_haptic_init();`（extern 声明加在 `sweet_ufs.c:53-58` 区）。`sweet_haptic_init(void)`：
  - `cdevsw_add` + `devfs_make_node(..., 0666, "hakios-haptic")`（**名字必须 `/dev/hakios-haptic`**）；
  - 建一个内核线程（`kernel_thread_start` 或复用 sweet 已有 thread call 模式）延迟 `sweet_haptic_after`（默认 ~15–20 s，等 iOS/audio 起来，apollo 用 15 s）后：reset → configure → load_waveforms →（`sweet_haptic_test` 则播一次自检）→ 进入 `serve` 循环。**先建节点再上线**：HAL 第一次 `open` 是在首次写 Actuator 时（`haptic==-1` 懒打开），如果早于驱动上线，`open` 失败会被记成 `-2` 且之后只有在 `haptic==-2` 且某条件才重试？——看 workspace `hal/audio_plugin.c:993-1007`：apollo 的版本在 `haptic == -2` 时会重试（`993-1004`）；我们的 copy 是否一样需 H0 读一眼。**更稳的是 `sweet_haptic_init()` 一开始就建好节点，芯片 bring-up 放线程里**；`haptic_write` 在未 ready 时直接丢样本，不阻塞。
  - 或更简单：bring-up 在 init 线程里同步做（root 此时已挂好，因为 `sweet_adsp_init` 同阶段读 `/fw`），但会拖慢 boot ~1 s；可接受；apollo 延后是为等 boot 稳定。初版建议：建节点 → 起线程 `thread_call` 延迟 15 s 做 bring-up；H1 可先立即做（加快迭代）。
- **固件读取**：`const uint8_t *sweet_adsp_fw_file(const char *name, uint64_t *size)`（`sweet_adsp.c:1034`，内部 `root_file` 从 `/fw/%s` 读整文件；`sweet_adsp_fw_free` 1040）。传 `"aw8697_haptic.bin"`。**先决条件**：root 的 `/fw/aw8697_haptic.bin` 要放进去（H0：用现有 `tools/wsl/putfw-vm.sh` / `hfsvm-putfw.sh` 流程往 root 镜像 `/fw` 加文件；root30 已有 20 个 fw 文件，但 haptic 尚未确认；需确认用最新 root 盘还是 root30——当前手机在 root30/root29 附近，最新 root 镜像路径看 `notes/next-session.md` 当时状态；别改 boot/system/super，走 root 镜像）。
  - 备选：`sweet_adsp.c:106` 的 `hakios_image_file("fw",...)` 是空桩（返回 NULL），不要用。**务必用 `sweet_adsp_fw_file`（返回堆内存，5.7 KB 可不 free）**。
- **boot-arg**（`PE_parse_boot_argn`）：`sweet_haptic=1` 启用（默认 0/关闭，先 A/B）；`sweet_haptic=2` 自检（播 wave1 一次 + wave11 300 ms，H3 用）；`sweet_haptic_after=MS`（默认 15000）；`sweet_haptic_gain=0x80`（可选）。加入现有 boot-args 串（当前 m7c9 的 extra：`sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a`）——H1 只加 `sweet_haptic=1`，其它保持回归。
- **日志前缀**：`SWEET HAPTIC: ...`（`say()` 同 `sweet_speaker` 的 `sweet_log`/console 包装，进 `logs/serial-*.txt` 与 sweetlog ring）。
- **H1 的 bit-bang 实现**：从 `sweet_speaker.c` 抄 `spk_gpio = ml_io_map(0xf500000, ...)` 风格，改成 60/61（SDA/SCL）；`haptic_cfg(pin)` 先读 CFG（mux 应为 0=GPIO；若不是，按 TLMM 的 FUNC 字段清 0）；pin61 SCL 输出（open-drain 模拟：OE 切换 + 输入回读）/ pin60 SDA 输入/输出；`reset` pin72：GPIO 输出，先高 5 ms→低 5 ms→高 5 ms；`haptic_i2c_write(addr, buf, n)` 8-bit 指针（AW8697 寄存器 8-bit 地址）；`haptic_i2c_read(addr, reg, buf, n)` 用 repeated START；100 kHz 左右（`usleep`/spin 延时像 speaker 的 `spk_delay`）。地址 7-bit 0x5a（写 0xb4/读 0xb5）。
  - GPIO 方向寄存器布局照 `sweet_speaker.c`/`sweet_touch.c` 的 `*_cfg_off`/`*_io_off`、`bb_cfg/bb_output/bb_input/bb_line`，不要凭记忆写 TLMM 位域。
  - IRQ 可先不读；要读也可用 `gpio_in(47)`（已 pull-up，DTS 默认）。AW8697 IRQ 默认可能是高有效/低有效需查 datasheet；H1–H4 全轮询足够。

### 4.3 传感器路线对比

| 路线 | 可行性 / 工作量 |
|---|---|
| **A. 完整 SLPI/SSC（唯一现实路线）** | 需要：拉 `slpi.*` 固件 → 在 `sweet_adsp.c` 的 PIL/QMP/IPCC/SMEM/GLINK/QRTR 基础上做 SLPI 版（pas-id 12、smem-id 424、mem 0x90600000/21 MB、sysmon 3、ssctl 0x16、fw `slpi.mdt`、QMP AOP mbox、IPCC client 4、glink remote-pid 3、net-id 2）→ 内核 QRTR 找到 `SNS_CLIENT` 服务（或 K90 同名 service id）→ protobuf 编解码（sns_suid 查 SUID、sns_std_sensor 订阅/上报；需要从 K90 `annibale_sensors_ssc.inc`/`libsnsapi.so` 抠出消息构造）→ 内核暴露字符设备/共享内存给用户态 daemon → daemon 发虚拟 HID 服务（IOHIDVirtualServiceClient）→ CoreMotion/SPU/ALS。**10–16+ 人日**；关键风险：SLPI 固件不在手、TZ auth 流程对 PAS 12 的差异、SNS 服务名/消息版本（kona libsnsapi 是 2022 的 sensors-see）、iOS 16 的 AppleSPU/CoreMotion 行为。 |
| B. AP 直接 I2C 驱动 | **不可行/不建议**：DTS 无 AP 总线，sensor 物理挂在 SLPI 的 I2C/SPI 上（SSC 自己驱动），AP 无引脚/时钟/地址资料；即使找到也拿不到 SSC 的 calibration/registry；K90 也是走 SSC。 |
| C. 复用 ColorOS sensors HAL | 不可行：Android bionic ELF + HIDL + 依赖 SSC/QMI；且 `sensors.ssc.so` 最终还是找 SLPI。 |
| D. 只做自动亮度（ALS） | 也要 SSC 的 light 数据；没有捷径。apollo 的 swizzle 只是绕过等待，不提供数据。 |

→ **结论**：要么做完整 A，要么不做；不建议中间态"bit-bang 猜传感器"。当前把 S0 作为信息收集（0.5 天）是划算的，S1+ 等 BT/振动作完再启动。

### 4.4 iOS 16 侧对接（传感器）要点

- 交付形态：内核提供 sensor 数据和 `/dev/sweet-sensors`（或 sysctl/共享内存）→ 用户态 daemon（iOS 16 SDK 编译，`IOHIDVirtualServiceClientCreateWithCallbacks`）发布 accel/gyro/mag/ALS/prox 虚拟 HID 服务；HID report 描述符与 usage 照 K90 `input26_service.c`（0xFF00 页；accel usage 3、gyro 9、mag 0x0a、ALS 4、prox 8；Built-In、DeviceUsagePairs、ReportInterval）。
- `CMDeviceMotion` 融合（K90 的 52 字节 0xff0c/0x0005 SPU 事件 + 内核 `AppleSPUHIDDevice` 类）在 iOS 16 是否需要/可行未知；**先做原始 accel/gyro/ALS/prox，确认自动旋转与亮度**，DeviceMotion 留后。
- 自动亮度：iOS 16 的 CoreBrightness 对 ALS HID 服务的期待（K90 wave5 文档 `2026-12-27-wave5-truetone-color-als.md`）与 apollo 的 `waitForALSArrival` 经验；有了 0xff00/4 服务后可能需要/不需要 swizzle，需实测。
- CoreMotion 选择虚拟服务的条件（DeviceUsagePairs/Built-In/Transport）必须在 iOS 16 上验证；K90 的 iOS 26 二进制证据不能直接套用。

---

## 5. 分步计划

### 5.1 振动 H0–H6

| 步 | 内容 / 实现要点 | 预期日志 / 判据 | 工作量 |
|---|---|---|---|
| **H0 静态准备（离线）** | ① 读 workspace `hal/audio_plugin.c:980-1030` 确认 `haptic==-2` 重试逻辑与 `/dev/hakios-haptic`；确认 root30（或最新 root）里 `/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio` 的 md5=`f153…`、strings 有 `Actuator`/`hakios-haptic`；② 确认 root 的 `/fw/` 列表（`tools` 现有 HFS/QEMU 脚本列目录）与空间，把 `research/fw-pdrm00/haptic/aw8697_haptic.bin` 加进 root（沿用 `tools/wsl/putfw-vm.sh`/`hfsvm-putfw.sh`，生成新 root 盘；不碰 boot/system/super）；③ 读 `sweet_speaker.c` 的 TLMM helper 与 `sweet_touch.c` bb 代码，定 GPIO60/61/47/72 的寄存器操作；④ 从 `hakios.apollo_haptic.c` 切出要抄的段落（寄存器表、bit-bang `rd/wr` 替换点、configure/load/play/serve/gain/duty）；⑤ 写 `xnu/patches/0188-sweet-haptic.patch`（新文件 + conf/files + `sweet_ufs.c` 两行 + boot-arg），本地 dryrun/apply/identical，不提交；⑥ 生成 `build-m7cX.ps1`、`round29wXX.ps1` 模板（仅准备，本文件不执行）。 | 清单：HAL md5 匹配；`/fw/aw8697_haptic.bin` 5,765 B（校验 0x25ab/0x0800）；补丁 `0188` 通过 `git apply --check`；boot-arg 名不与现有冲突（`grep -rn "sweet_haptic" xnu`）。 | 0.5 天 |
| **H1 最小驱动：bit-bang + 读 Chip ID** | 写 `sweet_haptic.c` 第一版：建 `/dev/hakios-haptic`；`sweet_haptic_init()` 挂进 `sweet_ufs.c`；`sweet_haptic=1` 时（延迟 ~2 s 便于看日志）reset GPIO72（高→低 5 ms→高 5 ms）+ 配 GPIO47（可选）+ bit-bang 读 `reg 0x00`。日志：`SWEET HAPTIC: pins sda=0xf53c000 scl=0xf53d000 reset=0xf548000`、`SWEET HAPTIC: reset gpio72 -> high, low 5 ms, high`、`SWEET HAPTIC: chip id 0x97 (aw8697)`。若读 0xff/0x00，打印 TLMM CFG 值、线上电平、是否 ACK。 | 串口日志出现 `chip id 0x97`；无 panic；其它子系统（audio/touch/WiFi）日志不变。若失败：CFG/电平日志可判断是 tile 地址、上拉、reset 时序还是供电。 | 0.5–1 天（+CI/上机 1 轮） |
| **H2 配置 + 波形加载 + 回读** | 抄 `configure()`/`wait_standby()`/`load_waveforms()`；`sweet_haptic_fw` 用 `sweet_adsp_fw_file("aw8697_haptic.bin")`；`sweet_haptic=1` 时开机执行：软复位→ID=0x97→to_standby→配置→offset 校准→BEMF→RAMINIT→写 5,761 B→读回比对→RAMINIT 关。日志：`Android's configuration is written`、`Android's waveforms: 5761 bytes from 0x800 on`、`the waveforms are in the chip's RAM and read back as written`、`healthy: ...`。若文件缺失：打印 `no aw8697_haptic.bin in /fw`，不 panic、不重试风暴。 | 上述 3–4 条日志齐；`GLB_STATE` 最后回到 0（standby）；`SWEET HAPTIC: ... healthy` 无 fault；启动时间增加 ≤1 s。失败路径：checksum mismatch、RAM readback mismatch、GLB_STATE 非 0 → 打印寄存器 dump（照 `show_registers()`）。 | 1 天（+1 轮上机） |
| **H3 单次播放自检** | `sweet_haptic=2`（或 `sweet_haptic_test=1`）：加载完成后 `play_effect(1)`（短 tap，约几十–100 ms 自动结束），随后 `start_waveform(11,true,gain)` 约 300 ms 后 `halt()`；每次打印状态/时间；之后才进 `serve`。也可加 `sweet_haptic_test=3` 只播 wave 1 一次。 | 用户感到**短促"嗒"** + **约 0.3 s 连续振**；日志 `waveform 1 played: back in standby after N ms (GLB_STATE states ...)`、`halt ... standby`；无 `STILL PLAYING`。若完全不振：查 `SYSINT_FAULTS`、`BSTDBG4`、boost 供电（先别写 PMIC）。 | 0.5–1 天（+1 轮上机） |
| **H4 接 iOS Actuator** | 切 `sweet_haptic=1` 完整 `serve`；检查 HAL：`HakiosAudio.driver` 已在 root；`/dev/hakios-haptic` open 成功（HAL 日志 `hakios: audio: the actuator plays ...`，`sweet_haptic` 日志 `THE MOTOR PLAYS WHAT IOS PLAYS ON ITS ACTUATOR`）。触发 iOS 触感：设置里开/关「系统触感」、长按主屏图标菜单、键盘触感、或铃声振动；有 `sound_test` 则 `sound_test haptic 1`。 | 日志出现 `tap N: iOS waveform peaks at … gain 0x..` 或 `LOOP`；`taps/loops/capped` 计数增长；用户能感到系统触感。若 HAL 报 `no /dev/hakios-haptic`：核对 HAL 版本/root 盘；若 HAL 从未调用 `actuator_write`：用 `sound_test` 或设置内开关定位是 HAL/audio server 路由问题（不是驱动）。 | 0.5–1 天 |
| **H5 调优与健壮性** | 对照 apollo：`gain_for`（0x50..0x80）、`TAP_US=60000`、`SETTLE_US=8000`、`FOLLOW_US=20000`、`DUTY_WINDOW_MS=2000`/`HAPTIC_MAX_MS=1000`；按 PDRM00 马达实际手感调 tap 阈值/增益；加 `healthy()` 周期检查与 `give_up()` 复位；考虑在 `serve` 捕获故障后 `hardware_reset+configure+reload` 重建（apollo 只置 `broken`，可改进）；`sweet_haptic_effect`（1–10）可选；留 IRQ 可选项。 | 连续快速点击不"卡死"（占空比限流日志 `STOPPED and rests`）、长按/通知不超 1 s 连续；多次操作后仍可振；无 panic。 | 0.5–1 天 |
| **H6 可选：硬件 GENI SE11** | 仅当 bit-bang 速度/CPU 占用影响启动或稳定性时：搬 apollo 的 `rcg_rate/branch_on/bus_clocks_on/se_clock_on/i2c_init/i2c_recover/i2c_xfer`，保留本驱动其余逻辑。 | 加载时间由 ~0.6 s 降到几十 ms；`clocks on` 日志；否则不划算。 | 0.5–1 天 |

**H 系列合计**：H0–H4 ≈ **3–4 个上机日**（含 2–4 轮 CI+上机等待，日历约 1 周内）；H5–H6 可选再加 1–1.5 天。

### 5.2 传感器 S0–S7（如决定做）

| 步 | 内容 / 实现要点 | 预期日志 / 判据 | 工作量 |
|---|---|---|---|
| **S0 信息收集（离线，先做）** | ① clone K90 仓，读 `annibale_sensors_ssc.inc`（SNS_CLIENT service/msg id、SUID 查询、protobuf 编解码、重试/重连）、`input26_service.c`（HID 描述符、usage、ReportInterval）与 SPU 文档；② 从 TWRP 拉 `slpi.*`（modem `/image/`，`ls` 确认；同 adsp 的 pull 流程）与 `/mnt/vendor/persist/sensors/registry/registry`（若有）；③ 反汇编/strings 检查 `ios16` rootfs：`AppleSPUHIDDriver`、`AppleSPUALS*`、`AppleSPUReporter`、`CLSensorFusionServiceSPU`、`CMWakeGestureManager`、`IOHIDVirtualServiceClient*` 是否存在于 iOS 16；④ 检查 kona `libsnsapi.so` 的 protobuf 版本与 SNS_CLIENT service id（QMI service id 可从 K90 代码/`libsnsapi` 的 `qmi_client_get_service_list` 常量找）。 | 产出：slpi fw 清单（大小/md5）、K90 关键代码摘录、iOS16 支持矩阵（accel/gyro/ALS 原始 HID 是否可行、SPU 是否需、0xff0c/3 是否被要求）；`slpi.mdt` 可解出 21 MB 段布局。 | 0.5–1 天 |
| **S1 SLPI PIL 载入** | 以 `sweet_adsp.c` 为蓝本新建 `sweet_ssc.c`（或参数化 `sweet_adsp`）：pas-id 12、smem-id 424、fw `slpi.mdt/.bNN`、`pil_slpi_region` 0x90600000/0x1500000、sysmon 3、ssctl 0x16、QMP AOP 通道（同 AOP mbox；图片加载消息 name `slpi`、`qcom,signal-aop`）、RPMh 投票（vdd_cx/vdd_mx 1.2V? `0x180`=384 档；msm-ssc-sensors 的 vdd/vddio 可能也要 vote，需查）、`qcom,smem-states` force-stop、看门狗 `qcom,wdog`。 | 日志：`SWEET SSC: slpi.mdt ... segments ...`、TZ auth 成功、收到 `err-ready`/smem 握手/`SLPI` 初次 glink 报文；`err-fatal`/`wdog` 不触发；能读到 `smp2p-dsps` 状态。失败点：PAS 权限、内存区域/固件命名、QMP mailbox index、rail vote、sysmon。 | 1.5–2.5 天 |
| **S2 dsps GLINK + QRTR** | 同 `sweet_adsp.c` 的 GLINK/QRTR 状态机，换成 IPCC client **4**（`<0x76 0x04 0>`）、remote-pid **3**、net-id **2**、channel `IPCRTR`、intents 同（0x800×5/0x2000×3/0x4400×2）、glink-label `dsps`；smp2p-dsps（smem 0x1e1/0x1ae）。启动 QRTR 控制/服务发现（`qrtr_servers`/lookup）。 | 日志：`SWEET SSC: glink ... IPCRTR opened`、QRTR 收到 SLPI 的 HELLO/NEW_SERVER；可列出 SNS 服务 node/port（或至少看到 SLPI 的 QRTR 报文）。 | 1–2 天 |
| **S3 SNS_CLIENT QMI（SUID + 订阅）** | 参考 K90：用 QMI `SNS_CLIENT` 发 protobuf：查 SUID（accel/gyro/mag/ambient_light/proximity/registry）、`sns_std_sensor` 订阅/设置 report rate、解析事件；SSC 重启时重查；GLINK EAGAIN/ENOMEM 重试。需要 QMI 服务号/消息号（S0 从 K90/`libsnsapi` 取）。先只做 ALS 或 accel 一路，打印原始样本。 | 日志：`SNS: SUID accel=0x...`、`SNS: accel sample x=.. y=.. z=..`（晃动手机数值变化）；SSC 重启后自动恢复；长跑 10 min 无崩。 | 1–2 天 |
| **S4 内核→用户态通道** | 字符设备 `/dev/sweet-sensors`（多路 ring buffer / 简单 read + ioctl 启停）或共享内存；用户态 daemon 轮询；量级：accel 50–100 Hz、gyro 50–200 Hz、ALS 5–10 Hz、prox 5 Hz；注意 48 KB/通道 ring 足够。 | `sweet-sensors-test` 能读出来；数值/延迟合理；无丢帧/无忙等（100 Hz 用 sleep 5–10 ms 即可）。 | 1 天 |
| **S5 虚拟 HID 服务** | 编译用户态 daemon（iOS 16 SDK，同 HAL 工具链）用 `IOHIDVirtualServiceClientCreateWithCallbacks`/`DispatchEvent` 发布：ALS 0xFF00/4、prox 0xFF00/8、accel 0xFF00/3、gyro 0xFF00/9（mag 0xFF00/0a 后做）；HID 描述符照 K90；`Built-In=true`+`DeviceUsagePairs`；`ReportInterval` µs；daemon 经 launchd job 起（root 镜像加 plist + bin）；先于/并行于 SpringBoard 起。 | iOS 里可见新 HID 服务（可用 HakiOS 现有 IOHID 枚举工具/dmesg `AppleSPUHIDDriver` 日志：`AppleSPUHIDDevice ... usagePage 0xFF00 usage 3`）；`inject.c` 的 IOHID 辅助函数可复用；SpringBoard 不崩。 | 1.5–2.5 天 |
| **S6 CoreMotion / 自动旋转 / 自动亮度验证** | 用 `CMMotionManager` 小工具（或系统指南针/水平仪/地图）；长按/旋转；ALS：自动亮度开关 + 手遮住光感；prox：通话/息屏？；DeviceMotion（SPU 52 字节 0xff0c/0x0005 + `AppleSPUHIDDevice` 内建）按 K90 方案做，若 iOS16 不同则查 dyld cache。 | 原始 accel/gyro 数值正确（静止 ~1 g、旋转方向对）；自动旋转生效；自动亮度随光照变化；prox 事件到达；`CMDeviceMotion`（如可行）能 roll/pitch/yaw。 | 2–4 天（高风险） |
| **S7 指纹（另案）** | 屏下光学指纹：模组、TEE、SPI/I2C、Secure Enclave 类信任链；HakiOS 无先例。不排入。 | — | 另估 |

**S 系列合计**：S0–S5 ≈ **7–10 人日**（不含 S6 的调试/失败重试）；到 S6 约 **10–16 人日**；若 iOS 16 SPU/DeviceMotion 不通，自动旋转/亮度仍可先用原始 HID（K90 记录表明 CMMotionManager 原始量与自动旋转不需要 SPU provider）。

---

## 6. 风险、未知与红线

- **红线**：不写 boot/system/super；一切 `fastboot boot` + TWRP；PMIC 只读。本计划不要求任何 PMIC 写（AW8697 供电假设常开；若 H2/H3 发现必须给 `vdd_hap_boost` 上电，只能先查 bootloader 是否已开/用读取确认，写 PMIC 需用户单独授权）。不改旧补丁上下文，只用 0188+。本文件未执行任何上机/构建/提交。
- **AW8697**：GPIO60/61 是否外部上拉；GPIO 72 复位极性与时序沿用 apollo（高-低 5ms-高）；马达相位/波形手感是否适合 PDRM00（波形表来自 PDRM00 自己的 ODM 包，理论上匹配）；若读 ID 失败先怀疑供电/复位/上拉，不要动 PMIC。
- **root 固件**：`aw8697_haptic.bin` 尚未确认已在 boot 用的 root 盘 `/fw`；H0 必须核实并重建 root 盘（QEMU HFS 写，不碰系统分区）。HAL 的 `haptic==-2` 重试逻辑需要读 workspace 版本确认（apollo 版本有；我们的可能没有——若没有，必须让节点在 iOS 首次触感前就存在，且驱动要"晚到也能用"→ 建节点在前、芯片 bring-up 在后，HAL 的 open 一定成功）。
- **SLPI**：`slpi.*` 固件未拉取；SLPI PIL 在本项目是**全新**（ADSP 的 `sweet_adsp.c` 是最接近的蓝本，但 SSC 的 memory/rail/QMP/sysmon 参数不同）；kona 的 SLPI 是否会被 TZ 拒绝（PAS 12 权限）、QMP AOP 是否允许第二路、RPMh vdd/vddio 是否要 vote，均未知 → 先做 S0/S1 探针验证，不要先写上层。传感器型号未定（不影响 SSC 路线）。
- **iOS 16**：K90 证据来自 iOS 26.6.2；iOS 16 的 AppleSPU/CoreMotion/HID 虚拟服务行为、`CMWakeGestureManager` 是否要求 0xff0c/3、`IOHIDVirtualServiceClient` 是否可用（apollo 的 `inject.c` 在 iOS 16 上已用 `IOHIDVirtualServiceClientCreateWithCallbacks` 发触摸/按键，说明 API 可用 ✅，见 `inject.c:781-814, 953-1043`）需要 S0 核实。`DeviceMotion` 是最不确定项。
- **网络**：外网 raw 抓取失败（ECONNRESET/rc=35），K90 细节来自搜索摘要；S0 需换网络/代理 clone 核实。

---

## 7. 关键文件与行号索引

**PDRM00 DTS（`device-report/fdt.dts`）**
- `i2c@a8c000` + `aw8697_haptic@5A`：28036-28063（节点 28053-28062；reset 28056、irq 28057、device_id 28059、pinctrl-0 28061）
- `aw_haptics` / `aw_irq_gpio_default`：16475-16492
- `qcom,haptics@c000`（PMIC LRA）：4741-4753；`regulator-haptics-boost`：32795-32802
- `qcom,glink`：6809；`dsps`：6872-6900；`qcom,slpi_qrtr`：6883-6887；`qcom,smp2p-dsps`：16940-16960；`qcom,ipcc@408000`：5635-5643；`qcom,qmp-aop@c300000`：6973-6987
- `qcom,ssc@5c00000`：7721-7748；`qcom,msm-ssc-sensors`：7750-7756；`pil_slpi_region@90600000`：33639-33644
- `oplus_sensor`：33306-33410
- `qcom,qupv3_1_geni_se@ac0000`：27955-27964

**本仓库（`hackios-pdrm00`）**
- `notes/M10-firmware-source.md`（固件 sha256/来源）、`notes/M11-audio-plan.md`（HAL/Actuator/音频现状）、`notes/M5-touch.md`（SE13 失败 → bit-bang 经过）、`notes/next-session.md`（当前构建/上机流程）
- `device-report/fdt.dts`；`research/fw-pdrm00/haptic/*`（`aw8697_haptic.bin` 5,765 B）；`research/fw-pdrm00/pull-log.txt`（modem `/image` 清单）
- `hal/audio_plugin.c`（Actuator：26-28、220、976-1006、1026；open `/dev/hakios-haptic` 997）、`hal/README.md`、`research/artifacts/hal/out/HakiosAudio`（md5 f153ff21a8caa9f7e546e2fe9f02ae29）
- `xnu/patches/`（尾 0187；下一个 0188）；`xnu/files` 下 `bsd/dev/sweet_{touch,speaker,geni,adsp,audio}.c`、`bsd/conf/files:109-129`、`bsd/dev/sweet_ufs.c:663-668`（init 序列）
- `/root/work/w3/xnu/bsd/dev/`：`sweet_speaker.c`（SPK_TILE_PA 25；`spk_gpio = ml_io_map` 569；bit-bang 68-253）、`sweet_touch.c`（bb_* 128-330）、`sweet_geni.c`（286 `sweet_geni_setup`）、`sweet_adsp.c`（`root_file` 992、`sweet_adsp_fw_file` 1034、`sweet_adsp_fw_free` 1040；ADSP PIL/QRTR/GLINK/QMP 实现；`IPCC_LPASS 3u` 629；`SMEM_ADSP 2` 303）、`hakios.qmi.c`、`hakios.apollo_qrtr.c`
- 传感器配置：`/root/work/fw-cos13/odmnt/etc/sensor/sensor_config.json`、`/root/work/fw-cos13/odmnt/etc/sensor/config/kona_*.json`、`/root/work/fw-cos13/mnt/etc/sensors/sns_reg_config`、`hals.conf`；vendor 库 `mnt/lib64/{sensors.ssc.so,libsnsapi.so,...}`

**参考树**
- apollo：`/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c`（50,051 B；函数行号见 §3.1）；`userland/src/audio_plugin.c`、`userland/src/inject.c:545-580`、`userland/rc.jobs.haptic`、`rc.jobs.haptic2`
- HakiOS：`/root/work/hakios/src/hakios.audio.c:359`、`src/README.md:28`；`/root/work/hakios/ul/src/{audio_plugin.c,sound_test.c}`
- 外部：`https://github.com/iola1999/hackios-redmi-k90-annibale`（docs 见 §3.3）、`https://github.com/akshaynexus/OneiOS`、`https://github.com/taigrr/apple-silicon-accelerometer`（macimu）
- Linux 对照（S1/S2）：`drivers/remoteproc/qcom_q6v5_pas.c`、`drivers/soc/qcom/qcom_glink_smem.c`、`drivers/soc/qcom/qrtr.c`、`drivers/soc/qcom/sns`/`drivers/soc/qcom/smem_state.c`（主线 kona DTS 的同名 SSC 节点参数一致）

---

## 8. 明日起手清单（建议）

1. **先做 H0 + H1**（0.5–1 天）：只动 `sweet_haptic.c` + 0188 + root `/fw` 加文件；H1 目标只有一个——串口打 `SWEET HAPTIC: chip id 0x97`。这一步不依赖用户，可离线写；等一次 TWRP 窗口顺便验证。
2. H1 过了再 H2/H3/H4；每步一个补丁/一轮上机；H4 用系统触感验证即可，不急着编 `sound_test`。
3. 传感器：**只做 S0**（clone K90 仓 + 拉 `slpi.*` + 查 iOS16 的 AppleSPU/CoreMotion 符号）放在 H 与 BT 调试的等待窗口；S1 等 BT 收尾、用户明确要传感器后再开。
4. 优先级回答：**振动下一项**；**BT 继续优先**（已在 JOIN 门口）；GPU/相机按各自 plan 推进；**传感器不是现在的最优投入**，除非用户明确要自动旋转/自动亮度/指南针。
