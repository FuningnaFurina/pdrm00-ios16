# M14 传感器 S0 前瞻方案 — PDRM00 / iOS 16.7.16（新路径：内核 IOHIDEventService 合成探针）

- 日期：2026-12-30 晚
- 作者：子代理 `sensor-s0-plan`（前瞻调研 + 方案，**未改代码、未构建、未上机、未 commit/push**）
- 范围：传感器子系统（加速度计、陀螺仪、磁力计/罗盘、环境光、距离感应、气压）的 **S0 前瞻**，只到“可落地的 S0 探针设计 + 判定/止损”为止；S1（SLPI/SSC 真实数据）只做影响评估。
- 前置文档：`notes/M14-sensors-haptic-plan.md`（旧计划，283 行，下称「旧计划」）、`notes/M14-haptic-h2-plan.md`（818 行，H2/root31 参考其编号与 boot-arg/日志流）、`notes/next-session.md`。
- 红线（本文件全程遵守，S0 执行时同样）：**不写 boot/system/super**；一切 `fastboot boot` + TWRP；**PMIC 只读**（本 S0 对 PMIC **零访问**）；不改 `/root/work/w3/xnu` 主树、不改仓库 `xnu/patches` 既有补丁；不 commit/push、不触发 CI；镜像只读分析。本文件是本次唯一写入。
- 说明：本次只读分析对象是 `/root/work/ios16/stage`（iOS 16.7.16 rootfs）、`/root/work/w3/xnu`、`device-report/fdt.dts`、`research/fw-pdrm00/`、K90 GitHub 文档；**root30/root31 镜像未单独挂载复核**（与 stage 同 iOS 16.7.16 base，结论不受影响；若 root30 里有额外 HakiOS 文件另论）。调研末段 WSL 出现挂起，未影响已取得的静态事实。所有“待上机验证”项均已显式标注。

---

## 0. 结论（TL;DR）

1. **硬件结论复核成立**：`device-report/fdt.dts` 中没有任何 AP 侧 sensor I2C/SPI 子节点；7 条 `status=okay` 的 I2C 总线上只挂 NFC/PMIC/充电/音频/电量计/振动/touch。PDRM00 的 sensor 架构是 `qcom_sensor_see`，加速度/陀螺/磁力/ALS+prox 等全部由 **SLPI（SSC）** 管理（`qcom,ssc@5c00000` 等，见 §2）。**S0 不做 AP bit-bang，真实数据只能走 SLPI/S1（旧计划的 10–16+ 人日判断不因本文消失）。**
2. **新发现（旧计划没有，也是本文的核心增量）**：同路线参考端 **K90**（`iola1999/hackios-redmi-k90-annibale`，SM8750、iOS 26.6.2）已完整证明：**不是 Apple 原生 SPU 驱动，也能靠 0xFF00 私有 HID 传感器页把 accel/gyro/mag/ALS/prox 接到 iOS 的 CoreMotion/CoreBrightness**。合同：accel `0xFF00/3`、gyro `0xFF00/9`、mag `0xFF00/0x0a`、ALS `0xFF00/4`、prox `0xFF00/8`；accel/gyro 靠 `DeviceUsagePairs` + `Built-In=true` 匹配；ALS 走 0xFF00/4 且事件 `0xC000B` 必须是 **double illuminance**；prox 必须 `Placement=1` 且是 top placement，否则 backboardd 会崩。**具体见 §4。**
3. **本机 iOS16 已有条件**：rootfs 为 iOS **16.7.16 (20H392)**；有 `locationd`（CoreMotion daemon，30.9 MB）、`backboardd`、`hidd`、`sensorkitd`、`SensorKitALSHelper`、`/System/Library/HIDPlugins/{AppleSPUAccCompassPlugin,AppleSPUDispCompassPlugin,AppleSPUHIDStatistics,...}`；dyld shared cache 里能搜到 `AppleSPUHIDDriver`、`CLSensorFusionServiceSPU`、`CLSPUHIDDriverInterface`、`IOHIDVirtualServiceClient`、`IOHIDEventSystemClient`、`DeviceUsagePairs`（§3.1）。自定义 XNU **没有** AppleSPU 源码/驱动，但已有可上机工作的 **`IOHIDEventService` 基类 + 事件队列 + `SweetHID.cpp`**（按键/触摸，`SweetHID.cpp:328-428`、`IOHIDEventService.h`），且 `IOHIDEvent.cpp` 已带 **accel/gyro/compass/ALS/prox 事件构造器**和 ALS **double illuminance** 字段写入（`IOHIDEvent.cpp:423-573`、`IOHIDEventStructDefs.h:180-204`、`IOHIDEventFieldDefs.h:87`）。→ **可以完全不写用户态 daemon、不移植 AppleSPU，直接在内核新增 `SweetHIDSensor` 发合成事件做 S0。**
4. **S0 最小可行目标（新旧计划的分界）**：**只做合成事件验证，不做真实读数**——
   - **accel `0xFF00/3`**：重力向量按 4 个方向循环（竖屏/横屏/倒竖/另一横屏），看 **自动旋转**是否翻转；
   - **ALS `0xFF00/4`**：lux 按 5→50→500→2000 循环，写入 `level`+`0xC000B` double lux，看 **自动亮度**是否变化；
   - gyro/mag/prox/气压/DeviceMotion/True Tone **不进 S0**（prox 的 Placement 风险已知，明确不注册）。
5. **推荐路线 A（内核 `SweetHIDSensor`）**：新增 1 个文件 `iokit/Kernel/arm/hid/SweetHIDSensor.cpp`（两个 `IOHIDEventService` 子类 `SweetHIDSensorALS`/`SweetHIDSensorAccel`），`files.arm64` + `KernelConfigTables.cpp` 各 1 处追加；boot-arg `sweetsensor` 分档；日志前缀 `SWEET SENSOR:`。**只写 1 个 patch**（建议 `0203-sweet-hid-sensor-s0.patch`；H2 0197–0199、WiFi 随后，不占其编号；以 lead 编号表为准）。**S0 不碰 PMIC、不加载 SLPI 固件、不写任何分区。**
6. **工作量**：S0-A（合成探针）约 **2–3 人日**（一轮通过 2.0–2.75；若需隔离构建 2–3 轮则 2.5–3.5 人日）；S0-B（TWRP 只读拉 `slpi.*`+persist，确认固件存在/版本/候选芯片）**0.5 人日**，可与 S0-A 并行/顺带做。S0 总计约 **2.5–3.5 人日**（隔离轮至 4.0）。
7. **判定/止损（详见 §5）**：S0-A 的“客户端能 open”是**必要**证据，“系统行为可见变化（自动旋转/亮度）”是**充分**证据；两者都达到 → **GO S1**（SLPI 数据可走同一 `SweetHIDSensor` 派发，预计省 2–4 人日）；两轮内无任何客户端 open → 先做 fallback 路线 B（用户态 `IOHIDVirtualServiceClientCreateWithCallbacks`；apollo `inject.c` 已在 iOS16 验证 touch/keys 可用），仍无信号则 **STOP**，不要拿 10–16 人日去赌 SLPI；注册即 panic/respring → 立即停、保留串口日志、先隔离 accel/ALS。
8. **优先级不变**：H2/root31 与 BT 仍是主线；**S0 是主线之外的小成本信息探针**，建议排在 H2 合并后的空档/空闲设备窗口，不能打断 H2/BT；真实传感器功能（S1+）在 S0 通过且用户明确需要自动旋转/自动亮度后再排。旧计划 `:283` 的“传感器不是现在的最优投入”仍成立。

---

## 1. 任务、边界与证据来源

### 1.1 本轮问题（lead m00002 / m00046）

- 硬件面：PDRM00 的 sensor 芯片/DTS 节点/中断/电源；内核已有 HID sensor/SweetHID/AppleSPU/IOHIDEventDriver 现状。
- iOS 面：iOS16 传感器数据如何进入系统（IOHIDEvent → IOHIDEventSystemClient → SpringBoard/CoreMotion/CoreBrightness）；rootfs 里的 daemon/kext/插件。
- 先例：SM8250/iOS16 是否有可参考实现；没有时的最小 S0 目标。
- S0 设计：新驱动/用户态服务、patch 编号、boot-arg、日志判据、里程碑/停止条件、工作量/风险（含 PMIC 写授权）、只读探测方案。

### 1.2 证据与核对情况

| 证据 | 位置/命令 | 结论 |
|---|---|---|
| DTS | `device-report/fdt.dts`（grep `lsm6\|bmi2\|ak09\|mmc5603\|tcs37\|tcs34\|icm4\|sns_\|qcom,ssc@\|sensor_arch`） | 无 AP sensor 节点；有 SSC 节点与 `oplus_sensor`（校准信息，非总线） |
| SSC 参数 | `device-report/fdt.dts:7721-7748`、`:7750-7756`、`:33639-33644`；旧计划 §2.3 | pas-id 12、smem-id 424、fw `slpi`、内存 21 MB 等 |
| Android 配置 | `/root/work/fw-cos13/odmnt/etc/sensor/sensor_config.json`（1,679 B） | `sensor_arch=qcom_sensor_see`；registry 在 `/mnt/vendor/persist/sensors/registry/registry` |
| 固件现状 | `research/fw-pdrm00/pull-log.txt`（`/tmp/pull-fwmnt/image` 旧清单）、`/root/work/fw-cos13` | 未拉 `slpi.*`；期望在 modem 分区 `/image/slpi.mdt + slpi.bNN`（约 20–30 文件、数 MB） |
| 自定义 XNU | `/root/work/w3/xnu`（只读）：`iokit/Kernel/arm/hid/`、`iokit/conf/files.arm64:20-23`、`iokit/KernelConfigTables.cpp:70-89` | 有 SweetHID/IOHIDEvent/Queue/UserClient；**无 AppleSPU、无 HID sensor 驱动、无 `/dev` 传感器节点** |
| iOS16 rootfs | `/root/work/ios16/stage`（`SystemVersion.plist` = 16.7.16 20H392）；Extensions/HIDPlugins/usr/libexec；dyld cache `strings -a` + `images.txt` | 有 Apple SPU/HID/CoreMotion 用户态组件与字符串；**具体待上机验证**（§3） |
| 先例 | 旧计划 §3.3（`/root/work/hakios`、`/root/work/unixnu-sheng`、apollo `inject.c`）；K90 文档（GitHub API 拉取，见 §4） | **唯一完整先例 = K90（SM8750/iOS26）**；SM8250/iOS16 无现成实现 |
| 本次未做 | 未改代码/patch、未构建、未上机、未挂 root30、未拉 `slpi.*`、未逐个 clone ios-sweet/ios-umi/instantnoodle-xnu | 对应项在 §7/§8 标为下一步或假设 |

### 1.3 先例检索说明（诚实边界）

- 旧计划 §3.3 已核对：`/root/work/hakios` 无传感器；`/root/work/unixnu-sheng`（SM8550）无传感器；apollo 只有 `userland/src/inject.c:545-580` 的 CoreBrightness `waitForALSArrival` 绕过与 `IOHIDVirtualServiceClient` 触摸/按键注入（旧计划 `:246`；iOS16 可用 ✅）。
- 本次仓库/本地可见的 `ios-sweet`、`ios-sweet-pdx203` 仅有 touch 类补丁（0058 触摸，无 sensor）、README 无 sensor 章节；`/root/work/hakios`、`/root/work/hakios-apollo` 无 sensor 实现。
- 外网检索（GitHub/GitHub API）找到的完整先例只有 K90；`akshaynexus/OneiOS`（iPhone 端口）、`taigrr/apple-silicon-accelerometer` 只是旁证（0xFF00 usage / HID sensor 属性），不是 SM8250/iOS16 实现。
- **结论：没有 SM8250/iOS16 可直接照抄的传感器实现；K90 是唯一完整、但跨 SoC（SM8750、ADSP 不是 SLPI）跨 iOS（26→16）的先例，只能复用其 HID 合同与踩坑，不能复制其固件/ADSP 路径。S0 必须自己验证 iOS16 行为。**

---

## 2. 硬件面（复核旧计划 + 增量）

### 2.1 AP 无 sensor 总线：DTS 复核

- `device-report/fdt.dts` 全文无 `lsm6dso`/`bmi26x`/`ak0991x`/`mmc5603`/`tcs3701`/`tcs3408`/`icm4x6xx`/`sns_*` 节点；候选芯片清单只来自 QTI 配置集（`kona_qrd_lsm6dso.json`、`kona_qrd_bmi26x_0.json`、`kona_qrd_icm4x6xx.json`、`kona_qrd_cct_rear.json` 等），**不是 PDRM00 实测值**。
- 20 个 `i2c@` 节点中 `status=okay` 的只有 7 条，且全部有非 sensor 的子节点：

| 总线（DTS） | 挂载物 | 位置 |
|---|---|---|
| `i2c@984000` | NFC `nq@28` | 旧计划 §2.1 |
| `i2c@988000` | PM8008 PMIC | 同上 |
| `i2c@994000` | mp2650 充电 | 同上 |
| `i2c@884000` | 音频 tfa98xx/ak4376/fsa4480/rtc6226 | 同上 |
| `i2c@888000` | 充电/电量计 da9313/bq27541/rk826 | 同上 |
| `i2c@a8c000` | **仅** `aw8697_haptic@5A`（28053-28062） | `device-report/fdt.dts:28036-28063`（旧计划 `:254`） |
| `i2c@a94000` | touch `s6sy792`/synaptics | 旧计划 §2.1 |

- `oplus_sensor`（`device-report/fdt.dts:33306-33410`，`compatible="oplus,sensor-devinfo"`）列了 `gsensor/msensor/lsensor/psensor/cctrsensor/pickup_detect/lux_aod` 的 `sensor-name`、`bus-number=<5>`、`irq-number=<129>`；这些是 OPPO 旧框架的校准/特性参数，**不提供 DTS 里的 AP i2c 节点/中断**，不构成 AP 直连证据（旧计划已判）。
- 结论：**不要 bit-bang / 不要写 AP I2C 驱动**；AP 没引脚、没时钟、没校准，也拿不到 SSC registry。旧计划 `:192` 的 B 路线判定继续有效。

### 2.2 传感器全在 SLPI/SSC：DTS 节点与参数（旧计划 §2.3 复核）

| 项 | 值（DTS/旧计划） | 位置 |
|---|---|---|
| SSC PIL 节点 | `qcom,ssc@5c00000`，`compatible="qcom,pil-tz-generic"`，`reg=<0x5c00000 0x4000>`，clocks xo | `fdt.dts:7721-7748` |
| pas-id | `0x0c`（12；ADSP 是 2） | 同上 |
| smem-id | `0x1a8`（424） | 同上 |
| firmware-name | `"slpi"` | 同上 |
| 内存 | `memory-region=<0x8e>`；`pil_slpi_region@90600000`（21 MB / `0x1500000`） | `fdt.dts:33639-33644` |
| GLINK | `dsps` 端点，remote-pid 3 | 旧计划 §2.3 / DTS |
| IPCC | client 4（mbox 4，`qcom,slpi_qrtr` net-id 2） | 旧计划 §2.3 |
| sysmon / ssctl | sysmon-id 3 / ssctl-instance-id `0x16`（22） | `fdt.dts:7721-7748` |
| msm-ssc-sensors | `qcom,msm-ssc-sensors` 节点 | `fdt.dts:7750-7756` |
| 传感器子系统配置 | `sensor_arch=qcom_sensor_see`；registry `/mnt/vendor/persist/sensors/registry/registry` | `/root/work/fw-cos13/odmnt/etc/sensor/sensor_config.json` |

> 关键：kona 的 SSC 在 **SLPI**（remote-pid 3），不是 ADSP；K90（SM8750）把 sensor 放 ADSP，所以 K90 的 `annibale_adsp_apps_std.inc` 在 kona 不能照搬；kona 要的是 **SLPI PIL → dsps GLINK → QRTR → SNS_CLIENT**（旧计划 `:191`、`:154`）。这一段是 S1 工作，S0 不碰。

### 2.3 候选 sensor 芯片（待 S0-B/S1 实证）

- 加速度计/陀螺仪：`lsm6dso` 或 `bmi26x`（也可能 `icm4x6xx`；旧计划 `:756`）。**陀螺仪与加速度计可能同一 6 轴 IMU，也可能分离**——K90 是分离（accel 是独立 `sns_accel`，gyro 是 `sns_gyro`）。
- 磁力计：`ak0991x` 或 `mmc5603x`。
- 环境光 + 距离：`tcs3701`（`qti.sensor.wise_light` 也指它）；后置 RGB/flicker：`tcs3408`（`kona_qrd_cct_rear.json`）。
- 气压计：候选表里未见明确气压计；可能无独立气压计或集成在 IMU/SSC 其它服务中；**S0 不涉及**，S1 再查 registry/服务列表。
- PDRM00 实际贴片型号：需读 SLPI registry/固件或 OPPO 内核；配置是“备选清单”，**不阻塞 S0**（S0 只用固定合成数据），**阻塞 S1 的校准/轴映射**。
- OPPO 的 `oplus_sensor` 校准信息（`gsensor@0/1` 等）可作旁证，但 `sensor-name` 数字不可直接当型号。

### 2.4 固件现状（S0-B 的输入）

- `research/fw-pdrm00/pull-log.txt`：上次 modem 分区挂 `/tmp/pull-fwmnt`，`/tmp/pull-fwmnt/image` 下只列了 `adsp.mdt/adsp.b00..b18`、`amss20.bin`、`m3.bin` 等；**没有 `slpi.*`**（旧 pull 脚本只筛 adsp/amss/m3/acdb/a650）。
- 已排除：`/root/work/fw-cos13`（vendor/odm dump）无 slpi；`rfs/{mdm,msm}/slpi` 只是远端文件系统空目录；`/root/work/fw-adsp.tar`（15.9 MB）无 slpi；`research/ipsw-x/iPhone10,3_16.7.16_20H392_Restore.ipsw`（6.17 GB）是 iOS 固件，不含 PDRM00 sensor 固件。
- 预期位置：**设备 modem 分区（FTL，挂载后 `/image/`）的 `slpi.mdt` + `slpi.b00…bNN`**（可能还有 `slpi.elf`）。这是 S0-B 第一要拉的东西（§7）。
- 影响：**S0-A（合成探针）不依赖 `slpi.*`**；**S1 必须拿到 `slpi.*`**。

---

## 3. iOS 16 传感器数据路径与 OS 栈现状

### 3.1 rootfs 实际内容（`/root/work/ios16/stage`，iOS 16.7.16 20H392）

- `System/Library/CoreServices/SystemVersion.plist`：BuildID 87066E3A-4442-11F1-A14D-F16241AA8750；`System/Library/Extensions` 只有 17 项（含 `AppleSPU.kext`、`IOHIDFamily.kext`、`AppleARMBacklight.kext`、`AppleSMC.kext`、`IOTextEncryptionFamily.kext` 等）；**AppleSPU.kext 只有 PlugIns**（`AppleSPULib.plugin`、`GNSSPassthroughLib.plugin` 等），`IOHIDFamily.kext` 只有 `PlugIns/IOHIDLib.plugin`（内含 `hiddtraceutil`）；rootfs 无 kernelcache（自定义 XNU 启动）。
- 用户态关键二进制：`/usr/libexec/locationd` **30.9 MB**（CoreMotion daemon）、`/usr/libexec/sensorkitd`、`/usr/libexec/SensorKitALSHelper`、`/usr/libexec/aggregated`、`/usr/libexec/backboardd`、`/usr/libexec/hidd`；launchd 里有 `com.apple.locationd`、`com.apple.sensorkitd`、`com.apple.SensorKitALSHelper`、`com.apple.aggregated`、`com.apple.backboardd`。
- `/System/Library/HIDPlugins/`（本次已确认存在）：`AppleSPUAccCompassPlugin.plugin`、`AppleSPUDispCompassPlugin.plugin`、`AppleSPUHIDStatistics.plugin`、`IOHIDEventProcessorFilter.plugin`、`IOHIDEventSystemStatistics.plugin`（完整目录清单未逐一核对）。
- dyld shared cache（`System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64*`，多子缓存 `.01`…`.42`）命中：

| 字符串 | 命中情况（只读 `strings -a`） | 解读 |
|---|---|---|
| `AppleSPUHIDDriver` | `.09:15069697`、`.39:38968722`、`.42.dyldlinkedit` 多处符号；另有 `AppleSPUHIDDevice`/`Interface`/`Statistics`、`AppleSPUHIDStatisticsFactory` 等 | iOS16 系统软件里存在 Apple SPU HID 驱动/符号；**不能据此断定有同名 kext 在运行**，但说明该栈不是 iOS26 才出现 |
| `CLSensorFusionServiceSPU` | 5 处（`.05:68090970` 等） | CoreMotion 的 SPU 融合服务类在 iOS16 dyld cache 中 |
| `CLSPUHIDDriverInterface` | 14+ 处（`.05:68208328` 起） | CoreMotion 与 SPU HID 驱动的接口层 |
| `IOHIDVirtualServiceClient` | `.05:10619191`、`.42.dyldlinkedit` | 用户态虚拟 HID 服务 API 存在（apollo 已用） |
| `IOHIDEventSystemClient` | 38 处 | HID 事件系统客户端 |
| `CMWakeGestureManager` | 35 处 | WakeGesture（K90 提到 iPhone18,2 的 0xff0c/3；PDRM00 是否需要/如何适配未核实，不在 S0 范围） |
| `DeviceUsagePairs` | 25 处 | HID 匹配关键属性 |
| `IOHIDEventDriver` / `AppleSPUALS` | **0** | iOS16 没有这些 iOS26 的现成类名；ALS 驱动命名可能不同（`AppleSPUALS*` 不在字符串里） |

- `images.txt`（VA 区间）关键映射：`CoreMotion.framework` `1919ab000-191d8a000`；`CoreBrightness.framework` `1aefdd000-1af188000`；`CoreMotionAlgorithms` `1f6e6b000-1f6e76000`；`SensorKit` `1ef74f000-1ef78c000`；`AppleSPULib` `20a030000-20a036000`；`IOHIDLib` `20a039000-20a04e000`；`AppleSPUAccCompassPlugin` `20a052000`；`AppleSPUDispCompassPlugin` `20a055000`；`AppleSPUHIDStatistics` `20a057000`。
- 可直接用于只读反汇编的工具在 `/root/work/ios16/`：`dscmem.py`、`findimg.py`、`images.txt`（旧计划 `:251-274` 有索引）；WSL 故障后本次未继续反汇编 `locationd`/`CoreBrightness`，故 **iOS16 具体匹配逻辑（0xFF00/3、0xFF00/4）来自 K90 iOS26 的同构推断，标为待验证**（§9）。

### 3.2 自定义 XNU 已有 HID 基础（可直接复用的“成功代码”）

- `/root/work/w3/xnu` 无 AppleSPU 源码；`iokit/Kernel/arm/hid/` 下有 Apple IOHIDFamily 头文件 + 自写/移植源：`SweetHID.cpp`（567 行）、`IOHIDEvent.cpp`、`IOHIDEventServiceQueue.cpp`、`IOHIDEventServiceUserClient.cpp`、`IOHIDEventService.h`（75 行）；`iokit/conf/files.arm64:20-23` 只编入这 4 个 `.cpp`（`optional iokitcpp`）。
- `SweetHID.cpp` 已实现并上机工作的 `IOHIDEventService` 基类（`OSDefineMetaClassAndStructors(IOHIDEventService, IOService)` 附近 `:40-46`）：
  - `start()`（约 `:49-115`）设置 `Transport`（默认 `"SPU"`）、`Product`、`Manufacturer="Sweet"`、`VendorID=0x05ac`、`ProductID`、`LocationID=ProductID`、`ReportInterval`（默认 10000 µs）、`PrimaryUsagePage`/`PrimaryUsage`、`Built-In=true`、`DeviceUsagePairs`（由两个虚拟 getter 构造单 pair）、`HIDServiceSupport=true`、`IOUserClientClass="IOHIDEventServiceUserClient"`。
  - `open()` `:119-134`（记录 client，打印 `SWEET HID: %s open by %s -> %d`）；`handleOpen` `:142`；`dispatchEvent(event, options=0)` `:206-223`（设 senderID、锁内快照 `_clients`、逐个 `action(client,this,context,event,options)`）；`copyEvent` 等返回 NULL；`setProperties` 不处理；getters `getPrimaryUsagePage` `:251`、`getPrimaryUsage` `:257`、`getTransport` `:263`、`getProduct` `:269`、`getVendorID` `:275`、`getProductID` `:281`、`getReportInterval` `:287`；`newUserClient` `:293-330`（只接受 `kIOHIDEventServiceUserClientType`，建 `IOHIDEventServiceUserClient` 队列）。
  - 子类范例 `SweetHIDButtons` `:328-357`、`SweetHIDTouch` `:359-376`；`SweetHIDButtons::start` `:383-399`（`PE_parse_boot_argn` → `IOTimerEventSource::timerEventSource` → `_hidWorkLoop->addEventSource(fTest)` → `setTimeoutMS` → `registerService()`）；`testFired` `:414-428`；`SweetHIDTouch::start` `:430-456`（`setProperty("DisplayIntegrated", kOSBooleanTrue)`、`SurfaceWidth` 等示例）。
  - 现成日志格式：`SWEET HID: <product> open by <client> -> <n>`、`SWEET HID: key ...`；C 入口 `sweet_hid_key`/`sweet_hid_touch`（`sweet_touch.c:35,197,202` 使用）。
- 事件 API（`IOHIDEvent.h` / `.cpp`）：
  - `accelerometerEvent(timeStamp, IOFixed x,y,z, IOHIDMotionType type=0, IOHIDMotionPath subType=0, UInt32 sequence=0, IOOptionBits options=0)`（`IOHIDEvent.h:150-158`；`IOHIDEvent.cpp:423-445`）；gyro `160-167`；compass `169-177`；`ambientLightSensorEvent(timeStamp, UInt32 level, UInt32 ch0..ch3=0, IOOptionBits options=0)`（`IOHIDEvent.h:193-200`；`IOHIDEvent.cpp:495-521`）；带 colorSpace 的重载 `202-209`；`proximityEvent` `211-215`（`IOHIDEvent.cpp:554-573`）。
  - 事件类型常量：ALS=12、Accel=13、Prox=14、Gyro=20（`IOHIDEventTypes.h:94-118`）。
  - `setIntegerValue` `IOHIDEvent.cpp:1508-1515`、`setFixedValue` `:1517-1525`、`setDoubleValue(key, IOHIDDouble value, IOOptionBits)` `:1527-1535`；**无 `setFloatValue`**。
  - ALS 扩展结构：`__IOHIDAmbientLightSensorEventData` 含 `IOHIDDouble colorTemperature; IOHIDDouble illuminance;`（`IOHIDEventStructDefs.h:180-204`）；`IOHIDEventGetSize(type)` 对 ALS 返回扩展大小（`IOHIDEventMacroDefs.h:8447+`）；`_IOHIDAmbientLightSensorSetFieldsAsDoubleMacro` 在 `IOHIDEventMacroDefs.h:1293-1337`（field `kIOHIDEventFieldAmbientLightSensorIlluminance` 写 `illuminance`）。
  - 字段号（`IOHIDEventFieldDefs.h`）：ALS ColorSpace 78、ColorComp2/1/0 79/80/81、RawChannel0..3 82–85、Level 86、**Illuminance 87（即 0xC000B）**、BrightnessChanged 88、ColorTemperature 89；Accel X/Y/Z 52–54、Type/SubType/Sequence 55–57；Gyro 199–205；Compass 168–174；Prox Level 277、DetectionMask 278、ProxType 279、Probability 280。`IOHIDEvent.h:37` include `IOHIDEventTypes.h`，后者再 include `IOHIDEventFieldDefs.h`，所以包含 `IOHIDEvent.h` 即可用这些常量。
- **结论**：内核已有“发事件 + 被 backboardd/HID 事件系统消费”的完整通路（按键/触摸已验证）；传感器事件类型/字段也已在同一份 `IOHIDEvent.cpp` 中移植。缺的只是 **(a) 0xFF00 usage 的 sensor 服务、(b) 正确的字段/属性**——这正是 S0-A 要补的。

### 3.3 数据进入系统的两种候选路线

| 路线 | 做法 | iOS16 证据 | 成本/风险 | 定位 |
|---|---|---|---|---|
| **A. 内核 `IOHIDEventService` 直接合成**（本文推荐） | 新增 `SweetHIDSensorALS`/`SweetHIDSensorAccel`（`IOResources` 匹配）；timer 里 `IOHIDEvent::ambientLightSensorEvent/accelerometerEvent` → `dispatchEvent` | `SweetHIDButtons/Touch` 已上机；基类 `HIDServiceSupport`/`DeviceUsagePairs`/`Built-In`；ALS/Accel 事件构造器与 double 字段在本树 | 1 新文件 + 2 处注册；无用户态/rootfs 改动；若 iOS16 sensor 客户端不认内核精简服务则失败 | **S0 首选** |
| B. 用户态虚拟 HID 服务 + 内核字符设备 | 内核 `/dev/sweet-sensors`（或共享内存）→ 用户态 daemon（`IOHIDVirtualServiceClientCreateWithCallbacks` + `IOHIDVirtualServiceClientDispatchEvent`）发 0xFF00 服务 | apollo `inject.c` 在 **iOS16** 用该 API 发 touch/keys 成功（旧计划 `:246`）；K90 `input26` 在 iOS26 用同一路线跑通全部 sensor；iOS16 dyld cache 有 `IOHIDVirtualServiceClient` | 需用户态程序 + rootfs/启动集成 + 内核通道；旧计划 S4/S5 约 3–4 天；但比内核精简服务更接近 K90 已验证形态 | **S0 fallback / 或 S0-A 失败后的 B'** |
| C. 移植 AppleSPU/SMC 原生栈 | 从 AppleSPU.kext/AppleSPUHIDDriver/AppleSPUALS/CLSensorFusionServiceSPU 逆向并实现 | rootfs 只有 PlugIns；无源码；AppleSPUHIDDriver 等只在 dyld cache 字符串 | 极大（>SLPI）；无先例 | 不做 |
| D. 复用 ColorOS HAL / sensor HAL | bionic `sensors.ssc.so` + protobuf over SSC | 旧计划 `:193` | 不可行（bionic/HIDL、依赖 SSC） | 不做 |

**为什么推荐 A 而不是先做 B**：
- A 复用已上机工作的 `SweetHID` 基类与 `IOHIDEvent` 代码，改动最小（1 个新 `.cpp`），不需要 rootfs 集成、不需要用户态签名/权限；最快回答“iOS16 的 CoreMotion/CoreBrightness 会不会消费 0xFF00 合成事件”。
- K90 的 `input26` 是用户态虚拟 HID，但 K90 的 `CLSensorFusionServiceSPU`/FastPath 仍能消费其事件（K90 p14 明确：FastPath selector 0/1 有调用，事件靠虚拟事件回调送达；selector 2 未出现）；说明**是否用户态不是决定因素，usage/属性/事件字段才是**。A 与 B 在 IOHIDEventSystem 看来都是 `HIDServiceSupport=true` 的 IOHIDEventService（A 是内核注册，B 是虚拟服务），A 值得先试。
- 若 A 失败，最可能的差异点是内核精简 `IOHIDEventService` 与 Apple 原生服务的匹配/property/FastPath 差异；B 可作为 fallback，且 A 的字段/属性结论直接复用。**不要 A、B 同时上，避免归因困难。**

### 3.4 明确不存在/不要找的东西

- 没有 `/dev` 传感器节点、没有 `/dev/sweet-sensors`、没有 `sweet_sensor` 驱动、没有 AppleSPU/AppleSPUHIDDriver 源码、没有 `IOHIDEventDriver`/`AppleSPUALS`（字符串 0）、没有可用 AP I2C。
- `/usr/libexec/locationd` 目前不读我们的任何节点；S0 不改它。
- 不需要 `/System/Library/Extensions` 改 rootfs；S0 只改内核镜像（RAM 盘启动）。

---

## 4. 先例：K90（SM8750、iOS 26.6.2、XNU 12377）能抄的与不能抄的

> 仓库：`https://github.com/iola1999/hackios-redmi-k90-annibale`（pin `47b4d9e555854e94edf87a1749736ef3d37ae180`）。
> 已读文档（经 `api.github.com` 拉取；raw/jsdelivr 被 ECONNRESET）：`docs/analysis/2026-11-30-ro-sensor-hid-contract.md`、`...-hid-followup.md`、`...-kernel-services.md`、`...-hid-matching-rules.md`、`...-k90-sensor-inventory.md`、`...-brightness-capabilities.md`、`...-smc-sensor-dispatcher.md`、`2026-12-01-rca-p14-sensors-last-mile.md`、`2026-12-21-p14-device-motion-spu.md`、`2026-12-27-wave5-truetone-color-als.md`。

### 4.1 HID 合同（iOS26 已实证；S0 按此填，iOS16 待验证）

| 传感器 | HID usage page/usage | 事件类型 | 关键字段 | 消费方匹配（K90 反汇编/实录） |
|---|---|---|---|---|
| 加速度计 | `0xFF00 / 0x03` | 13（Accelerometer） | `0xD0000/1/2` = X/Y/Z，16.16 fixed；type 字段 0；`0xD0003/4/5` motionType/subType/sequence | CoreMotion `CLAccelerometer::openHidDevice`：`0x30000FF00`（page 0xFF00, usage 3）；match dict `{Built-In: true}`（+ 可选 LocationID = `com.apple.CoreMotion` 的 `IMULocationID` 偏好）；`IOHIDServiceClientConformsTo` 只查 `DeviceUsagePairs`，不查 PrimaryUsage |
| 陀螺仪 | `0xFF00 / 0x09` | 20（Gyro） | `0x140000/1/2` = X/Y/Z 16.16 fixed | CoreMotion `CLGyro`：`0x90000FF00` |
| 磁力计/罗盘 | `0xFF00 / 0x0A` | Compass | 见 K90 contract | 原生由 `AppleSPUHIDDriver` 的 compass 分发；虚拟服务也支持（本轮 S0 不做） |
| 环境光 ALS | `0xFF00 / 0x04` | 12（ALS） | **`0xC000B` = double illuminance（lux）**；`0xC0006` ColorSpace（颜色 ALS 才要=1 CIE XYZ）；`0xC0007..9` X/Y/Z；`0xC000A` 是派生量，**旧实现错写 0xC000A 导致不生效**；`level`（0xC000? 对应 Level 86）单独不够 | `CoreBrightness` `BLControl`：match 列表 `0xFF00/4` 或 `0x20/0x41`；`CBABModuleiOS` 只认 `0xFF00/4`；`CBRearALSModule` 额外 `Placement==2`；`CBKeyboardBacklightContainer` 也接受 `0xFF00/4`；`0x20/0x41` 需 Built-In=true 且 VendorID=1452 |
| 距离感应 prox | `0xFF00 / 0x08` | 14（Proximity） | near: detectionMask=0x41；far: 0（Level/ProximityType 字段） | backboardd `_proximityServiceWrapper` 匹配 `0xFF00/8`；**要求 `Placement=1`（数值 NSNumber）且为 top placement**；缺失时 backboardd 认为“not top placement”并因 `NSNull applyUIMode:` 崩溃 |

补充属性/匹配注意（K90 followup/kernel-services）：
- `AppleSPUHIDDriver` 是原生 iPhone 内核里通用 accel/gyro/compass 驱动：`Transport=SPU`，自动加 `Built-In=1`；prox 原生驱动 `AppleProxHIDEventDriver` 匹配 `0xFF00/8`，带 `Built-In=true`、`Placement=1`、`Transport=SPU`；ALS 原生 `AppleSPUALS*` 匹配 `0xFF00/4`，带 `Transport=SPU`、`UseAABPlugin=1`、`AutoRateControl=1`；0x20/0x41 仅用于外部 USB ALS。**这些原生服务不在我们的树里，但说明消费方最终只认 IOHIDEventSystem 的 0xFF00 服务，而不是必须由 Apple 驱动创建。**
- **ALS 颜色/True Tone（后续可选，不进 S0）**：`ALSSensorType` 属性=8/9 才启用 color ALS；K90 wave5 用 `ALSSensorType=9` + `Placement=1` + `Orientation=1`，事件写 `0xC0006=1` 和 CIE XYZ `0xC0007..9`、`0xC000B=lux`；`CBALSEvent` 要求 Y=lux。K90 尚未真机验收 True Tone。**S0 不设 `ALSSensorType`、不写 ColorSpace**，只做基本亮度；若未来 iOS16 也需要 `ALSSensorType` 再做一轮属性实验。
- **DeviceMotion（后续可选，不进 S0）**：`0xff0c/0x0005` 虚拟服务 + 52 字节 type-3 vendor-defined 事件（`status=0x0100`、`clientID`、四元数 qx/qy/qz/qw（w 最后）、rotationRate、userAcceleration）；`CLSensorFusionServiceSPU::populateDeviceMotion` 解析；type 4 是旧变体无 userAcceleration。**自动旋转不需要它**（K90 p14：`CLOrientationNotifier` 用 raw accel/gyro；raw accel 67/gyro 62/mag 50 样本即让 SpringBoard+Motions 横屏成功）。S0 只做 raw accel。
- **K90 踩坑（直接可省时间）**：
  1. ALS 必须写 `0xC000B` double lux；旧实现只写 level 或错写 `0xC000A` 不生效。
  2. prox 服务必须 `Placement=1` 且 top；否则 backboardd 崩（`NSNull applyUIMode:`）；**S0 不注册 prox**，以后做必须加数值 `Placement`。
  3. K90 用户态 `IOHIDVirtualServiceClient` 回调队列**不能阻塞**（10004003 timeout / 500 ms 阻塞曾致 crash）；我们的内核 timer 路径无需用户态队列，但 `dispatchEvent` 在 timer/workloop 里，回调必须快，不能 sleep。
  4. `Built-In` 必须是 bool true；`DeviceUsagePairs` 必须写，不能只写 PrimaryUsage。
  5. K90 自己也没核实加速度单位→CoreMotion 的换算/轴符号（文档标注“未验证”）；S0 用标准 iOS 约定（平放 z=-1g，竖屏 y=-1g）先试，若自动旋转方向错/不转，再调轴符号（不调量级）。
  6. K90 的 `annibale_adsp_apps_std.inc`（ADSP）**不可移植到 kona**；K90 的 userland `input26` 服务化形态也与我们的内核路线 A 不同；只有 HID 合同与踩坑可复用。

### 4.2 其他旁证

- `akshaynexus/OneiOS`：每类一个 `AppleSPUHIDDevice`（accel `{0xff00,3}`、gyro `{0xff00,9}`、orientation `{0x20,0x8a}`、compass `{0xff00,0x0a}`）——说明 0xFF00 合同是 Apple 传感器在 HID 层的通用形态；但该项目是 iPhone 端口、不是 SM8250。
- `taigrr/apple-silicon-accelerometer`：macOS 上 HID Sensor page 0x20（accel usage 3、gyro 9，IMU report 22 B）——**不要混淆**：iOS/AppleSPU 用 0xFF00 vendor page，macOS 外设用 0x20；S0 用 0xFF00。
- apollo `userland/src/inject.c:545-580`（CoreBrightness `waitForALSArrival` 5 s 绕过）+ `inject.c:781-814,953-1043`（iOS16 `IOHIDVirtualServiceClientCreateWithCallbacks` 触摸/按键成功）——旧计划 `:246`。这是 B 路线 iOS16 可用的直接证据，也是 S0 失败后的 fallback。

---

## 5. S0 目标、里程碑、判定与止损

### 5.1 S0-A（合成 HID 探针，必须做）目标

- **G1 构建/启动**：含 `SweetHIDSensor.cpp` 的内核镜像构建成功；`sweetsensor` 未置位（或 `=0`）时启动与现状无差异（A/B 基线）；置位时无 panic/无 respring，正常到 SpringBoard。
- **G2 服务注册**：串口出现 `SWEET SENSOR: ALS registered ...` / `SWEET SENSOR: ACCEL registered ...`。
- **G3 被消费**：出现 `SWEET HID: ... open by <client> -> 1`（至少一个 sensor 服务被 iOS 的 HID 客户端打开），且周期日志 `clients=N`（N>0）。
- **G4 行为可见**：accel → 自动旋转翻转（或 CoreMotion 客户端能读到变化）；ALS → 自动亮度随 lux 明暗变化。
- **G5 回归**：按键/触摸/音频/振动（H2 若已合入）/BT/WiFi 日志与行为无回归；无新 panic；关键 boot 阶段耗时无明显增加（timer 10 Hz 很轻）。

### 5.2 S0-B（只读固件/persist 探测，可与 S0-A 并行）目标

- **B1**：TWRP 只读拿到 `slpi.*` 文件清单 + 大小 + sha256，落盘到 `research/fw-pdrm00/slpi/`。
- **B2**：从 `slpi.*`/persist registry 中找到 sensor 服务名与候选芯片型号证据（至少确认 SLPI 固件存在且版本可读）。
- **B3**：若 modem 分区确实无 `slpi.*`，输出“S1 被固件阻塞”的明确结论与替代获取路径（原厂 OTA/固件包/其它分区），不要猜。

### 5.3 判定矩阵（S0-A）

| 结果 | 判定 | 下一步 |
|---|---|---|
| 服务注册 + 客户端 open + 自动旋转/亮度变化（任一 sensor 均算） | **PASS（强）** | GO S1：SLPI 真实数据接入同一 `SweetHIDSensor`，见 §6.10；记录串口/AI 日志/屏幕视频 |
| 服务注册 + 客户端 open（`clients>0`），但行为无变化 | **PARTIAL** | 再给 1 轮调字段/属性/频率（§5.4），仍无变化则记录“iOS16 识别但不执行”并 STOP/或仅当用户强需求再评估 B；不直接开 SLPI |
| 服务注册，但始终无客户端 open（`clients=0`，2 轮构建） | **NO-OPEN** | 走 fallback B（用户态虚拟 HID，1–1.5 天先做最小 ALS 或 accel），B 仍无 open → STOP，暂缓 S1；把“iOS16 匹配差异”写入旧计划 |
| 注册即 panic / respring / 黑屏 | **CRASH** | 立即停：保留串口、按日志定位哪个服务（先 ALS 后 ACCEL 注册顺序）；下一轮只开单个（先 `=2` accel），仍崩则停；禁止在未定位前碰 prox |
| 服务根本没出现 `SWEET SENSOR` 日志 | **NO-BUILD/NO-BOOTARG** | 查 patch 是否进镜像、`KernelConfigTables` 项、`files.arm64`、boot-arg 是否真的传进去；不要误判 iOS 行为 |
| 自动旋转/亮度本来就关闭/锁定导致无变化 | **INCONCLUSIVE** | 先排除测试前置（解锁旋转锁、打开自动亮度、设置白底界面、确认到桌面）；同条件重测一轮；不要当失败 |

**GO S1 的最低条件（建议 lead 采用）**：
- 至少一个 sensor 满足 **C2 + C3**（被 open + 有系统可见行为），且另一个至少 C1/C2；**或**两个都 C2+C3。仅 C2 不足以启动 SLPI（可能是客户端打开了但字段/单位不对，需先修）。
- 若 ALS C2+C3 成功、accel 不成功：自动亮度可作 S1 的第一里程碑（但仍需 SLPI；只是风险更低）。
- 若 accel C2+C3 成功、ALS 失败：自动旋转可作第一里程碑；ALS 另查 `ALSSensorType`/Placement/0xC000B（可能 iOS16 需要不同 property）。
- S0-B 必须给出 `slpi.*` 可获取的结论，否则即使 S0-A PASS，S1 也不能启动。

### 5.4 止损与预算

- **S0-A 时间盒 3.5 人日**（一轮目标 2.0–2.75 d：编码+静态检查 0.75 d、构建/上机 1.0–1.5 d、分析/报告 0.25–0.5 d；隔离构建最多到 3.5 d）。超过即上报 lead，不默默沉没。
- **测试轮次上限**：同一失败模式最多 2 轮修复（总共 ≤3 次构建）；2 轮后仍无 `open` 或仍无行为 → 按下表止损。
- **STOP 条件（任一）**：
  1. 2 轮构建后所有 sensor 服务 `clients=0`，且 fallback B 也无 open；
  2. 注册 sensor 导致不可恢复 panic/respring，且隔离后仍复现；
  3. S0-B 证实拿不到 `slpi.*` 且无合法获取路径（S1 被固件阻塞）；
  4. 累计花费 >3.5 人日或超过 lead 给的时间窗；
  5. 影响 H2/root31/BT 主线（设备/构建槽冲突）→ 让位于主线，S0 顺延，不算失败。
- **STOP 后动作**：在 `notes/next-session.md` 记录负面结果（含串口、构建、假设）；旧计划“S1 10–16+ 人日”保持，不启动；如未来用户明确要自动旋转/亮度，再从 fallback B 或 SLPI 固件获取开始。

---

## 6. S0-A 设计（可直接实现）

### 6.1 架构

```
（S0：固定合成数据；S1：把下两行输入换成 SLPI 真实采样，派发路径不变）
sweetsensor timer (10 Hz) ──> SweetHIDSensorALS   (0xFF00/0x04, product 0x53)
                          └──> SweetHIDSensorAccel (0xFF00/0x03, product 0x54)
                                   │
              IOHIDEvent::ambientLightSensorEvent(level) + setDoubleValue(illuminance, lux)
              IOHIDEvent::accelerometerEvent(x,y,z,0,0,seq,0)
                                   │ dispatchEvent(event)
              IOHIDEventService 基类（SweetHID.cpp）→ IOHIDEventServiceUserClient 队列
                                   │
              IOHIDEventSystemClient → locationd / CoreMotion、backboardd、CoreBrightness
                                   │
                自动旋转（accel 0xFF00/3） / 自动亮度（ALS 0xFF00/4）
```

### 6.2 改动清单（唯一 patch，建议 `0203-sweet-hid-sensor-s0.patch`）

1. **新增** `iokit/Kernel/arm/hid/SweetHIDSensor.cpp`（约 300 行，两个类；§6.5 骨架）。
2. **`iokit/conf/files.arm64`**：在第 20–23 行的四个 HID 源后追加一行：
   `iokit/Kernel/arm/hid/SweetHIDSensor.cpp optional iokitcpp`
3. **`iokit/KernelConfigTables.cpp`**：在 `AppleARMBacklight` 项（`:85-89`）之后、`#endif`（`:90`）之前，追加两个与 `SweetHIDTouch` 完全同构的 C 字符串数组项（该文件格式是 C 字符串数组，不是 XML；照抄 `:70-79` 的缩进/引号）：

```c
    "   {",
    "     'IOClass'         = SweetHIDSensorALS;",
    "     'IOProviderClass' = IOResources;",
    "     'IOMatchCategory' = SweetHIDSensorALS;",
    "   },",
    "   {",
    "     'IOClass'         = SweetHIDSensorAccel;",
    "     'IOProviderClass' = IOResources;",
    "     'IOMatchCategory' = SweetHIDSensorAccel;",
    "   },",
```

> 放在数组末尾（`AppleARMBacklight` 之后）而不是插在 `SweetHIDTouch` 后，可减少与其它补丁（如果它们也改 `KernelConfigTables`）的上下文冲突；`files.arm64` 同理追加在 HID 四行之后。**不要修改 `SweetHID.cpp` 既有类/函数**；新类只 include `IOHIDEventService.h` 并链接 `SweetHID.cpp` 中的基类实现。若 lead 的补丁序列在 0197–0202 中已改动这两个文件，生成 patch 前先 rebase 到最新集成树。

4. **不新增/不改**：`SweetHID.cpp`、`IOHIDEvent.cpp`、`IOHIDEventService*.cpp/h`、`SweetKeys/SweetTouch`、rootfs、`notes` 之外任何文件。

### 6.3 Boot-arg 与默认值

| boot-arg | 默认 | 取值/说明 |
|---|---|---|
| `sweetsensor` | `0`（关） | bitmask：`1`=ALS、`2`=ACCEL、`3`=两者；`4`=gyro（保留）、`8`=prox（保留，S0 不实现）。未置位/0 时两个类 `start()` 直接 `return false`，不建 timer、不 register |
| `sweetsensor_hz` | `10` | 事件频率 Hz，clamp 1–50；`fTimeoutMs = 1000/hz`（默认 100 ms） |
| `sweetsensor_ms` | `3000` | 换档间隔 ms，clamp 500–30000；`fPeriodTicks = ms / timeout`（默认 30 tick = 3 s 一档） |
| `sweetsensor_test` | `1` | `1`=自动循环（ALS 4 档 lux / accel 4 方向）；`0`=静态保持（用于定值观察/慢速亮度） |
| `sweetlux` | `500` | `sweetsensor_test=0` 时 ALS 固定 lux（1–100000） |
| `sweetaxis` | `0` | `sweetsensor_test=0` 时 accel 固定方向索引 0–4（0 竖屏、1 横屏、2 倒竖、3 另一横屏、4 平放） |

**建议上机分档（与构建数平衡）**：
- **首选一轮**：`sweetsensor=3`（默认 `test=1`，accel 3 s/档、ALS 3 s/档）。PASS 可两项一次验证；若 panic，串口会显示崩在 ALS 还是 ACCEL 注册之后。
- 若崩溃/无 open，再隔离：`sweetsensor=2`（仅 accel，风险更低）→ 再 `sweetsensor=1`（仅 ALS）。
- 回归基线：同镜像不传 `sweetsensor`（或 `=0`）启动一次（若 boot-arg 在镜像里固定，则需另一次构建；见 §6.7 说明）。
- **不要**在 S0 设置 `sweetsensor=1` 以外的 gyro/prox 位（`=7` 的 bit4 不实现；`=11` 的 bit8 不实现；日志会显式忽略）。

### 6.4 类设计（属性/回调）

**共同点**：继承 `IOHIDEventService`；`start()` 先解析 `sweetsensor` 判断本类 bit；未置位不调用基类直接 `return false`；调用基类 `start(provider)` 后设置属性/timer，再 `registerService()`；定时器挂在基类 `_hidWorkLoop`（`addEventSource`）；`tick` 用 `IOTimerEventSource::setTimeoutMS(fTimeoutMs)` 自续；事件先 `release()`；日志统一 `SWEET SENSOR:`。

- `SweetHIDSensorALS`
  - `getPrimaryUsagePage() = 0xFF00`、`getPrimaryUsage() = 0x04`、`getProductID() = 0x53`；基类 `getTransport()` 默认 `"SPU"`，`Built-In=true`，`DeviceUsagePairs={{0xFF00,0x04}}`、`PrimaryUsage` 一致（基类自动设置）。
  - `start()` 里在基类 `start` 之后、`registerService` 之前：
    - `setProperty(kIOHIDProductKey, "Sweet ALS")`（便于 open 日志辨认；若 `kIOHIDProductKey` 类型/重载不合，可省，只靠 `SWEET SENSOR` 日志）
    - `setProperty("Placement", (unsigned long long)1, 32)`、`setProperty("Orientation", (unsigned long long)1, 32)`（K90 wave5：`CBALSNode` 读这两项；S0 基本亮度先带 `Placement=1`、`Orientation=1`；**不设 `ALSSensorType`、不设 ColorSpace**）
    - 建 timer、`setTimeoutMS(fTimeoutMs)`、`registerService()`、日志 `SWEET SENSOR: ALS registered (0xFF00/0x04 product=0x53 test=%u hz=%u sweep_ms=%u)`。
  - `tick()`：`idx = fTest ? fSweep : 0`；`lux = fTest ? kSweetLux[idx] : fStaticLux`；`level = lux * 65536u`；构造并派发（见 §6.5）；`fTest` 时每 `fPeriodTicks` 换 `fSweep = (fSweep+1) & 3`；重设 timeout。
- `SweetHIDSensorAccel`
  - `getPrimaryUsagePage() = 0xFF00`、`getPrimaryUsage() = 0x03`、`getProductID() = 0x54`；其余基类默认。
  - `start()`：`setProperty(kIOHIDProductKey, "Sweet Accelerometer")`；timer；`registerService()`；日志 `SWEET SENSOR: ACCEL registered (0xFF00/0x03 product=0x54 test=%u hz=%u sweep_ms=%u)`。
  - `tick()`：`idx = fTest ? fSweep : fStaticAxis`；`(x,y,z) = kSweetG[idx]`；`IOHIDEvent::accelerometerEvent(mach_absolute_time(), x, y, z, 0, 0, ++fSeq, 0)`；`dispatchEvent`；`release()`；换档逻辑同 ALS。
  - 方向表（`IOFixed`，16.16 g）：`0` 竖屏 `(0,-65536,0)`；`1` 横屏 `(-65536,0,0)`；`2` 倒竖 `(0,65536,0)`；`3` 另一横屏 `(65536,0,0)`；`4` 平放 `(0,0,-65536)`。**iOS 约定**：竖屏重力 -Y、平放 -Z；若实测旋转方向相反/不转，先调表符号（K90 自己未核实单位/轴）；`test=1` 默认只用 0–3（竖/横交替），`4` 留给静态平放测试。

### 6.5 代码骨架（供实现者照抄/改写；约 300 行）

```cpp
/*
 * SweetHIDSensor.cpp — S0 synthetic sensor probe (accel 0xFF00/3, ALS 0xFF00/4)
 * 只验证 iOS16 的 HID sensor 接入链；不接真实硬件、不读 SLPI、不写 PMIC。
 * 模式照 SweetHID.cpp:328-428 的 SweetHIDButtons；基类实现在 SweetHID.cpp。
 */
#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <IOKit/IOTimerEventSource.h>
#include <libkern/c++/OSArray.h>
#include <pexpert/pexpert.h>
#include "IOHIDEventService.h"
#include "IOHIDEventServiceUserClient.h"
#include "IOHIDEvent.h"
#include "IOHIDKeys.h"
#include "IOHIDPrivateKeys.h"
#include "IOHIDUsageTables.h"

extern "C" uint64_t mach_absolute_time(void);

#define SWEET_SENSOR_PAGE        0xFF00u
#define SWEET_SENSOR_USAGE_ACCEL 0x03u
#define SWEET_SENSOR_USAGE_ALS   0x04u

static const UInt32 kSweetLux[4] = { 5u, 50u, 500u, 2000u };
static const double kSweetLuxD[4] = { 5.0, 50.0, 500.0, 2000.0 };
/* 0 竖屏, 1 横屏, 2 倒竖, 3 另一横屏, 4 平放；16.16 g */
static const IOFixed kSweetG[5][3] = {
	{ 0, -65536, 0 }, { -65536, 0, 0 }, { 0, 65536, 0 },
	{ 65536, 0, 0 }, { 0, 0, -65536 },
};

static UInt32
sweet_sensor_mode(void)
{
	UInt32 mode = 0;
	PE_parse_boot_argn("sweetsensor", &mode, sizeof(mode));
	return mode;
}

/* ---------------- ALS 0xFF00/0x04 ---------------- */
class SweetHIDSensorALS : public IOHIDEventService {
	OSDeclareDefaultStructors(SweetHIDSensorALS);
public:
	virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
protected:
	virtual UInt32 getPrimaryUsagePage() APPLE_KEXT_OVERRIDE { return SWEET_SENSOR_PAGE; }
	virtual UInt32 getPrimaryUsage() APPLE_KEXT_OVERRIDE { return SWEET_SENSOR_USAGE_ALS; }
	virtual UInt32 getProductID() APPLE_KEXT_OVERRIDE { return 0x53u; }
private:
	static void tick(OSObject *owner, IOTimerEventSource *sender);
	IOTimerEventSource *fTimer;
	UInt32 fTest, fHz, fSweepMs, fTimeoutMs, fPeriodTicks, fTick, fSweep, fStaticLux;
};
OSDefineMetaClassAndStructors(SweetHIDSensorALS, IOHIDEventService);

bool
SweetHIDSensorALS::start(IOService *provider)
{
	UInt32 mode = sweet_sensor_mode();

	if (!(mode & 1u)) {
		IOLog("SWEET SENSOR: ALS disabled (sweetsensor=0x%x)\n", (unsigned)mode);
		return false;
	}
	fTest = 1; fHz = 10; fSweepMs = 3000; fStaticLux = 500; fTick = 0; fSweep = 0;
	PE_parse_boot_argn("sweetsensor_test", &fTest, sizeof(fTest));
	PE_parse_boot_argn("sweetsensor_hz", &fHz, sizeof(fHz));
	PE_parse_boot_argn("sweetsensor_ms", &fSweepMs, sizeof(fSweepMs));
	PE_parse_boot_argn("sweetlux", &fStaticLux, sizeof(fStaticLux));
	if (fHz < 1) fHz = 1; if (fHz > 50) fHz = 50;
	if (fSweepMs < 500) fSweepMs = 500; if (fSweepMs > 30000) fSweepMs = 30000;
	if (fStaticLux > 100000) fStaticLux = 100000;
	fTimeoutMs = 1000u / fHz;
	fPeriodTicks = fSweepMs / fTimeoutMs; if (fPeriodTicks == 0) fPeriodTicks = 1;

	if (!IOHIDEventService::start(provider)) return false;
	setProperty(kIOHIDProductKey, "Sweet ALS");
	/* K90 wave5: CBALSNode 读 Placement/Orientation；S0 基本 ALS 不设 ALSSensorType。 */
	setProperty("Placement", (unsigned long long)1, 32);
	setProperty("Orientation", (unsigned long long)1, 32);
	fTimer = IOTimerEventSource::timerEventSource(this, &SweetHIDSensorALS::tick);
	if (!fTimer || _hidWorkLoop->addEventSource(fTimer) != kIOReturnSuccess) {
		IOLog("SWEET SENSOR: ALS timer setup failed\n");
		return false;
	}
	registerService();
	IOLog("SWEET SENSOR: ALS registered (0xFF00/0x04 product=0x53 test=%u hz=%u sweep_ms=%u)\n",
	    (unsigned)fTest, (unsigned)fHz, (unsigned)fSweepMs);
	fTimer->setTimeoutMS(fTimeoutMs);
	return true;
}

void
SweetHIDSensorALS::tick(OSObject *owner, IOTimerEventSource *sender)
{
	SweetHIDSensorALS *self = (SweetHIDSensorALS *)owner;
	UInt32 idx = self->fTest ? self->fSweep : 0u;
	UInt32 lux = self->fTest ? kSweetLux[idx] : self->fStaticLux;
	IOHIDDouble luxD = self->fTest ? kSweetLuxD[idx] : (IOHIDDouble)self->fStaticLux;
	IOHIDEvent *ev = IOHIDEvent::ambientLightSensorEvent(mach_absolute_time(),
	    lux * 65536u, 0, 0, 0, 0, 0);

	if (ev) {
		/* 必须写 0xC000B double illuminance；level 单独不够（K90 踩坑）。 */
		ev->setDoubleValue(kIOHIDEventFieldAmbientLightSensorIlluminance, luxD, 0);
		self->dispatchEvent(ev);
		ev->release();
		IOLog("SWEET SENSOR: ALS tick idx=%u lux=%u clients=%u\n",
		    (unsigned)idx, (unsigned)lux,
		    (unsigned)(self->_clients ? self->_clients->getCount() : 0));
	}
	if (self->fTest) {
		if (++self->fTick >= self->fPeriodTicks) {
			self->fTick = 0; self->fSweep = (self->fSweep + 1u) & 3u;
		}
	}
	sender->setTimeoutMS(self->fTimeoutMs);
}

/* ---------------- ACCEL 0xFF00/0x03 ---------------- */
class SweetHIDSensorAccel : public IOHIDEventService {
	OSDeclareDefaultStructors(SweetHIDSensorAccel);
public:
	virtual bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
protected:
	virtual UInt32 getPrimaryUsagePage() APPLE_KEXT_OVERRIDE { return SWEET_SENSOR_PAGE; }
	virtual UInt32 getPrimaryUsage() APPLE_KEXT_OVERRIDE { return SWEET_SENSOR_USAGE_ACCEL; }
	virtual UInt32 getProductID() APPLE_KEXT_OVERRIDE { return 0x54u; }
private:
	static void tick(OSObject *owner, IOTimerEventSource *sender);
	IOTimerEventSource *fTimer;
	UInt32 fTest, fHz, fSweepMs, fTimeoutMs, fPeriodTicks, fTick, fSweep, fStaticAxis, fSeq;
};
OSDefineMetaClassAndStructors(SweetHIDSensorAccel, IOHIDEventService);

bool
SweetHIDSensorAccel::start(IOService *provider)
{
	UInt32 mode = sweet_sensor_mode();

	if (!(mode & 2u)) {
		IOLog("SWEET SENSOR: ACCEL disabled (sweetsensor=0x%x)\n", (unsigned)mode);
		return false;
	}
	fTest = 1; fHz = 10; fSweepMs = 3000; fStaticAxis = 0; fTick = 0; fSweep = 0; fSeq = 0;
	PE_parse_boot_argn("sweetsensor_test", &fTest, sizeof(fTest));
	PE_parse_boot_argn("sweetsensor_hz", &fHz, sizeof(fHz));
	PE_parse_boot_argn("sweetsensor_ms", &fSweepMs, sizeof(fSweepMs));
	PE_parse_boot_argn("sweetaxis", &fStaticAxis, sizeof(fStaticAxis));
	if (fHz < 1) fHz = 1; if (fHz > 50) fHz = 50;
	if (fSweepMs < 500) fSweepMs = 500; if (fSweepMs > 30000) fSweepMs = 30000;
	if (fStaticAxis > 4) fStaticAxis = 0;
	fTimeoutMs = 1000u / fHz;
	fPeriodTicks = fSweepMs / fTimeoutMs; if (fPeriodTicks == 0) fPeriodTicks = 1;

	if (!IOHIDEventService::start(provider)) return false;
	setProperty(kIOHIDProductKey, "Sweet Accelerometer");
	fTimer = IOTimerEventSource::timerEventSource(this, &SweetHIDSensorAccel::tick);
	if (!fTimer || _hidWorkLoop->addEventSource(fTimer) != kIOReturnSuccess) {
		IOLog("SWEET SENSOR: ACCEL timer setup failed\n");
		return false;
	}
	registerService();
	IOLog("SWEET SENSOR: ACCEL registered (0xFF00/0x03 product=0x54 test=%u hz=%u sweep_ms=%u)\n",
	    (unsigned)fTest, (unsigned)fHz, (unsigned)fSweepMs);
	fTimer->setTimeoutMS(fTimeoutMs);
	return true;
}

void
SweetHIDSensorAccel::tick(OSObject *owner, IOTimerEventSource *sender)
{
	SweetHIDSensorAccel *self = (SweetHIDSensorAccel *)owner;
	UInt32 idx = self->fTest ? self->fSweep : self->fStaticAxis;
	IOFixed x = kSweetG[idx][0], y = kSweetG[idx][1], z = kSweetG[idx][2];
	IOHIDEvent *ev = IOHIDEvent::accelerometerEvent(mach_absolute_time(),
	    x, y, z, 0, 0, ++self->fSeq, 0);

	if (ev) {
		self->dispatchEvent(ev);
		ev->release();
		IOLog("SWEET SENSOR: ACCEL tick idx=%u mg=(%d,%d,%d) seq=%u clients=%u\n",
		    (unsigned)idx, (int)(x * 1000 / 65536), (int)(y * 1000 / 65536),
		    (int)(z * 1000 / 65536), (unsigned)self->fSeq,
		    (unsigned)(self->_clients ? self->_clients->getCount() : 0));
	}
	if (self->fTest) {
		if (++self->fTick >= self->fPeriodTicks) {
			self->fTick = 0; self->fSweep = (self->fSweep + 1u) & 3u;
		}
	}
	sender->setTimeoutMS(self->fTimeoutMs);
}
```

实现时注意：
- `getProduct()` 不必 override；用 `setProperty(kIOHIDProductKey, "Sweet ALS")` 覆盖 base 的产品名；若基类 start 在之后又设回，把 `setProperty` 放在基类 `start()` 之后（骨架已如此）。
- 若编译报 `kIOHIDProductKey` 未定义/重载不匹配：删除该行（不影响功能；`SWEET SENSOR` 日志仍可辨识）；`kIOHIDProductKey` 在 `IOHIDKeys.h` 里，SweetHID.cpp 已用。
- 若内核编译因浮点限制报错（`-mno-implicit-float` 等）：`setDoubleValue` 的 double 参数改为用 `static const double` 表（骨架的 `kSweetLuxD` 已是常量表；`fStaticLux` 分支可限定只支持 4 档静态值或改用 IEEE-754 位模式手构，5/50/500/2000 的位模式：`0x4014000000000000` / `0x4049000000000000` / `0x407F400000000000` / `0x409F400000000000`）。先按骨架试，`IOHIDEvent.cpp` 本身已在树中编译，double 传递应可行。
- `_clients`/`_hidWorkLoop`/`dispatchEvent` 在基类为 protected（`SweetHIDButtons` 已用 `_clients`、`_hidWorkLoop`）；若访问报错，检查 `IOHIDEventService.h` 的访问级别，用基类提供的公开方法替代（但预计可用）。
- `tick` 期间不要做慢操作（`IOLog` 10 Hz×2 可接受；若串口太吵，改为换档时+每 1 s 打一行，判据取 `clients` 与 lux）。
- 两个类都按 10 Hz 各发事件（共 20 event/s）；默认 `ReportInterval=10000` µs 与之一致。若想更贴近 K90 raw accel（~6.7 Hz 也能自动旋转），10 Hz 已足够。
- 若 `sweetsensor_ms` 默认 3000 导致自动亮度调节来不及（iOS 自适应可能滞后），用 `sweetsensor_test=0 sweetlux=...` 或 `sweetsensor_ms=5000` 重测，不必改代码。

### 6.6 日志判据（预期串口行及含义）

| 预期日志 | 含义/判定 |
|---|---|
| `SWEET SENSOR: ALS disabled (sweetsensor=0x0)` / `ACCEL disabled ...` | boot-arg 未开对应位（预期，不报错）；若传入 `=3` 仍只有 disabled → boot-arg 没进 cmdline |
| `SWEET SENSOR: ALS registered (0xFF00/0x04 product=0x53 test=1 hz=10 sweep_ms=3000)` | 服务注册成功（G2） |
| `SWEET SENSOR: ACCEL registered (...)` | 同上 |
| `SWEET HID: Sweet ALS open by <client> -> 1`（基类日志） | 有 HID 客户端打开 ALS；`<client>` 记下（backboardd/locationd/IOHIDEventSystemClient 等） |
| `SWEET SENSOR: ALS tick idx=... lux=... clients=N` | N>0 说明当前有 client；N=0 超过 2–3 s 表示没有消费者（NO-OPEN 信号） |
| `SWEET SENSOR: ACCEL tick idx=... mg=(...) seq=... clients=N` | 同理；seq 递增 |
| 新 panic（`panic(cpu ...)`、`SWEET HID`/`IOHID` 栈） | CRASH：停止；记录最后一条 `SWEET SENSOR` 行判断崩在哪个服务 |
| 缺 `SWEET SENSOR:` 任何行 | patch/config/boot-arg 未生效（不是 iOS 拒绝） |
| 出现 `SWEET SENSOR` 但无 `SWEET HID: ... open` | 服务注册了但 HID 客户端没打开（NO-OPEN） |

提日志命令（PowerShell）：
```powershell
# 按实际轮次文件名替换 root31 / s0a1
Select-String -Path logs\serial-root31.txt -Pattern 'SWEET SENSOR|SWEET HID:.*open|SWEET HAPTIC|panic\(|IOHIDEventService' |
  Select-Object -First 200
# 只看 sensor 相关（含前后文）
Select-String -Path logs\serial-root31.txt -Pattern 'SWEET SENSOR' -Context 2,2
```

### 6.7 构建/上机步骤（实现阶段执行；本次未做）

1. **基线**：以 lead 指定的最新集成树（含 H2 0197–0199、WiFi 数据面 0200–0202 等）为基线；生成 `xnu/patches/0203-sweet-hid-sensor-s0.patch`（如果 H2 尚未落盘，先按当前 `xnu/patches` 尾号顺延，由 lead 最终排序）。
   - 在临时候选树（不是 `/root/work/w3/xnu` 主树）落 `SweetHIDSensor.cpp` + 两处注册；`git diff`/`diff -ruN` 出 patch；`git apply --check` 在集成树上验证。
2. **构建**：复制 `tools\build-m7c12.ps1` → 新构建脚本（如 `tools\build-m7c13.ps1` 或 lead 下一构建名），补丁清单加入 `0203`；boot-arg extra 末尾追加 `sweetsensor=3`（参考 H2 `sweetht=4/5/6` 的加参方式；现有 extra 示例：`sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a`，**不要覆盖**已有项与 H2 的 `sweetht`）。若并行做基线/隔离轮，分别用 `sweetsensor=0`/`=2`/`=1` 生成镜像（每次构建只改这一个参数）。
3. **刷入**：仅 `fastboot boot port\pdrm00\shim\m2-<构建>.img`（不写分区）；按 `tools\round30.ps1` 流程抓串口（`capture-when-present.ps1 -Name root31 -WaitMin 30 -MaxSecs 1800` 或 lead 的下一轮脚本；文件名用新轮次防止覆盖）。
4. **观察项（按顺序）**：
   - 启动到 SpringBoard 是否正常（回归）；串口有 registered/open/clients。
   - **自动旋转**：先解锁方向锁定（控制中心），打开 Photos 或 Safari；设备竖放等待 3–6 s，应横屏；再竖放恢复。`sweetsensor=3` 下 accel 3 s 换一档（竖→横→倒竖→另一横屏→竖…）；记录是否翻转以及方向是否反（若反，改 `kSweetG` 符号后下一轮）。
   - **自动亮度**：设置 → 显示与亮度 → 自动亮度打开；在设置页（白底）观察 3 s 一档的 lux 循环（5→50→500→2000→5）是否引起亮度变化；如变化不明显，换白底页面/Safari 空白页，或用 `sweetsensor_test=0` 固定 lux 对比（需要另一次构建/或下一轮加 `sweetlux` 参数；若 boot-arg 只改一个也能测）。
   - 回归：触摸/按键正常、无 respring、H2/BT 日志照旧（若 H2 已并入）。
5. **证据落盘**：串口日志、构建号/CI 链接、boot-arg、观察结论（旋转/亮度/回归）、屏幕视频（可选）写进 `notes/next-session.md` 与本文件 §8 表（由 lead/执行者更新；本次不写）。

> 说明：boot-arg 是镜像内 cmdline 时，每次改 `sweetsensor`/`sweetlux` 都要重新构建；因此优先一次 `=3` 覆盖两 sensor，只在崩溃/无 open 时才隔离。若 lead 的 runner 支持运行时传 cmdline，则可在同镜像上切换 `sweetsensor=0/2/1/3`，省构建。

### 6.8 实现/上机里程碑

| 阶段 | 内容 | 预估 | 产出/判据 |
|---|---|---|---|
| M0 | lead 审定本方案 + 编号/基线确认；S0-B 并行 | 0.25 d | 批准记录；slpi 清单 |
| M1 | 写 `SweetHIDSensor.cpp` + 注册 + 生成 patch；静态检查/编译通过 | 0.75 d | `0203` patch；build 成功 |
| M2 | 构建 A（`sweetsensor=3`），上机；串口分析 | 0.5–1 d | registered/open/clients 与屏幕行为；G1–G5 初步 |
| M3 | 若需隔离：构建 B（`=2` 或 `=1`）；复测/调属性或轴符号 | 0.5–1 d | 判定矩阵落一档 |
| M4 | 汇总结论（PASS/PARTIAL/NO-OPEN/CRASH）；决定 GO/STOP；更新笔记 | 0.25–0.5 d | S0 报告 + slpi 结论（若 S0-B 完） |

### 6.9 停止/回滚操作

- 任一轮 panic/respring：不重复刷同一镜像；记录串口；下一轮从 boot-arg 去掉对应 bit（`=2` 仅 accel，或 `=0`）；如果 `=0` 仍有新问题，说明不是 sensor 逻辑而是 patch 集成问题（检查 config 表/`files.arm64`/构建）。
- 不需要写回任何分区；`fastboot boot` 本身不落盘；回滚 = 用上一版镜像/不带 `sweetsensor` 启动。
- 不尝试“先顺手注册 prox 看看”——已知 Placement 崩溃风险；如以后要做，另起独立 S0-prox（需 `Placement=1` 数值属性 + top placement 验证 + 串口确认）并单独预算。

### 6.10 若 S0-A PASS：S1（SLPI）如何受益（只给影响评估，不实施）

- 旧计划 S1+（`:191`、`:223-236`）需要 10–16+ 人日，包含：SLPI PIL/QMP/SMEM/GLINK/QRTR → 内核 QRTR 找 SNS 服务 → protobuf（sns_suid / sns_std_sensor）→ 内核 `/dev/sweet-sensors` → 用户态 daemon（iOS16 SDK，`IOHIDVirtualServiceClient`）→ 虚拟 HID → CoreMotion/ALS。
- 若 S0-A PASS：**真实数据可直接在核内走到同一个 `SweetHIDSensor::dispatchEvent`**，省掉 `/dev/sweet-sensors` 字符设备/共享内存、用户态 daemon 编译+rootfs/启动集成、用户态→内核回环；旧计划 S4/S5 可删/大幅缩减。S1 变为：SLPI PIL→GLINK→QRTR→SNS_CLIENT→accel/ALS（+gyro/mag/prox）解析→`sweet_hidsensor_push()`→现有派发。预计 **约 7–12 人日**（乐观）到 10–15 人日（保守），比旧计划省约 2–4 人日，且风险集中在 SLPI 侧（固件、AUTH、SNS 版本），HID/用户态风险已被 S0 消掉。
- 若 S0-A 仅 PASS-B（必须走 fallback 用户态虚拟服务）：旧计划的 S1 架构/工作量基本不变（10–16+），但 S0 已给出属性/字段合同和 iOS16 行为证据。
- 若 S0-A FAIL（NO-OPEN/CRASH）：**不启动 S1**；传感器整体延后，除非用户明确要求并接受更高风险。
- 后续 S2 备选（均不进 S0）：gyro `0xFF00/9`（自动旋转已由 accel 足够；gyro 用于更稳的融合/游戏）、mag `0xFF00/0a`（需磁力计校准数据，SLPI 侧）、prox `0xFF00/8`（`Placement=1` + top；K90 踩坑）、DeviceMotion `0xff0c/0x0005` 52 字节 type-3（K90 p14）、True Tone 颜色 ALS（`ALSSensorType=9` + CIE XYZ；K90 wave5 在 iOS26 也尚未真机验收）。气压计无候选/无 K90 先例，另评。

---

## 7. S0-B：SLPI 固件 / registry 只读探测（0.5 人日，可并行）

**目的**：在投入 S1 前确认 `slpi.*` 可获取、版本/服务可读，降低“开了 S1 才发现没固件”的风险；不加载固件、不写分区、不碰 PMIC。

**步骤（TWRP，只读）**：
1. 按 `research/fw-pdrm00/pull-log.txt` 的既有挂载方式确认 modem 分区已只读挂到 `/tmp/pull-fwmnt`（先 `mount | grep -iE 'modem|fwmnt'`；若未挂，按 pull-log 里原命令只读挂载；**不要 `mkfs`/不要写**）。
2. `ls -l /tmp/pull-fwmnt/image | grep -iE 'slpi|adsp'`；若路径不同，`find /tmp/pull-fwmnt -maxdepth 2 -iname 'slpi*'`。
3. 拉取（只读复制）：
   ```sh
   mkdir -p /tmp/pull-fwmnt/slpi-out
   ls /tmp/pull-fwmnt/image | grep -i '^slpi' > /tmp/pull-fwmnt/slpi-out/filelist.txt
   for f in $(cat /tmp/pull-fwmnt/slpi-out/filelist.txt); do cp -a "/tmp/pull-fwmnt/image/$f" /tmp/pull-fwmnt/slpi-out/; done
   sha256sum /tmp/pull-fwmnt/slpi-out/slpi.* > /tmp/pull-fwmnt/slpi-out/sha256.txt
   ```
   （若 `/tmp` 是 TWRP tmpfs 空间不足，拉取到 sdcard/可写数据分区只读源；任务红线只针对 boot/system/super 写入，**不要动 modem 分区**；最终归档到 `research/fw-pdrm00/slpi/`。）
4. 候选芯片/服务线索（只读字符串扫描；不保证压缩固件有明文字符串）：
   ```sh
   strings -a /tmp/pull-fwmnt/slpi-out/slpi.* 2>/dev/null | grep -iE 'lsm6|bmi2|ak09|mmc5603|tcs37|tcs34|sns_(accel|gyro|mag|als|prox|light|baro|ambient)|sensor' | sort -u | head -100
   ```
5. persist registry（若 modem 分区外的 vendor/persist 已挂载且只读可读）：检查 `/mnt/vendor/persist/sensors/registry/registry`（或 `/tmp/pull-fwmnt` 对应路径）；`ls -l` 记录存在与大小；能只读 `strings` 则记录 sensor 名称/校准；不做修改。
6. 输出（写入 `notes/next-session.md` 或 S0 报告；本次未执行）：
   - `slpi.*` 文件清单（数量/大小/sha256）、`slpi.mdt` 可读元数据/版本字符串；
   - 候选 sensor 型号证据（命中字符串/服务名）；
   - 结论：`SLPI-OK`（固件+服务可用）或 `SLPI-BLOCKED`（无 `slpi.*`/不可读，附已试路径）。
7. **禁止**：不要向 modem/任何块设备写入；不要 `dd` 回写；不要触发 PIL/加载 SLPI（S1 才做）；不要改分区表；不需要 PMIC。若 TWRP 挂载需要写标志才能读，改用 `mount -o ro` 或先确认已有只读挂载，不要为了读取而写分区（拿不到就记 BLOCKED，回报 lead 另找 OTA 包）。

**对 S0-A 的关系**：S0-B 不依赖内核构建，可在 H2 上机窗口/TWRP 窗口顺带做；S0-A 不依赖 S0-B。二者都完成才做 S1 的 GO/NO-GO。

---

## 8. 优先级、总工作量与交接清单

### 8.1 优先级（与 lead/旧计划一致）

1. **主线不变**：H2/root31（0197–0199）→ BT/WiFi 数据面 → GPU/相机等按各自 plan；**S0 不插入、不抢设备/构建槽**。
2. **S0-B**（TWRP 只读拉 `slpi.*`）可在任意 TWRP 窗口顺带做，0.5 人日，不占构建；建议本周内做，结果决定 S1 是否被固件卡死。
3. **S0-A**（内核合成探针）建议排在 H2 合并后的第一个“空闲设备 + 一次构建”窗口；1 个 patch、1–2 次构建、1–2 次上机；若当前主线紧，可等；若用户明确要自动旋转/自动亮度，则 S0 的性价比最高（比直接 S1 省 10+ 人日风险）。
4. **S1** 仅在 S0-A PASS 且 S0-B SLPI-OK、用户/lead 确认后启动；否则按旧计划“传感器不是现在的最优投入”。

### 8.2 工作量汇总

| 项目 | 人日 | 说明 |
|---|---|---|
| S0-B 只读固件/persist 探测 | 0.5 | 无构建；TWRP 只读；产出清单+SLPI-OK/BLOCKED |
| S0-A 编码+patch+静态检查 | 0.75 | 1 新文件 ~300 行 + 两处注册；参照骨架 |
| S0-A 构建+上机+日志 | 1.0–1.5 | 一轮 1 构建/1 上机；隔离再 +0.5–1 |
| S0 分析/报告/判定 | 0.25–0.5 | 判定矩阵、更新笔记 |
| **S0 合计（含 S0-B 0.5，可与 A 并行）** | **2.5–3.25（一轮）**；隔离轮至 4.0 | 不含排队/CI 等待 |
| S1（若 GO，修订） | 7–12（乐观）～10–15（保守） | 比旧 10–16+ 省 2–4 人日（砍用户态通道） |
| S1（若只能 fallback B） | 10–16+ | 旧计划 §5.2/`:191` 维持 |
| S0 失败成本 | 2.5–3.5 人日 | 换来“iOS16 侧是否可行”的确定答案；避免 10–16 人日盲投 |

### 8.3 交接清单（给执行者/lead）

1. lead 确认：编号（建议 0203；若不可用由 lead 指定）、基线树（含 0197–0202 最新集成）、是否现在做 S0-A / 何时做 S0-B。
2. 实现者按 §6 写 `SweetHIDSensor.cpp` + 两处注册；照 §6.5 骨架；先在临时树编译；出 patch。
3. 构建 A：`sweetsensor=3`（默认 sweep）；`fastboot boot` + 串口；按 §6.6 判据；观察自动旋转与自动亮度；保存日志到 `logs\serial-<轮次>.txt`。
4. 如需隔离：构建 `=2` / `=1`；按 §5.3 判定；最多 3 次构建。
5. 并行/随后做 §7 的 S0-B；记录 `SLPI-OK/BLOCKED`。
6. 把结果填入下表并更新 `notes/next-session.md`；lead 据 §5.3 做 GO/STOP。

### 8.4 S0 结果记录表（待填）

| 轮次/构建 | boot-arg | registered（ALS/ACCEL） | open by（client 名） | `clients` | 自动旋转 | 自动亮度 | 回归/panic | 结论 |
|---|---|---|---|---|---|---|---|---|
| A1（待做） | `sweetsensor=3` | | | | | | | |
| B1（若需） | `sweetsensor=2` | | | | | | | |
| C1（若需） | `sweetsensor=1` | | | | | | | |
| S0-B | — | slpi 文件数/sha | 型号候选 | — | — | — | — | SLPI-OK/BLOCKED |

---

## 9. 风险、假设与开放问题

### 9.1 风险与缓解

| # | 风险 | 影响 | 缓解/应对 |
|---|---|---|---|
| R1 | iOS16 的 CoreMotion/CoreBrightness 不消费我们的内核精简 `IOHIDEventService`（例如要求 AppleSPUHIDDriver/Device 类、或 FastPath copyEvent） | 服务 open 但行为无变化，或无 open | 先查 `open by <client>` 与 clients；K90 的 raw accel 在 iOS26 由虚拟服务成功、FastPath 非必须（p14）；若 iOS16 必须 FastPath/AppleSPUHID* 类，fallback B（`IOHIDVirtualServiceClient`，apollo iOS16 已证可用）；两轮无效即 STOP，不启 S1 |
| R2 | `DeviceUsagePairs`/`PrimaryUsage`/`Built-In`/`Transport` 或 `LocationID` 细节不匹配 | 无 open | 基类已设 pairs/Built-In/Transport=SPU；对照 K90 合同；若 accel 无 open，尝试补 `Placement=1`/调整 LocationID（下一轮）；可用 `dscmem.py` 反汇编 iOS16 `locationd`/`CoreBrightness` 确认（旧计划 `:251-274` 工具） |
| R3 | ALS 属性不匹配（iOS16 是否需要 `ALSSensorType`/其他 key；`Placement` 是否必须） | ALS 无 open/无亮度 | S0 先设 `Placement=1`、`Orientation=1`，不设 `ALSSensorType`；必要时查 `CoreBrightness` 字符串/反汇编；K90 wave5 的 color ALS 合同是 iOS26 的，别一开始就上 `ALSSensorType=9` |
| R4 | ALS 事件字段问题（0xC000B 没生效/需要 `level` 特定编码/需要 ColorSpace） | 客户端 open 但亮度不变 | 已按 K90 踩坑写 `setDoubleValue(0xC000B)` + `level`；若无效，试 `level` 不同编码 / 检查 `IOHIDEventMacroDefs.h:1293-1337` 的写入是否被 `setDoubleValue` 覆盖；必要时直接构造 `__IOHIDAmbientLightSensorEventData`（风险：结构偏移，需对照头文件） |
| R5 | 内核浮点/编译限制（`-mno-implicit-float`、`IOHIDDouble` 转换报错） | 构建失败 | 用 `kSweetLuxD` 常量表；必要时 IEEE-754 位模式或只传 `level` 先测；`IOHIDEvent.cpp` 已编译，double 传递应可行；编译日志定位 |
| R6 | 注册/timer 导致 panic/卡死（workloop 阻塞、空指针、`registerService` 时机） | 上机失败 | 严格按 SweetHIDButtons 模式；`start` 失败检查 timer；`tick` 不 sleep；先 accel（=2）隔离；保留串口、不盲重试 |
| R7 | 测试前置导致假阴性（旋转锁、自动亮度关闭、屏幕未点亮/自动锁屏、Settings 页面不旋转） | 误判 | 测试清单（§6.7）：解锁旋转锁、开自动亮度、用 Photos/Safari、保持屏幕唤醒；行为观察与客户端 open 分开判定；INCONCLUSIVE 不计失败 |
| R8 | iOS16 无 `AppleSPUHIDDriver` 实际 kext/相关客户端弱化（字符串存在≠运行） | 消费链路可能不同 | S0 用实测 `open/clients` 回答；如 no-open 走 fallback B；`AppleSPUHIDDriver` 字符串命中只作“Apple 栈存在”旁证，不当结论 |
| R9 | SLPI 固件缺失/读不到（S0-B BLOCKED） | S1 无法开始 | S0-B 先做；若 BLOCKED，保留 S0-A 结果但 S1 挂起；寻找 OTA/其它来源，不猜不写 |
| R10 | patch 与 H2/WiFi 补丁冲突（同改 `files.arm64`/`KernelConfigTables.cpp`） | 构建失败 | 只追加末尾、不改既有上下文；基于最新集成树生成；编号让位/顺延由 lead 定；先 `git apply --check` |
| R11 | 范围膨胀（顺手做 prox/gyro/DeviceMotion/True Tone/AppleSPU） | 时间和崩溃风险失控 | S0 明确非目标（§5.2）；prox 已知崩、DeviceMotion/True Tone 是 S2 之后；AppleSPU 不做 |
| R12 | 真实功能仍依赖 SLPI 与 sensor 校准/轴映射（S0 的合成数据不解决） | 自动旋转方向可能不对、S1 还需调轴/单位 | S0 先用 iOS 标准轴符号；轴反转只需改 `kSweetG`；S1 需读 registry/校准；工作量已计入 |
| R13 | 测试污染（sensor 服务影响正常 HID 匹配，导致触摸/按键异常） | 回归失败 | `sweetsensor=0` 基线；sensor 服务只增 0xFF00 pair，不抢 0x0C/0x0D（Consumer/Digitizer）usage；若异常，串口确认后停 |
| R14 | 本次静态分析的假设（iOS16 匹配逻辑未反汇编、root30 未复核、`slpi.*` 未验证） | 计划偏差 | 已标“待验证”；S0-A/S0-B 就是验证步骤；实施前如要更高把握，可先花 0.5 d 用 `dscmem.py` 对 `locationd`/`CoreBrightness` 做只读字符串/反汇编确认（非必需） |
| R15 | PMIC/电源 | 红线 | S0 零 PMIC 访问；传感器供电由 SLPI/TZ 管理，S0 只发 HID 事件不需要供电；若 S1 需要 PMIC 写，另找用户单独授权（旧计划 `:242`） |

### 9.2 明确假设（实施前若被推翻，按对应 fallback）

- **A1**：iOS16 的 `CoreMotion` 原始 accel 与 `locationd` 自动旋转只依赖 HID 0xFF00/3 + Built-In，不要求 AppleSPUHIDDriver 类（K90 iOS26 行为外推；iOS16 dyld cache 有 CLSPUHIDDriverInterface，但可能用于 deviceMotion/FastPath 而已）。
- **A2**：iOS16 `CoreBrightness` 对基本 ALS 接受 `0xFF00/4` + `0xC000B` double lux，`Placement=1`/`Orientation=1` 足够，不必 `ALSSensorType`（K90 wave5 是 color ALS 的 iOS26 合同；iOS16 可能更简单或更严格）。
- **A3**：Android/iOS 事件字段号（0xD0000 等、0xC000B、type 13/20/12）在 iOS16 与 K90 的 iOS26 相同（来自 Apple IOHIDFamily 长期稳定字段；我们自己的 `IOHIDEventFieldDefs.h` 已核对一致）。
- **A4**：`sweetsensor` 通过现有 boot-arg extra 机制传入；如果 runner 不支持，需要另加（同 H2 `sweetht` 做法）。
- **A5**：`slpi.*` 存在于 modem 分区 `/image/` 且可只读拉取（旧 pull 只筛掉了，不代表不存在）。
- **A6**：测试设备可保持解锁/不自动锁屏足够时间（10–30 s）观察旋转/亮度；若不行，用 `sweetsensor_test=0` + 固定值 + 更长窗口分批观察。

### 9.3 开放问题（S0 完成后回答）

1. iOS16 的 `locationd`/`CoreBrightness` 匹配 0xFF00/3、0xFF00/4 的具体字典键（`DeviceUsagePairs`/`PrimaryUsage`/`Built-In`/`Placement`/`ALSSensorType`）——S0-A 的 open/clients/行为给出实测答案；如失败可用 `dscmem.py` 补反汇编。
2. iOS16 是否要求 `AppleSPUHIDDriver`/`AppleSPUHIDDevice` 类注册（或 FastPath copyEvent selector 2）——S0-A 若 NO-OPEN 即暴露此风险；fallback B 验证是否只需用户态虚拟服务。
3. 自动旋转对 accel 轴符号/速率的实际要求——S0-A 实测；K90 自己也没核实单位，S0 是首个在 iOS16 ∈ SM8250 上验证的机会。
4. PDRM00 实际 sensor 型号、SLPI 固件版本、SNS 服务名/版本——S0-B + S1。
5. 气压计是否存在/对应 SSC 服务——S1 查 registry/服务列表；S0 不涉及。

---

## 10. 对旧计划的最小修订建议（本次不改旧文件）

- 旧计划 `:194`“只做自动亮度（ALS）也要 SSC；没有捷径” **对“真实传感器数据”仍然成立**，但需补一句：**S0 可以先不取真实数据，用内核 `IOHIDEventService` 合成事件验证 iOS16 消费链；这是旧计划未覆盖的捷径/止损门。**
- 旧计划 `:196`“要么做完整 A，要么不做” 建议修订为：**先做 S0-A（2–3 人日）判定 iOS16 是否接受 0xFF00 HID 服务；PASS 再做 A/S1。**
- 旧计划 `:200-203` 的“内核 → `/dev/sweet-sensors` → 用户态 daemon”可作为 fallback/备选；若 S0-A PASS，S1 可改为 **内核 SLPI → 直接 `SweetHIDSensor::dispatchEvent`**，砍掉 S4/S5 的用户态通道与 daemon。
- 旧计划 `:246` 关于 iOS16 `IOHIDVirtualServiceClient` 的可用性（apollo `inject.c` 已验证）+ 本次 iOS16 dyld cache 字符串（`AppleSPUHIDDriver`、`CLSensorFusionServiceSPU`、`CLSPUHIDDriverInterface`、`IOHIDVirtualServiceClient` 均存在）可并入。
- 旧计划 `:251-274` 索引/`:283` 优先级：保持“传感器不是现在的最优投入”；本文 S0 只是给 lead 一个低成本可选门，不改变主线。

---

## 11. 关键文件/行号速查

| 事项 | 位置 |
|---|---|
| 旧计划路线对比/结论 | `notes/M14-sensors-haptic-plan.md:187-196`、`:194`、`:196`、`:200-203`、`:242`、`:246`、`:283` |
| DTS：SSC / msm-ssc-sensors / pil_slpi_region | `device-report/fdt.dts:7721-7748`、`:7750-7756`、`:33639-33644` |
| DTS：`i2c@a8c000`（仅 AW8697）/ oplus_sensor | `device-report/fdt.dts:28036-28063`、`:33306-33410` |
| `sensor_config.json` | `/root/work/fw-cos13/odmnt/etc/sensor/sensor_config.json` |
| 自定义 XNU `SweetHID.cpp` | `/root/work/w3/xnu/iokit/Kernel/arm/hid/SweetHID.cpp`（567 行；基类约 `:40-330`；Buttons `:328-357`，start `:383-399`，testFired `:414-428`；Touch `:359-376`，start `:430-456`；`open` `:119-134`；`dispatchEvent` `:206-223`；getters `:251-290`；`newUserClient` `:293-330`） |
| 内核 HID 源注册 | `/root/work/w3/xnu/iokit/conf/files.arm64:20-23` |
| 内核注册表 | `/root/work/w3/xnu/iokit/KernelConfigTables.cpp:70-89`（Buttons 70-74、Touch 75-79、SweetBattery 80-84、AppleARMBacklight 85-89、`#endif` 90） |
| `IOHIDEvent` 构造器 | `IOHIDEvent.h:150-177`（motion）、`:193-221`（ALS/prox）；`IOHIDEvent.cpp:423-573`；`setDoubleValue` `:1527-1535` |
| ALS 结构/字段 | `IOHIDEventStructDefs.h:180-204`；`IOHIDEventFieldDefs.h:78-89`（Illuminance=87=0xC000B）、`:52-57`；`IOHIDEventMacroDefs.h:1293-1337`；`IOHIDEventMacroDefs.h:8447+` |
| `IOHIDEventService` 接口 | `IOHIDEventService.h`（75 行）；`IOHIDEventServiceUserClient.cpp:280,299`、`:417-468` |
| iOS16 rootfs | `/root/work/ios16/stage`（16.7.16 20H392；`System/Library/Extensions`、`System/Library/HIDPlugins`、`usr/libexec/{locationd,backboardd,hidd,sensorkitd,...}`、`System/Library/Caches/com.apple.dyld/`、`images.txt`） |
| 构建/上机参考 | `tools\build-m7c12.ps1`（模板）、H2 boot-arg `sweetht=4/5/6`；`fastboot boot port\pdrm00\shim\m2-<build>.img`；`tools\round30.ps1` + `capture-when-present.ps1 -Name root31 -WaitMin 30 -MaxSecs 1800` → `logs\serial-*.txt` |
| K90 文档 | `docs/analysis/2026-11-30-ro-sensor-hid-contract.md`、`...followup.md`、`...kernel-services.md`、`...hid-matching-rules.md`、`...k90-sensor-inventory.md`、`...brightness-capabilities.md`、`...smc-sensor-dispatcher.md`、`2026-12-01-rca-p14-sensors-last-mile.md`、`2026-12-21-p14-device-motion-spu.md`、`2026-12-27-wave5-truetone-color-als.md`（repo `iola1999/hackios-redmi-k90-annibale` pin `47b4d9e...`） |
| 本次未改 | `xnu/patches`（尾：`0192-sweet-cam-c1.patch`、`0196-sweet-bt-w2-inject.patch`）、`/root/work/w3/xnu` 主树、任何镜像/固件 |

---

## 12. 最终建议（给 lead 的一句话）

**先花 0.5 天做只读 S0-B（拉 `slpi.*`），再在 H2 之后的空档用 2–3 天做 S0-A（内核 `SweetHIDSensor` 合成 accel+ALS 探针，patch 0203，boot-arg `sweetsensor=3`）；PASS 就把真实 SLPI 数据直接灌进同一派发路径（S1 约省 2–4 人日），NO-OPEN 就 fallback 用户态虚拟 HID 或止损——不要在没有 iOS16 实测信号前直接投 10–16 人日做 SLPI。**
