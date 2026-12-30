# M14 Haptic H1：AW8697 上电读 ID 与最小落地设计

- 日期：2026-12-30
- 范围：为 PDRM00（OPPO Reno5 Pro+，SM8250 kona）的 AW8697 振动马达做 **H1 可执行落地设计**，供主代理直接开实现子代理。
- 本次只写本文件；**未改 `w3/xnu`、未构建、未上机、未 commit、未碰手机/USB/CI**。
- 主要依据：`notes/M14-sensors-haptic-plan.md`、`device-report/fdt.dts`、`hal/audio_plugin.c`、`/root/work/hakios-apollo/.../hakios.apollo_haptic.c`、`/root/work/w3/xnu/bsd/dev/sweet_speaker.c`、`sweet_bt.c`、`sweet_audio.c`、`sweet_ufs.c`、`bsd/conf/files`，以及 2026-12-30 对 `root30.img` 的只读查看。

## 0. 结论先行

1. **可做，且 H1 很独立、很小。** 驱动逻辑几乎都在 apollo 的 `hakios.apollo_haptic.c`；唯一需要换掉的是 I2C 传输：PDRM00 不用 apollo 的 GCC/SE11 GENI 初始化，改照 `sweet_speaker.c` 在 **TLMM SOUTH（`0x0f500000`）** 上 bit-bang **SDA=GPIO60 / SCL=GPIO61**；复位是 **GPIO72**，IRQ 是 **GPIO47**。全程不写 PMIC、不投票 RPMh/GCC、不碰 `qcom,haptics@c000`。
2. **H1 最小目标（首个补丁）：**
   - `sweetht=1`：建节点 + 只读探测（**不 pulse reset、不写 AW 控制寄存器**，只读 ID 寄存器 `0x00`）。
   - `sweetht=2`：建节点 + `hardware_reset`（GPIO72：high 5 ms → low 5 ms → high 5 ms）+ 读 ID。
   - 通过判据：串口出现 **`SWEET HAPTIC: chip id 0x97 (aw8697)`**；预期 ID 值就是 **`0x97`**（apollo `AW_CHIPID`，`hakios.apollo_haptic.c:549`）。
3. **不碰 fw 最多到哪一步：** 可到 `sweetht=3` = reset → ID → **`configure()` 全套寄存器初始化**（软复位 `0xaa`、standby、PWM/boost/offset 校准/BEMF、`GLB_STATE=0` 的 standby 检查）。**再往上的真实振动做不了**：apollo 只走 AW8697 的 RAM 波形模式，需要 `aw8697_haptic.bin` 载入芯片 RAM；该文件 5,765 B 已在仓库，但**不在 root30 的 `/fw` 里**（本次只读核实，见 §1.3）。H1 不加载 fw，也不做“简单播放”；先验证 ID 与寄存器链路。
4. **root30 核实：** `/root/work/ios16/root30.img`（最新 root 镜像）的 `/fw` 只有 20 个 ADSP 文件（`adsp.mdt` + `adsp.b00..b18`），**没有 `aw8697_haptic.bin`，也没有 `/fw/network`**。因此 H2（加载波形）前必须先按现有 QEMU/HFS 注入流程做一个新 root（建议叫 `root31.img`）加 `/fw/aw8697_haptic.bin`；**H1 不被它阻塞**。
5. **`/dev/hakios-haptic` 必须 H1 就建，而且要早建：** 当前 workspace 的 HAL 在首次 Actuator write 时 `open("/dev/hakios-haptic")`，失败会把 `haptic` 永久记成 `-2`，**不会重试**（核实 `hal/audio_plugin.c:983,996-1002`，与 M14 原先“apollo 有重试”的猜测不同）。所以 `sweet_haptic_init()` 在 boot-arg 命中时**同步建节点**，bring-up 放线程；H1 的 `d_write` 只把样本丢弃（接受并返回成功），H4 再替换为 `serve` 写入。
6. **补丁号：** 当前 `xnu/patches/` 尾部是 `0189-sweet-bt-w1.patch`（`0188` 已是 apple80211 补丁，M14:173 的“0188”已过时），H1 应追加 **`0190-sweet-haptic-h1.patch`**，不改旧补丁、不 commit。**不需要新增 `.h`**（见 §3.1）；新增文件只有 `bsd/dev/sweet_haptic.c`，另加 `bsd/conf/files` 一行与 `sweet_ufs.c` 两处。
7. **最大风险不是代码，是“芯片到底有没有电 / 哪个振动硬件在干活”。** `aw8697_haptic@5A` 节点**没有 `vdd-supply`**；DT 里唯一的 `regulator-haptics-boost`（`vdd_hap_boost`）是**无 GPIO 的 regulator-fixed**，只被 `qcom,haptics@c000`（PMIC 的 LRA haptics 节点）引用。H1 的 ID 读取就是总闸门：读到 `0x97` 才继续；读不到就做只读诊断，**绝不写 PMIC/SPMI**；若确认必须写 PMIC 才能供电，停下交用户单独授权。

---

## 1. 事实基线与证据（先看这一节再写代码）

### 1.1 DTS：`aw8697_haptic@5A`、GPIO 别名与引脚

`device-report/fdt.dts:28036-28063`（`i2c@a8c000` 及其子节点）：

```dts
i2c@a8c000 {                                   // 28036
    compatible = "qcom,i2c-geni";
    reg = <0xa8c000 0x4000>;
    interrupts = <0x00 0x164 0x04>;
    ...
    pinctrl-names = "default\0sleep";
    pinctrl-0 = <0x29b>;                        // qupv3_se11_i2c_active
    pinctrl-1 = <0x29c>;                        // qupv3_se11_i2c_sleep
    qcom,wrapper-core = <0x293>;
    status = "ok";
    ...
    aw8697_haptic@5A {                          // 28053
        compatible = "awinic,aw8697_haptic";
        reg = <0x5a>;
        reset-gpio = <0x51 0x48 0x00>;          // TLMM, pin 72, flag 0
        irq-gpio = <0x51 0x2f 0x00>;            // TLMM, pin 47, flag 0
        status = "ok";
        qcom,device_id = <0x341>;               // OPPO 设备 id，不是芯片 id！
        pinctrl-names = "default";
        pinctrl-0 = <0x4b6>;                    // aw_irq_gpio_default（只配 GPIO47）
    };
};
```

依据与解码：

| 项 | 值 | 依据（`device-report/fdt.dts`） |
|---|---|---|
| I2C 控制器 | `i2c@a8c000`，reg `0xa8c000/0x4000`，pinctrl `qupv3_se11_i2c_*` | 28036-28050、15703-15734 |
| 从机地址 | 7-bit `0x5a`（写 `0xb4` / 读 `0xb5`） | 28055；apollo `AW_ADDRESS` L491 |
| `reset-gpio` | `<0x51 0x48 0x00>` → **GPIO72**；`0x51` 是 TLMM `gpio-controller`（11744-11752） | 28056、11752 |
| `irq-gpio` | `<0x51 0x2f 0x00>` → **GPIO47** | 28057 |
| 芯片 ID | 读寄存器 `0x00` 期望 **`0x97`**；写 `0xaa` 是软复位（仅 stage 3 configure 才做） | apollo L514、L549；`AW_ID=0x00` |
| `qcom,device_id` | `0x341`，**不要**当成 chip id；判断 AW8697 只看 `0x97` | 28059 |
| 供电属性 | 节点内**无** `vdd-supply` / `vddio-supply` / `vbus-supply` | 28053-28062 全文 |
| pinctrl | `pinctrl-0=<0x4b6>` 只是 **IRQ GPIO47**；**GPIO72 复位脚没有任何 pinctrl 节点** | 16475-16493、28061 |

GPIO 别名与 pinctrl：

- `fdt.dts:34828`：`aw_haptics = "/soc/pinctrl@f000000/aw_haptics";`
- `fdt.dts:34829`：`aw_irq_gpio_default = "/soc/pinctrl@f000000/aw_haptics/aw_irq_gpio_default";`
- `fdt.dts:16475-16493`：`aw_haptics` 下只有 `aw_irq_gpio_default`：`gpio47`，`function="gpio"`，`drive-strength=<2>`（2 mA），`input-enable`，`bias-pull-up`。**没有 reset 72 的 pinctrl**——所以复位脚必须由驱动自己写 TLMM mux/CFG/IO。
- `fdt.dts:14759-14768` 的 `tsif0_sync_active`（`tsif1_sync`，`gpio72`，`function="tsif0_sync"`）与 haptic 无关，不能依赖；它说明 GPIO72 可能有其它功能复用，H1 要显式设为 GPIO 输出。
- `i2c@a8c000` 的 active pinctrl（`fdt.dts:15703-15719`）：`gpio60/61`，`function="qup11"`，`drive-strength=<2>`，`bias-disable`（无内部上拉）；sleep（15721-15734）：`function="gpio"`，`bias-no-pull`。**我们不启用 GENI/SE11，也不做 QUP 时钟投票**；bit-bang 驱动自己把 60/61 重新 mux 成 GPIO（`spk_cfg` 的 cfg 写值天然把 mux 位清 0，见 §3.3）。
- 注意：aliases 的路径写作 `/soc/pinctrl@f000000/...`（phy 地址 0xf000000 是北侧/主 TLMM 的展示路径），但**本机已经工作的 `sweet_touch.c:114-118`（touch 36-39）与 `sweet_speaker.c:25-26`（spk 44-45）都直接 map `0x0f500000` 的 SOUTH tile**，apollo 的 GPIO60/61/129/130 同样用 `TLMM_SOUTH_PHYS = 0x0f500000`。H1 沿用 `0x0f500000`，并且日志里打印读回的 CFG/IO 作自检（读全 0/全 F 就是 tile 错）。引脚 47/60/61/72 都在 1 MiB 映射内：`0xf500000 + 0x1000*72 = 0xf548000`。

### 1.2 供电与 PMIC 只读红线（H1 必须讲清楚）

- `aw8697_haptic@5A` **没有 `vdd-supply`**。DT 无法告诉我们它挂在哪个 rail、由谁使能；H1 也**不能通过写 PMIC 去“上电”**。
- `fdt.dts:32795-32802` 的唯一 boost regulator：

```dts
regulator-haptics-boost {
    compatible = "regulator-fixed";
    regulator-name = "vdd_hap_boost";
    startup-delay-us = <0x3e8>;     // 1000 us
    enable-active-high;
    status = "ok";
    phandle = <0x635>;
};
```

  它**没有 `gpio`/`gpio-enable` 属性**（无物理使能脚），也没有 `regulator-always-on` / `regulator-boot-on`（本文件 grep 这两个属性只有 32973 一处，和 haptics 无关）。它是一个“固定/占位” regulator，不能靠它开关 boost。
- 它**只被 `qcom,haptics@c000` 引用**：`fdt.dts:4741-4753`，位于 PMIC 节点 `qcom,pm8150b@3` 下（4706-4707），`compatible="qcom,haptics"`，`reg=<0xc000 0x100>`，`qcom,actuator-type="lra"`，`qcom,vmax-mv=<0xe10>`（3600 mV），`qcom,play-rate-us=<0x1a0b>`（6667 us ≈150 Hz），`vdd-supply=<0x635>`（4752）。**`aw8697_haptic` 节点没有引用 0x635。**
- 解释与处理决策：
  1. H1 假设 AW8697 由**常开 rail / bootloader 已使能的 rail**供电，驱动唯一能做的“上电/释放”动作是 **GPIO72 reset 时序**；在 stage 1 连 reset 都不动，先看 bootloader 留下的状态能否读 ID。
  2. **不写任何 PMIC/SPMI 寄存器、不调 regulator、不写 `qcom,haptics@c000`、不投票 RPMh、不写 GCC/QUP/SE。** 这不是 H1 的省事，而是红线；并且 `vdd_hap_boost` 在 DT 里无 GPIO 可控，也不属于 AW8697 节点。
  3. 不能排除“这台机器的 LRA 实际由 `qcom,haptics@c000` 驱动、AW8697 只是同板兼容节点/未上件/未供电”。所以 H1 的 ID 读取不只是“驱动第一行日志”，而是**判定硬件路线**的闸门；失败时先不要改代码硬冲，转只读诊断（§4.3）。
  4. 若诊断怀疑 rail 没开：只允许**只读**查看（如用 `sweet_spmi.c` 的既有只读 helper 读 PMIC 状态/寄存器、或查 bootloader 的 regulator 状态），并单独向用户报告；任何 PMIC 写都需要用户明确单独授权，H1 不做。
  5. `qcom,haptics@c000` 是另一个硬件路径（PMIC LRA）；H1 不碰它，也不把它作为 fallback 实现。若 AW8697 读不到且确认板子实际走 PMIC LRA，需要另立设计/另请授权。
- “使能内部时钟”怎么办：**apollo 的整套初始化和播放序列里没有任何独立的 clock-enable 寄存器写**；复位释放后芯片 I2C 就应答，`to_standby()` 只是置 `SYSCTRL.bit0=1`（standby），`start_waveform()` 才会清 mode 位。H1 不做 GCC/RPMh/QUP 时钟使能（那是 apollo GENI 路径，PDRM00 不适用），也不引入 datasheet 里未经 apollo 验证的时钟相关寄存器写。所谓“上电序列”在 H1 就是：**保持供电假设 → 释放 reset → 读 ID**。

### 1.3 固件 / root 镜像：已核实与推断（H2 才需要）

**已核实（2026-12-30，只读查看）：**

- `/root/work/ios16/root30.img` 是当前最新的 root 镜像（`root17..root30` 中 mtime 最新：`root30.img`，16G，12-29 12:37）；**目前没有 `root31.img` 或更新 root**。
- 以只读方式挂载/列目录（HFS+；与仓库 `tools/wsl/hfsvm-*` 相同的 QEMU/hfsplus 思路，未写镜像）结果：
  - `/fw` 共 **20 项**：`adsp.mdt`（8220 B）+ `adsp.b00` … `adsp.b18`。
  - **没有 `aw8697_haptic.bin`**，也没有 `awinic_haptic_params.bin`。
  - `/fw/network` 也不存在（说明 root30 是 ADSP/WiFi 拆分流程中的专用镜像；别假设其它固件也在里面）。
  - root30 里的 HAL：`/System/Library/Audio/Plug-Ins/HAL/HakiosAudio.driver/HakiosAudio`，68,416 B，`md5=f153ff21a8caa9f7e546e2fe9f02ae29`，与 workspace 产物 `research/artifacts/hal/out/HakiosAudio` 一致；`strings` 含 `/dev/hakios-haptic`、`hakios: audio: the actuator plays: %u frames, peak %d of 32768%s`、` (no /dev/hakios-haptic: not felt)`。
- 仓库里的固件源文件（可用）：`research/fw-pdrm00/haptic/aw8697_haptic.bin`
  - 大小 **5,765 B**；`sha256=7b2b4df43c4a6ee4ea1ee8de6be67f0dc8242847dcc906486e2973a289df7be1`。
  - 前 8 字节 `25 ab 08 00 85 08 25 09`；`BE16(file[0..2])=0x25ab`；`sum(file[2..]) 16-bit = 0x25ab`（校验通过）；`base=BE16(file[2..4])=0x0800`（2048）；载荷从 RAM 地址 `0x0800` 开始（与 M14:45 一致）。
- 因此 M14 里“root30 已有 20 个 fw 文件，但 haptic 尚未确认”（M14:179,213,244）现在可以落锤为：**root30 没有 haptic fw；M14 提到的 20 个文件就是 ADSP 文件。**

**推断/待核实：**

- 手机当前实际 boot 的是 root30 还是 root29、以及其它 root 分支里是否碰巧有 haptic fw：本次未读、**未核实**；无论哪个分支，H2 都要做“新 root 加 fw + 列目录校验”，不要依赖猜测。
- 推荐路径（H2 前置）：沿用 `tools/wsl/hfsvm-putfw.sh`（或同族的 `hfsvm-putroot30.sh` / `putroot30-vm.sh` 的 QEMU HFS 流程）从 root30 克隆出 **`root31.img`**，把 `research/fw-pdrm00/haptic/aw8697_haptic.bin` 放到新镜像的 `/fw/aw8697_haptic.bin`；**不覆盖 root30**，不碰 boot/system/super。验收：新镜像 `/fw` 列出 `aw8697_haptic.bin` 5,765 B 且 sha256 匹配。若不想动 root 镜像，备选是编译期把 5,765 B 嵌进内核/静态数组；但会增大内核、需要改注入方式，**不推荐作为首选**，H2 再定。
- 因此：**H1 不读 root、不依赖 fw**；**H2 的 `sweetht=4` 在 root30 当前状态下必然失败**，必须先把 root31 做好。`sweet_adsp_fw_file()` 内部走 `/fw/%s`（`sweet_adsp.c:1034`）并要求 root 已挂载；它在 `sweet_ufs_init()` 阶段与 ADSP 同阶段已可用（ADSP 也在 `/fw` 读），但 H1 不调用它。

### 1.4 HAL 侧：`/dev/hakios-haptic` 的期望与必须早建节点

- `hal/audio_plugin.c:26-28`：Actuator 是“Taptic Engine”，内核驱动 `/dev/hakios-haptic`，见 `actuator_write()`。
- `hal/audio_plugin.c:220`：设备表 `{ .object = OBJECT_ACTUATOR, .uid = CFSTR("Actuator"), .output = OBJECT_ACTUATOR_OUTPUT, .output_channels = 1 }`。
- `hal/audio_plugin.c:983`：`static int haptic = -1;  /* -2: not there */`。
- `hal/audio_plugin.c:996-1002`（**关键，与 M14 的猜测不同**）：

```c
if (haptic == -1) {
    haptic = open("/dev/hakios-haptic", O_WRONLY | O_NONBLOCK);
    haptic = haptic >= 0 ? haptic : -2;
}
if (haptic >= 0) {
    (void)write(haptic, samples, (size_t)frames * 2);
}
```

  **`haptic` 一旦变成 `-2`，这个进程生命周期内不会再次 `open()`。** 所以：
  1. 节点必须在 HAL 第一次真正写 Actuator **之前**存在。`sweet_ufs_init()` 在 early boot 的 `sweet_ufs.c:673` 调用 `sweet_haptic_init()`，此时用户在 iOS 里触发第一次触感还早得很；只要 `sweet_haptic_init()` **同步建节点**，后面线程再慢慢做 bring-up 也来得及。
  2. **H1 就要建 `/dev/hakios-haptic`**。节点存在但驱动未 ready 时，`sweet_haptic_write()` 直接丢弃（消耗掉 `uio_resid` 并返回 0；HAL 不检查 `write()` 的返回值）。不要返回 `ENXIO` 或让 `open` 失败，否则 HAL 把 `-2` 缓存下来。
  3. H1 不传 `sweetht` 时不建节点：HAL 会像今天一样打印 `(no /dev/hakios-haptic: not felt)`；这正是“零副作用”的基线。需要触感/测试的启动必须带 `sweetht`。
  4. 如未来 HAL 被换掉/重编，要重新核对该段；当前 root30 HAL md5 与 workspace 一致，H1/H4 都不需要重编 HAL（M14:144）。
- Root30 HAL 已带 Actuator 和 `/dev/hakios-haptic` 字符串（§1.3 已核实），所以内核侧 H1 只要把节点做出来。

### 1.5 w3 先例与当前树状态（2026-12-30）

- `w3/xnu` 目前**没有** `sweet_haptic` / `sweetht` / `hakios-haptic` 命中；`grep` 未发现命名冲突。
- `bsd/conf/files`：sweet 条目在 107-131，末尾 131 为 `bsd/dev/sweet_mic.c standard`（129 `sweet_speaker.c`、130 `sweet_mic.c`）；新增行放 131 之后（见 §3.1）。
- `bsd/dev/sweet_ufs.c`：extern 在 51-59（`sweet_bt_init` 在 59）；`sweet_ufs_init()` 的调用序列在 661-673：`sweet_keys_init()`（664）→ `sweet_touch_init()`（665）→ `sweet_usb_probe()`（666）→ `sweet_adsp_init()`（667）→ `sweet_audio_init()`（668）→ `sweet_wifi_init()`（669）→ `sweet_bt_init()`（673）。H1 在 673 后追加 `sweet_haptic_init()` 最稳（自己起线程，不依赖前面子系统，且保持现有顺序不变）。
- `sweet_speaker.c` 是 bit-bang 的主要模板：引脚/宏 25-28，offset 67-77，`spk_cfg` 93-99，`spk_line` 107-116，`spk_scl_high` 118-136，start/stop/tx/rx/recover/read16/write16 138-270，probe 560-609，prepare 611 起。`sweet_touch.c:114-118,340` 证明 SOUTH tile `0x0f500000` 可用于本机 bit-bang（touch 36-39）。`sweet_speaker` 用 44/45，`sweet_touch` 用 36-39，`sweet_mic.c:420` 用 0xf520000 的独立块；**47/60/61/72 均无其它 sweet 驱动占用**（已 grep）。
- 线程/开关模板：`sweet_bt.c:970-1005`（`sweetbt`、`sweetbtdelay`、`kernel_thread_start`、`thread_set_thread_name`、`thread_terminate(current_thread())`）。
- cdev/devfs 模板：`sweet_audio.c:304-322`（`cdevsw_add(-1, &...)` + `devfs_make_node(makedev(major,0), DEVFS_CHAR, UID_ROOT, GID_WHEEL, 0666, "...")`）；`sweet_audio.c:81` 有 `LCK_GRP_DECLARE` 示例。H1 不需要锁（无共享播放状态），H4 再加。
- 补丁尾：`xnu/patches/0189-sweet-bt-w1.patch`；w3 工作树不是 git 仓库（`git status` 报非仓库），所以“dryrun/apply”按现有补丁脚本/对副本用 `git apply --check` 做，**不要直接改 w3 后不产补丁**。

---

## 2. H1 目标、范围与 `sweetht` 阶段设计

### 2.1 目标（可验收）

- **G1（H1 必达）**：带 `sweetht=1` 或 `2` 时，`/dev/hakios-haptic` 节点在 `sweet_ufs_init()` 同步出现，并在 `sweethtdelay` 后读回 ID `0x97`；日志前缀 `SWEET HAPTIC: `。
- **G2（H1 必达）**：不传 `sweetht` 时**零副作用**：不加节点、不 map TLMM、不动 GPIO、不起线程；现有 audio/touch/WiFi/BT 日志不变。
- **G3（H1 推荐同轮验证）**：`sweetht=3` 时把 apollo 的 `configure()` 跑完：软复位后 ID 仍为 `0x97`，`healthy("after the configuration")` 无故障，`GLB_STATE=0x00`（standby）；不写 `GO`，不期望电机振动。
- **G4（H1 边界）**：H1 **不做** fw 读取、不做 RAM 载入、不做播放、不做 `serve`/占空比/增益；H2 才做波形，H3 才做播放，H4 才接 iOS。
- **G5（可诊断）**：失败时日志足以判断：TLMM tile/引脚配置、SDA/SCL 空闲电平、ACK、reset 状态、ID 值；不会 panic，不刷屏重试。

### 2.2 阶段表（建议的 boot-arg 语义）

> 命名决定：用 **`sweetht`** 而不是 M14 草案里的 `sweet_haptic`（与 `sweetbt`/`sweetkeys`/`sweetsound` 的短前缀风格一致，且无冲突）。`sweetht` 缺省 0；只有显式传参才做任何事。M14 原文的 `sweet_haptic=1/2`、`sweet_haptic_after` 由本表取代；实现前同步 M14 可不必改旧笔记，在本文件作准。

| `sweetht` | 阶段 | 动作（按顺序） | 需要 fw/root？ | 对应 M14 | 判定 |
|---|---|---|---|---|---|
| 0/缺省 | off | 直接 `return`；不建节点、不 map、不起线程 | 否 | 基线 | 日志无 `SWEET HAPTIC:`，HAL 维持现状 |
| 1 | H1a 只读 | 同步建节点；线程延迟；map TLMM；配 SDA60/SCL61（pull-up）；**不 pulse reset、不写 AW 控制寄存器**；最多 3 次读 `reg 0x00` | 否 | H1 | `SWEET HAPTIC: chip id 0x97 (aw8697)` |
| 2 | H1b reset+ID | 同 1，且配 IRQ47 为输入、执行 reset GPIO72 high5→low5→high5 后读 ID | 否 | H1 | 同上 + reset 日志；`chip id 0x97` |
| 3 | H1c 配置 | 同 2，随后跑 `configure()`（软复位→ID→standby→PWM/boost/offset/BEMF）+ `wait_standby(250)` | 否 | H1.5/H2a | 配置日志 + `healthy` + `GLB_STATE=0x00` |
| 4 | H2 载入波形 | 同 3，再 `load_waveforms()`（读 `/fw/aw8697_haptic.bin`，写 RAM 并回读） | **是**（需 root31） | H2 | `the waveforms are in the chip's RAM and read back as written` |
| 5 | H3 单次自检 | 同 4，`play_effect(1)`（可调 wave）+ 可选 loop11 300 ms | 是 | H3 | 短促“嗒”/0.3s 振感 + standby 回归 |
| 6 | H4 iOS serve | 同 4，进 `serve()`；节点 H1 早已存在 | 是 | H4 | HAL 日志 + iOS 触感 + tap/loop 计数 |

**H1 首个补丁的实现建议：** 实现 `sweetht=1/2` 必需代码；`sweetht=3` 的 `configure()` 移植是机械工作、无额外硬件依赖，**建议同一补丁一起做、上机先跑 `=2` 再跑 `=3`**，这样一次构建能同时验收“读 ID”和“配置+standby”（若工期紧可先只交 1/2，3 放下一补丁）。`=4/5/6` 代码不要提前塞进 H1 补丁（`load_waveforms`/`serve` 等 H2/H3 另开补丁或另立合同）。

### 2.3 不碰 fw 的边界（明确回答“简单播放能否做”）

- **能做**：ID 读取、复位时序、`configure()` 的全部寄存器写、offset 校准轮询、BEMF 配置、boost 寄存器设置、standby 状态检查、`/dev/hakios-haptic` 节点与丢弃式 `d_write`。
- **不能做**：真实振动/“简单播放”。理由：apollo 的播放路径是 AW8697 RAM 波形模式；`load_waveforms()` 必须把 `aw8697_haptic.bin` 的波形表写进芯片 RAM（基址 `0x0800`），`start_waveform()` 的 `WAVSEQ1=1/11` 需要这张表；没有 fw 时 `sweetht=5` 不应尝试写 `GO`。不要为了“听个响”去发明 RTP/CONT 或往 RAM 塞伪波形：apollo 没有验证过，PDRM00 的 bit-bang 上更没验证过，风险与收益不匹配；H2/H3 再按 fw 路径走。
- **没有独立的“使能内部时钟”步骤**：见 §1.2 最后一点；H1 不写时钟控制器。
- 因此一句话：**不碰 fw，H1 能做到“确认 AW8697 在 I2C 上活着 + 完成全部寄存器初始化并回到 standby + 给 HAL 一个可用的 `/dev/hakios-haptic`”；做不到“让马达振”**。这与 M14 的 H1/H2 划分一致，只是把“配置”从 H2 提前成 H1 的可选 stage 3，提前暴露寄存器/校准风险。

---

## 3. H1 落地设计（可直接照着写）

### 3.1 文件、补丁与集成点

**新增文件：** `bsd/dev/sweet_haptic.c`（仅此一个新源文件）。  
**`.h` 决策：** **H1 不需要新增 `.h`**。只有 `sweet_ufs.c` 调 `sweet_haptic_init()`；照 `sweet_touch_init`/`sweet_bt_init` 的做法在 `sweet_ufs.c` 顶部放 extern 即可，文件保持自包含。如团队坚持要头文件，只放 `void sweet_haptic_init(void);`（H4 再加 `sweet_haptic_quiesce`），并在 `sweet_ufs.c` include；但这不是必需，H1 不推荐增加 `bsd/dev/sweet_haptic.h` 的补丁面。

**`bsd/conf/files`（追加）：** 在 `bsd/dev/sweet_mic.c standard`（当前 131 行）之后加：

```
bsd/dev/sweet_haptic.c			standard
```

**`bsd/dev/sweet_ufs.c`（两处，均为追加）：**

```c
// 当前第 59 行 extern void sweet_bt_init(void); 之后：
extern void sweet_haptic_init(void);
```

```c
// 当前第 673 行 sweet_bt_init(); 之后、return 0 之前：
	/* H1 haptic (after 0189; boot-arg sweetht=N, default off): creates
	 * /dev/hakios-haptic early, then brings AW8697 up in its own thread.
	 * Without sweetht= it returns before mapping anything. */
	sweet_haptic_init();
```

**补丁：** 生成 `xnu/patches/0190-sweet-haptic-h1.patch`，包含 `sweet_haptic.c`、`bsd/conf/files`、`sweet_ufs.c`；先对原始 w3 树副本 `git apply --check` / 现有补丁 dryrun 流程验证，再按团队流程落到工作树。**不要改 0188/0189 及更早补丁；不要 commit。** 构建脚本沿用现有 `tools/build-m7cX.ps1` / round 脚本；本任务不执行。

**`sweet_haptic.c` 建议骨架（顺序）：**

1. `#if defined(ARM64_BOARD_CONFIG_SWEET)` 包住（与 `sweet_speaker.c`、`sweet_audio.c` 一致）；文件头注释写明：来源 `hakios.apollo_haptic.c`（apollo/xnu）+ `sweet_speaker.c` bit-bang；H1 只启用 stage 1–3。
2. include：`<sys/param.h> <sys/systm.h> <sys/errno.h> <sys/conf.h> <sys/uio.h> <sys/proc.h> <miscfs/devfs/devfs.h> <kern/clock.h> <kern/thread.h> <machine/machine_routines.h> <pexpert/pexpert.h>`（cdev/devfs/thread 的声明照 `sweet_audio.c:22-33` 与 `sweet_bt.c:47-55`；`ml_io_map` 的 extern 照 `sweet_speaker.c:23`）。编译时按实际报错增删，不要引新依赖。
3. 常量：AW 寄存器/值（§3.4）、HAPTIC 引脚/地址/时序。
4. TLMM/bit-bang 层（§3.3）。
5. AW 寄存器层：`regs_read/regs_write/get/put/upd`；`chip_answers`、`show_registers`、`healthy`、`give_up`。
6. 复位与阶段：`hardware_reset`、`to_standby`、`configure`、`wait_standby`（stage 3）。
7. cdev/devfs：`open/close/write(stub)` + `cdevsw` + `sweet_haptic_init()` + `haptic_thread`。
8. `sweet_haptic_init()` 仅在 `PE_parse_boot_argn("sweetht", ...)` 非 0 时工作，并在起线程**之前**同步建节点。

**H1 代码规模估计：** stage 1–2 约 300–400 行；含 stage 3（configure）约 500–650 行；完整移植（H4）约 900–1,100 行（apollo 原始 1,324 行，含大量 GCC/GENI 删除量）。

### 3.2 boot-arg、初始化与节点（可直接实现的伪代码）

| boot-arg | 类型/默认 | 范围 | 说明 |
|---|---|---|---|
| `sweetht` | `uint32_t`，默认 0 | 0..6，>6 钳到 6 | 0=完全 off；1/2/3 为 H1；4/5/6 后续阶段 |
| `sweethtdelay` | `uint32_t`，ms，默认 **2000** | 0..60000，>60000 钳到 60000 | 线程启动后延迟；H1 默认 2 s 方便看日志；若上机发现与 early init/root 挂载冲突，boot args 显式传 `sweethtdelay=15000`（apollo 用 15 s，但 w3 未实测其默认值；可调是关键） |
| `sweethteffect` | （H3 再加） | 1..10 | H1 不解析；H3 用 |

`PE_parse_boot_argn` 的具体写法照 `sweet_bt.c:970-1005`：先 `uint32_t stage = 0; if (!PE_parse_boot_argn("sweetht", &stage, sizeof(stage)) || stage == 0) return;`，再解析 delay；钳位后存 file-static 供线程读。**解析/钳位在建节点前完成；off 分支必须一个副作用都没有。** 建议在 `sweet_ufs_init()` 调用点后，日志只由驱动自己打，不额外改其它文件。

```c
/* 简化流程，实际按 apollo 抄 helper 细节 */
static void
sweet_haptic_thread(void *unused, wait_result_t wr)
{
    delay_for_interval(haptic_start_after_ms, 1000 * NSEC_PER_USEC); /* 照 apollo L1254 */

    printf("SWEET HAPTIC: stage %u: %s\n", haptic_stage,
        haptic_stage == 1 ? "read-only probe (no reset toggle, no chip register writes)" :
        haptic_stage == 2 ? "reset gpio72 and read the chip id" :
                            "reset, read the chip id and configure (no firmware)");
    if (!haptic_map_pins()) goto done;
    printf("SWEET HAPTIC: pins mapped: ...\n");

    /* IRQ47: gpio, 2 mA, pull-up, input (照 apollo L698; DTS 已 pull-up) */
    haptic_cfg(HT_IRQ, 3, 2, false);

    if (haptic_stage >= 2) {
        printf("SWEET HAPTIC: reset gpio72 -> high 5 ms, low 5 ms, high 5 ms\n");
        hardware_reset();          /* 照 apollo L694-705，PIN_RESET=72，PIN_INT=47 */
    } else {
        printf("SWEET HAPTIC: read-only probe: reset gpio72 left as bootloader left it\n");
    }

    id = read_id_retry(3);         /* 失败时 recover + 5 ms + 重试；见 §3.3 */
    if (id != 0x97) {
        dump_pin_state();
        if (haptic_stage >= 2) {
            haptic_reset_pin(false);   /* 失败时把芯片扣在 reset */
            printf("SWEET HAPTIC: chip id 0x%02x != 0x97; reset gpio72 held low\n", id);
        } else {
            printf("SWEET HAPTIC: chip id 0x%02x != 0x97; reset untouched (stage 1)\n", id);
        }
        goto done;
    }
    printf("SWEET HAPTIC: chip id 0x97 (aw8697) at 0x5a after %u attempt(s)\n", attempts);

    if (haptic_stage >= 3) {
        if (!configure()) goto done;          /* 软复位 0xaa 起；见 §3.4 */
        if (!wait_standby(250)) {
            printf("SWEET HAPTIC: GLB_STATE did not reach standby (states bitmap 0x%x)\n", states_seen);
            goto done;
        }
        printf("SWEET HAPTIC: GLB_STATE 0x00 (standby); configuration done\n");
    }

done:
    printf("SWEET HAPTIC: done (stage %u)\n", haptic_stage);
    thread_terminate(current_thread());
}
```

`read_id_retry`: I2C 读 `0x00` 返回成功但值非 `0x97` 也重试（先 `recover`），最多 3 次；记录最后一次的 id 与是否 NACK。对 stage 1，若读第一次就成功且为 `0x97` 即可通过；失败日志要区分“总线上有人 ACK 但 ID 不是 0x97”与“没人 ACK”。`chip_answers()` 可以照 apollo 655-665 改造：读失败打 `nobody answers at 0x5a on sda=gpio60/scl=gpio61`，成功打 `says 0x97` 或 `NOT THE AW8697 EXPECTED`。

**节点与 `d_write`（H1 stub）：**

```c
static int
sweet_haptic_open(__unused dev_t dev, __unused int flags, __unused int type, __unused struct proc *p)
{
    return 0;
}

static int
sweet_haptic_write(__unused dev_t dev, struct uio *uio, __unused int ioflag)
{
    /* H1: no playback yet. Accept and drop so the HAL write never fails/blocks;
     * H4 replaces this with the sample ring / serve path. */
    uio->uio_resid = 0;
    return 0;
}

static const struct cdevsw sweet_haptic_cdevsw = {
    .d_open = sweet_haptic_open, .d_close = sweet_haptic_open, .d_read = eno_rdwrt, .d_write = sweet_haptic_write,
    .d_ioctl = eno_ioctl, .d_stop = eno_stop, .d_reset = eno_reset, .d_select = eno_select,
    .d_mmap = eno_mmap, .d_strategy = eno_strat, .d_type = 0
};
```

建节点照 `sweet_audio.c:304-322`：

```c
int major = cdevsw_add(-1, &sweet_haptic_cdevsw);
if (major < 0 || devfs_make_node(makedev(major, 0), DEVFS_CHAR, UID_ROOT, GID_WHEEL, 0666,
    "hakios-haptic") == NULL) {
    printf("SWEET HAPTIC: cannot create /dev/hakios-haptic (major %d)\n", major);
    return false;
}
printf("SWEET HAPTIC: /dev/hakios-haptic ready (major %d), sweetht=%u, sweethtdelay=%u ms\n",
    major, haptic_stage, haptic_start_after_ms);
```

建节点后 `kernel_thread_start(sweet_haptic_thread, NULL, &thread)`，成功则 `thread_set_thread_name(thread, "sweet-haptic"); thread_deallocate(thread);`，失败打印 `SWEET HAPTIC: kernel_thread_start failed`（照 `sweet_bt.c` 模板）。线程启动失败时节点仍在（会丢弃写）；H1 可接受，日志已足够定位。**不要**在 `sweet_haptic_init()` 里做 I2C/reset/延时，保证 boot 不被拖住。

### 3.3 引脚 / TLMM / bit-bang

#### 3.3.1 引脚与寄存器地址

`TLMM_SOUTH_PHYS = 0x0f500000`，每个 pin 占 `0x1000`：`CFG = base + pin*0x1000`，`IO = base + pin*0x1000 + 4`。映射用 `ml_io_map(0x0f500000, 0x100000)`（同 `sweet_speaker.c` L25-28、L569；`sweet_touch.c:340`）。H1 只映射一次，保存在 static。

| 信号 | GPIO | CFG 地址 | IO 地址 | 方向/配置 | 依据 |
|---|---|---|---|---|---|
| SDA | 60 | `0x0f53c000` | `0x0f53c004` | GPIO，2 mA，pull-up（开漏模拟） | DTS 28047/15703-15719；M14:38-39 |
| SCL | 61 | `0x0f53d000` | `0x0f53d004` | 同上 | 同上；apollo 用 60/61 |
| IRQ | 47 | `0x0f52f000` | `0x0f52f004` | GPIO input，2 mA，pull-up | DTS 28057、16478-16492 |
| RESET | 72 | `0x0f548000` | `0x0f548004` | GPIO output，2 mA，no pull；IO bit1=1 为 high | DTS 28056；apollo 193-198、694-705 |

**TLMM 编码（从 `sweet_speaker.c` 核实）：**

```c
static inline vm_offset_t pin_cfg(unsigned pin) { return pin * 0x1000u; }
static inline vm_offset_t pin_io(unsigned pin)  { return pin * 0x1000u + 4u; }
static inline uint32_t rd(vm_offset_t off) { return *(volatile uint32_t *)(haptic_tlmm + off); }
static inline void wr(vm_offset_t off, uint32_t v) { *(volatile uint32_t *)(haptic_tlmm + off) = v; }

/* bit[1:0] pull: 0 none, 3 pull-up; bit[3:2] func: 0=GPIO; bit[8:6] drive: (mA/2-1); bit[9] output enable */
static void
haptic_cfg(unsigned pin, unsigned pull, unsigned ma, bool out)
{
    uint32_t f = ma ? ((ma / 2u - 1u) << 6) : 0;

    wr(pin_cfg(pin), (pull & 3u) | f | (out ? (1u << 9) : 0));
}

/* open-drain style line, exactly sweet_speaker.c:107-116:
 * high = release (input, pull-up); low = drive 0 first, then output. */
static void
haptic_line(unsigned pin, bool high)
{
    if (high) {
        haptic_cfg(pin, 3, 2, false);          /* cfg = 0x03 */
    } else {
        wr(pin_io(pin), 0);
        haptic_cfg(pin, 3, 2, true);           /* cfg = 0x203 */
    }
}

static unsigned haptic_level(unsigned pin) { return rd(pin_io(pin)) & 1u; }

/* reset pin (apollo L193-198): IO bit1 = level, CFG bit9 = output; 2 mA, no pull */
static void
haptic_reset_pin(bool high)
{
    wr(pin_io(HT_RESET), high ? 2u : 0u);
    wr(pin_cfg(HT_RESET), 1u << 9);            /* cfg = 0x200 */
}
```

- **复位脚不是开漏**：输出 high 时写 IO=`2`、CFG=`0x200`；低时 IO=`0`、CFG=`0x200`。`haptic_reset_pin(false)` 是真正把引脚拉低（不是释放）。
- `haptic_cfg` 每次都会清 mux 位为 GPIO（即使之前被 ABL/QUP 复用为 qup11）；所以不用额外写 pinctrl 寄存器。
- stage 2 的复位时序**逐字照抄** apollo `hardware_reset()`（L694-705；`aw8697_hw_reset`）：先 `haptic_cfg(47,3,2,false)`（=写 CFG `0x3`），再 `reset high → wait 5 ms → reset low → wait 5 ms → reset high → wait 5 ms`，然后读 ID。虽然注释写“low 5ms, high 5ms”，实现里在 low 前还有一次 high 5ms；为可复现性**按实现抄**。`wait_ms` 照 apollo L142（内部 `delay(ms*1000)` 一类）；`delay(4)` 的 bit 延时照 `sweet_speaker.c:118` 的 `spk_delay`。不要用 `msleep`。
- 若 `sweetht=1` 能读到 `0x97`，说明 bootloader 已经供电并释放了 reset；stage 2 仍要单独测，因为正式路径要求可控复位。

#### 3.3.2 bit-bang I2C 原语（照 `sweet_speaker.c:118-270` 改）

- 延时：`ht_delay()` = `delay(4)`；SCL 释放后 `ht_scl_high()` 最多轮询 25000 次（每次 `delay(1)`），超时打 `SWEET HAPTIC: scl high timeout` 返回 `ETIMEDOUT`。这是 `sweet_speaker` 已在 PDRM00 上跑通的节奏；如果 AW8697 因上拉/线容读不到，先降到 `delay(6)`/`delay(8)`（更慢更稳），不要用 `udelay` 忙等太久。
- `start`：SDA 释放→SCL 释放→delay→SDA 拉低→delay→SCL 拉低→delay（照 `spk_start`）。
- `stop`：SDA 拉低→delay→SCL 释放→delay→SDA 释放→delay（照 `spk_stop`）。
- `ht_tx(byte)`：8 位高位先发（bit=1 `haptic_line(SDA, true)`，bit=0 `haptic_line(SDA, false)`），每拍拉高 SCL 并 `scl_high`；第 9 拍释放 SDA、读 ACK（SDA 低=ACK），再收尾 SCL 低；NACK 返回 `ENXIO`（照 `spk_tx`）。
- `ht_rx(ack)`：释放 SDA，8 拍采样；第 9 拍按 `ack` 拉低或释放 SDA；返回字节（照 `spk_rx`）。
- `ht_recover()`：释放 SDA，最多 9 个 SCL 脉冲 + STOP（照 `spk_recover`），用于上电/异常后把从机状态机拉回空闲；**只在失败重试前调用**，正常读 ID 不先乱发时钟。
- 读寄存器（7-bit 地址 0x5a，写 `0xb4`，读 `0xb5`，8-bit 寄存器地址，寄存器地址自增）：

```c
/* read: START, 0xb4, reg, repeated START, 0xb5, rx(ACK)..., rx(NACK), STOP */
static int
ht_read_regs(uint8_t reg, uint8_t *buf, unsigned n)
{
    int error;
    if ((error = ht_start()) != 0) return error;
    if ((error = ht_tx(0xb4)) != 0) goto fail;
    if ((error = ht_tx(reg)) != 0) goto fail;
    if ((error = ht_start()) != 0) goto fail;          /* repeated START */
    if ((error = ht_tx(0xb5)) != 0) goto fail;
    for (unsigned i = 0; i < n; i++)
        buf[i] = ht_rx(i + 1 < n);                    /* ACK all but last */
    ht_stop();
    return 0;
fail:
    ht_stop();
    return error;
}
```

  - 写寄存器（stage 3 才用）：`START, 0xb4, reg, data[0..n-1], STOP`；16-bit 寄存器高字节在前（`put16`: hi then lo；`get16`: `(b[0]<<8)|b[1]`）。
  - **H1 的 ID 读**：`ht_read_regs(0x00, &id, 1)`；一次读 1 字节，最后字节 NACK。不要读 `AW_SYSINT(0x02)`、`0x06`、`RAMDATA(0x42)`（reading clears/flags 或改地址，`show_registers` 也特意跳过它们：apollo L679）。
  - 重试：`for (i=0;i<3;i++){ err=ht_read_regs(...); if(!err && id==0x97) break; ht_recover(); wait_ms(5); }`。stage 1 失败也允许 recover（recover 只动 SCL/SDA 线，不写 AW 寄存器）；stage 1 绝不调用 `hardware_reset`。
- 失败诊断（`dump_pin_state()`）：打印 `id`、ACK/errno、`rd(pin_cfg(60)) rd(pin_io(60))` … 四个脚；以及期望值提示：正常释放时 SDA/SCL/IRQ 的 CFG 应为 `0x3`、IO bit0 应为 `1`（若外部无上拉可为 0），reset 正常释放应为 `CFG=0x200`、`IO=0x2`；若读回 CFG 全是 `0`/`0xffffffff` 就是 tile/映射错。再打印 `haptic_tlmm` 基址。
- 与已有驱动的占用核对：`sweet_speaker` 44/45、`sweet_touch` 36-39；`sweet_mic.c:420` 碰 `0x0f520000` 的独立块；47/60/61/72 无冲突。不要改 `sweet_speaker`/`sweet_touch` 的引脚或函数。
- IRQ47 在 H1 仅配成输入并可选读取电平，**不注册中断、不依赖 IRQ 轮询播放**；`aw8697` 的 IRQ 极性/用途 H1 不验证（M14:185 已说明 H1–H4 轮询足够）。

### 3.4 从 apollo 移植什么、改什么（H1 清单）

> 源文件：`/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c`（1,324 行；下面行号均为此文件）。

#### 3.4.1 逐函数清单

| apollo 函数/段 | 行号 | H1 动作 | 移植注意 |
|---|---|---|---|
| `AW_*` 寄存器/值 | 491-557 | **抄**（全表；至少 ID/SYSCTRL/SYSINT/SYSINTM/GLB_STATE/DETCTRL/GO + configure 用到的全部） | 8-bit 寄存器地址；`AW_ADDRESS=0x5a`；`AW_ID=0x00`；`AW_CHIPID=0x97` |
| `say`、`rd/wr`、`spin_us`、`sleep_us`、`wait_ms` | 83-146 | 抄或等价替换 | `rd/wr` 换成 TLMM 的 `haptic_*`；日志函数换 `printf` + `SWEET HAPTIC:` 前缀 |
| `pin()`、`show_pins()` | 164-190 | **重写/删** | apollo 的 `pin()` 分段映射 + 129/130 不适用；用 `0xf500000 + pin*0x1000` |
| `reset_pin()`、`reset_is_high()` | 193-206 | **抄，改 PIN_RESET=72、PIN_INT=47** | 见 §3.3.1；`reset_pin` 写 IO/CFG 语义不变 |
| GCC/RPMh/SE 段：`rcg_rate`、`branch_on`、`bus_clocks_on`、`se_clock_on`、`i2c_init`、`i2c_recover`、`i2c_xfer`、`apollo_rpmh_bcm_vote`、`cmd_db`、`wrapper`/`se`/`gcc` mapping、`prepare()` 1199-1248 | 208-486、1199-1248 | **全部不移植** | PDRM00 不走 GENI；不要写 `GCC`/`RPMH`/QUP；`prepare()` 换成 `haptic_map_pins()`（TLMM map + 日志） |
| `regs_read`、`regs_write` | 493-510 | **换成 bit-bang 的 `ht_read_regs`/`ht_write_regs`** | 保持“读多字节地址自增、16-bit 大端”的语义 |
| `give_up`、`get`、`put`、`upd` | 560-614 | **抄** | `upd(reg, mask, value)` 是读-改-写；失败路径不要 panic；H1 失败只打日志 + 必要时 reset low |
| `healthy` | 616-651 | **抄**（stage 3 用） | `SYSINT` 读后清除；0x20 UVLO、0x80 boost error 只提示不算 fault；其余 `SYSINT_FAULTS & ~0xa0`（0x40/0x04/0x02）报故障 |
| `chip_answers` | 655-665 | **抄并改日志** | `regs_read(AW_ID,&id,1)`；期望 `0x97`；日志前缀 `SWEET HAPTIC:` |
| `show_registers` | 669-690 | **抄（stage 2/3 失败时 dump）** | 跳过 `SYSINT(0x02)`、`0x06`、`RAMDATA(0x42)`；不要读 RTP/RAM 数据口 |
| `hardware_reset` | 694-705 | **抄** | `wr(pin(PIN_INT), 3)`→`haptic_cfg(47,3,2,false)`；`reset_pin` 改 72；高 5ms→低 5ms→高 5ms |
| `to_standby`、`wait_standby` | 707-711、766-782 | **抄**（stage 3） | 轮询 `GLB_STATE & 0xf == 0`，2ms 步进；记录 `states_seen` 位图 |
| `configure` | 716-760 | **抄**（stage 3；顺序见下） | 软复位开始，之后才写控制寄存器；**仅 `sweetht>=3` 调用** |
| `load_waveforms`、`start_waveform`、`halt`、`play_effect` | 790-935 | **不放进 H1**（H2/H3） | H2 时把 `hakios_image_file("fw",...)` 换 `sweet_adsp_fw_file("aw8697_haptic.bin",&size)` |
| `serve`、`haptic_write`、`gain_for`、`chip_state`、`now_us`、`serve` 依赖的锁/采样 | 955-1196 | **H4 才移植**；H1 用 stub `d_write` | H1 建 `/dev/hakios-haptic`，不读样本 |
| `apollo_haptic_init`、`haptic_thread` | 1252-1310 | **改写为 `sweetht` 阶段流程** | 只保留 stage 1–3；boot arg 换 `sweetht`/`sweethtdelay`；线程名 `sweet-haptic` |
| `apollo_haptic_quiesce` | 1314-1324 | H1 可不做（H4 再加） | panic/关机复位可选；H1 只做 reset 失败低电平 |

**必须改的全局差异（易漏）：**

1. `PIN_INT`：apollo **129** → PDRM00 **47**；`PIN_RESET`：apollo **130** → PDRM00 **72**；`PIN_SDA=60`、`PIN_SCL=61` 不变。
2. 节点名：`/dev/apollo-haptic` → **`/dev/hakios-haptic`**（HAL 只 open 后者）。apollo 的 `serve()` 用 `cdevsw_add`+`devfs_make_node`；H1 只做 cdevsw/devfs，不跑 serve。
3. 启动开关：`apollo_haptic*` → **`sweetht*`**；不沿用 `apollo_haptic` 名字，也不依赖 `sweet_haptic`。
4. 不加 `apollo_rpmh_bcm_vote("QUP0")`、不写 `GCC_VOTE`、不碰 `QUP1_*`/`SE_PHYS`；这些是 apollo 的 GENI I2C 路径，H1 一律删除（M14:36、M14:183 已指出）。
5. `hakios_image_file()` 只在 H2 的 `load_waveforms` 用，H1 不调用；H2 换成 `sweet_adsp_fw_file()`（§5）。
6. 所有日志统一前缀 **`SWEET HAPTIC: `**（大写、TAB 无；便于 `grep 'SWEET HAPTIC:'` 验收）。

#### 3.4.2 stage 3 的 `configure()` 精确顺序（照 apollo L716-760，实现时逐条抄）

1. `regs_write(AW_ID, {0xaa}, 1)` 软复位（**此写仅 stage≥3 允许**）→ `wait_ms(2)` → 读 `AW_ID`，必须 `0x97`。
2. `to_standby()`：`upd(AW_SYSINTM, 0x20, 0x20)`；`upd(AW_SYSCTRL, 0x01, 0x01)`。
3. `upd(AW_PWMDBG, 0x60, 2 << 5)`（24 kHz）；`put(AW_BSTDBG1, 0x30)`；`put(AW_BSTDBG2, 0xeb)`；`put(AW_BSTDBG3, 0xd4)`；`put(AW_TSET, 0x12)`；`put(AW_R_SPARE, 0x68)`。
4. `upd(AW_ANADBG, 0x0c, 3 << 2)`；`upd(AW_BSTCFG, 0x07, 5)`；`upd(AW_DETCTRL, 0x20, 0x20)`；`upd(AW_PWMPRC, 0x80, 0)`；`upd(AW_PRLVL, 0x80, 0)`；`upd(AW_BST_AUTO, 0x04, 0)`。
5. `upd(AW_SYSCTRL, 0x20, 0x20)`（RAMINIT on）→ `upd(AW_DETCTRL, 0x01, 0x01)`（offset 校准）→ 轮询 `DETCTRL` bit0；每 1 ms 一次，最多 500 次；读完立即 `upd(AW_SYSCTRL, 0x20, 0)`（RAMINIT off）→ `upd(AW_ADCTEST, 0x40, 0x40)`。
6. `BEMF_VTHH_H(0x74)..0x77` 依次写 `{0x00,0x08,0x03,0xf8}`。
7. `upd(AW_BSTDBG4, 0x3e, BST_VOL_RAM << 1)`（`BST_VOL_RAM=0x11` → 0x22）→ `healthy("after the configuration")`。
8. `sweetht=3` 流程在 `configure()` 返回真后再 `wait_standby(250)`；日志 `GLB_STATE` 应为 `0x00`。**不写 `AW_GO`、不写 `WAVSEQ*`、不播放**。

> 备注：`configure()` 的 offset 校准循环最多等 500 ms；正常芯片很快（通常几 ms 到几十 ms）。H1 验收看的是是否通过，不要求固定耗时；若总等满 500 ms 仍不退出，末值非 0 会被 `healthy` 抓出。

### 3.5 H1 日志清单（实现时逐条对照，便于验收）

| 时机 | 期望日志（`printf`，行首） |
|---|---|
| init 解析到 stage | `SWEET HAPTIC: boot args: sweetht=%u, sweethtdelay=%u ms (stage 1/2/3)`（可选） |
| 节点建好 | `SWEET HAPTIC: /dev/hakios-haptic ready (major %d), sweetht=%u, sweethtdelay=%u ms` |
| 线程开始 | `SWEET HAPTIC: stage %u: read-only probe (no reset toggle, no chip register writes)` / `reset gpio72 and read the chip id` / `reset, read the chip id and configure (no firmware)` |
| map 成功 | `SWEET HAPTIC: mapped TLMM 0x0f500000: sda=gpio60@0x0f53c000 scl=gpio61@0x0f53d000 irq=gpio47@0x0f52f000 reset=gpio72@0x0f548000` |
| stage 1 | `SWEET HAPTIC: read-only probe: reset gpio72 left as bootloader left it` |
| stage ≥2 复位前 | `SWEET HAPTIC: reset gpio72 -> high 5 ms, low 5 ms, high 5 ms` |
| ID 成功 | **`SWEET HAPTIC: chip id 0x97 (aw8697) at 0x5a after %u attempt(s)`** ← 核心通过行 |
| ID 失败 | `SWEET HAPTIC: chip id 0x%02x at 0x5a: expected 0x97 (sda=%u scl=%u; cfg/io: ...); ...` + 视阶段 `reset gpio72 held low` 或不打 |
| stage 3 configure 成功 | `SWEET HAPTIC: Android's configuration is written`、`SWEET HAPTIC: healthy: after the configuration`（逐项写寄存器失败时打印寄存器名/值） |
| stage 3 standby | `SWEET HAPTIC: GLB_STATE 0x00 (standby); configuration done` |
| 结束 | `SWEET HAPTIC: done (stage %u)` |

失败/异常日志要带 `errno`/`id`/pin 状态；不要静默返回。`sweet_audio.c:38-53` 有把日志同时送 loader 的 `say` 包装，但 H1 不要求；`sweet_bt` 用 `printf`，H1 用 `printf` 即可（`sweet_log_start()` 已在 `sweet_ufs.c:661` 先运行，能进持久串口 log）。

---

## 4. 验证判据、回退、风险与工作量

### 4.1 上机测试矩阵（由主代理/CI 执行；本子代理不碰设备）

| # | boot args（其它现有 args 保持原样） | 预期结果 | 失败时看什么 |
|---|---|---|---|
| T0 基线 | **不传** `sweetht`（同一内核） | 串口无任何 `SWEET HAPTIC:`；原有 audio/touch/WiFi/BT/ADSP 日志与上一版一致；无 panic；HAL 触发触感时仍打 `(no /dev/hakios-haptic: not felt)` | 若出现 `SWEET HAPTIC:` 说明 off 分支有副作用，必须修 |
| T1 stage 1 | `sweetht=1` | `mapped TLMM ...`、`read-only probe...`、`chip id 0x97 (aw8697)...`、`done (stage 1)`；不出现 reset 日志 | ID=0x00/0xff/NACK：先看 CFG/IO 是否 0x3、SDA/SCL 空闲是否高；再试 T2；若 T2 成功说明只是 bootloader 留 reset |
| T2 stage 2 | `sweetht=2` | reset 日志；`chip id 0x97 (aw8697)`；`done (stage 2)`；60 s 内无 panic、无异常重启 | NACK：查 pull-up/线序/GPIO 映射；ACK 但 id 非 0x97：核对是否 AW8697 或读时被干扰；完全无 ACK 且 SDA/SCL 正常 → 供电/芯片路线（§1.2） |
| T3 stage 3（推荐同轮） | `sweetht=3` | ID 0x97；`configure` 系列日志；`healthy` 无 fault；`GLB_STATE 0x00`；`done`；**无振动**（不写 GO 属正常） | 哪个 `put/upd` 失败（打印 reg/value）；`DETCTRL` 轮询 500ms 超时；`healthy` 报 0x40/0x04/0x02；`GLB_STATE` 非 0 |
| T4 A/B 回归 | 带 `sweetht=2` 再跑一版现有 WiFi/BT/audio 测试 | 各子系统日志/功能不变；启动时间增加 ≤ 2 s（主要来自 delay；实际 I2C 工作毫秒级） | 是否误改 GPIO 或线程竞争；`sweethtdelay` 调大/调小验证 |
| T5（H2 后） | 新 root31 + `sweetht=4` | `/fw/aw8697_haptic.bin` 载入、5,761 B 回读一致；`GLB_STATE=0` | root30 会报无文件；需新 root |

**验收硬条件：** T0 无副作用 + T2（或 T1）出现 `SWEET HAPTIC: chip id 0x97 (aw8697)` + 无 panic + 其他子系统无回归。T3 作为 H1 加分/提前验收。**不要在没有 ID=0x97 的情况下继续写 `GO` 或尝试播放。** 验收把串口日志相关行贴回 notes/汇报（`grep 'SWEET HAPTIC:'`）。

### 4.2 回退方式

- **boot-arg 不传即零副作用（默认关闭）**：`sweet_haptic_init()` 在 `sweetht` 缺省/0 时，在第一行判断后直接 return，发生在 `ml_io_map`、`cdevsw_add`、`devfs_make_node`、`kernel_thread_start`、任何 GPIO/PMIC 写之前。所以同一个内核镜像，**去掉 `sweetht` 参数即完全回到现状**；无需重编、无需重刷 root。T0 必须验证这一点。
- 无持久化写入：H1 仅改 TLMM 引脚 CFG/IO、GPIO72 电平（以及 stage 3 的 AW 芯片寄存器，掉电即失）；不改 boot/system/super，不写 root 镜像，不改 HAL。重启后一切恢复。
- 若上机出现异常：从 boot args 去掉 `sweetht`（或 `sweetht=0`）重启；保留串口日志即可。未验证前不要把 `sweetht` 写进默认/永久启动参数（只在测试轮次 extra args 里加）。
- 补丁回退：H1 独立补丁 `0190`；不合入即不影响其它；不修改已有补丁与文件上下文。
- 关于 HAL `-2` 缓存：不传 `sweetht` 启动的这一次，HAL 会把 `haptic` 记成 `-2` 直到重启；下一次带 `sweetht` 重启后会重新 open。这是 HAL 行为，不是持久状态；H1 验收不需要重启内恢复。

### 4.3 风险清单（按优先级）

| 风险 | 概率/影响 | 证据/原因 | 缓解与决策点 |
|---|---|---|---|
| **R1 供电/硬件路线未确认（最大）** | 中 / 高（H1 直接失败） | `aw8697_haptic@5A` 无 `vdd-supply`；`vdd_hap_boost` 无 GPIO 且仅被 `qcom,haptics@c000` 引用；可能由 PMIC/常开 rail 供电，也可能实际走 PMIC LRA；DT 无法回答 | H1 用 `sweetht=1/2` 实测 ID 是唯一判据；失败时先查 TLMM/线序，再只读检查供电；**绝不写 PMIC**；确认必须动 PMIC/boost → 停，向用户报告并请求单独授权；若确认板子走 `qcom,haptics@c000`，停掉 AW8697 路线、另立设计 |
| R2 bit-bang/引脚/tile 错 | 中 / 中 | 首次在 60/61/72/47 上跑；DTS aliases 路径与 SOUTH tile 看似不一致；外部上拉未知 | 复用 `sweet_speaker`/`sweet_touch` 同 tile 已验证节奏；日志打印 CFG/IO/空闲电平；失败先 `recover` 再低速重试；stage 1 先跑、stage 2 再跑；必要时把 `delay(4)` 放慢到 `delay(8)` 或换 `sweet_touch` 的 bb 实现 |
| R3 HAL 永久缓存 open 失败 | 确定（若节点晚建）/ 高（H4 完全无感） | `hal/audio_plugin.c:996-1002` 只在 `haptic==-1` 时 open，失败置 `-2` 永不重试；H1 也必须建节点 | `sweet_haptic_init()` **同步**建 `/dev/hakios-haptic`；线程只做 bring-up；H1 `d_write` 丢弃而非失败；验收检查 `ready` 日志；任何需要触感的启动都必须带 `sweetht` |
| R4 root30 无 fw，H2 被阻塞 | 确定 / H2 阻塞（不影响 H1） | root30 只读核实：`/fw` 仅 20 个 adsp 文件 | H1 不读 fw；并行安排 root31 注入（`hfsvm-putfw.sh` 流程）+ 校验；`sweetht=4` 缺失文件时只打日志不 panic；备选编译期嵌入 5,765 B（不首选） |
| R5 无 fw 无法“简单播放” | 确定 / 范围受限 | apollo 播放依赖 RAM 波形表；无表时 `WAVSEQ1` 无意义 | H1 明确只验 ID+configure；不写 `GO`、不发明 RTP/CONT；H2/H3 再验证振感；向用户说明 H1 成功 ≠ 会振 |
| R6 reset/IRQ 引脚复用或时序偏差 | 低 / 中 | GPIO72 在无关 `tsif0_sync_active` 出现；apollo `hardware_reset` 虽有注释差异但实现明确；上电初态未知 | 按 apollo 实现高 5→低 5→高 5 并多留 5ms；显式写 CFG mux=GPIO；stage 1 不依赖 reset；失败打印 reset CFG/IO |
| R7 与现有驱动引脚冲突 | 低 / 低 | 已 grep：sweet_speaker 44/45、sweet_touch 36-39、sweet_mic 独立块；47/60/61/72 未占用 | 仅新文件操作 60/61/47/72；不改其它 sweet 驱动；T4 回归 |
| R8 编译/API 细节（cdev/devfs/thread/头文件） | 低 / 低 | cdev/devfs 仅 `sweet_audio`/`sweet_mic` 有模板；w3 非 git；旧补丁上下文敏感 | 严格照 `sweet_audio.c:304-322`、`sweet_bt.c:970-1005` 抄；新补丁 `0190` 仅追加、`git apply --check` 验证；不 commit |

### 4.4 预计工作量

| 阶段 | 内容 | 人日（估算） | 上机轮次 |
|---|---|---|---|
| H1 实现（stage 1–2） | 新文件（bit-bang + ID + reset + 节点 + stub write）、conf/files、sweet_ufs、补丁 0190 | 0.5–1 天 | 1 轮 |
| H1 stage 3（configure） | 移植 `configure`/`wait_standby`/`healthy`、日志；可与 H1 同一补丁 | +0.3–0.5 天 | 同一轮可验（`sweetht=3`） |
| H1 验证/回退 | T0–T4、日志判读、必要时修 bit-bang | 0.5 天 | 1 轮（失败则 +1 轮） |
| H2 fw/root | root31 注入 `/fw/aw8697_haptic.bin`（0.5 天，独立任务）+ `load_waveforms`/`sweet_adsp_fw_file` 移植（0.5–1 天） | 1–1.5 天 | 1 轮 |
| H3 单次播放 | `start_waveform`/`play_effect`/`halt`；先 wave1 再 loop11 300 ms | 0.5–1 天 | 1 轮 |
| H4 iOS serve | `serve`/`haptic_write`/gain/duty，HAL 联调 | 0.5–1 天 | 1 轮 |
| H5 调优 | 稳/增益/占空比/故障恢复 | 0.5–1 天 | 1–2 轮 |

与 M14:213-218 的估算一致（H0–H4 3–4 个上机日）；**H1 本身 1–1.5 天 + 1 轮上机**，风险主要在 R1（硬件路线），不在代码量。

---

## 5. 下一步动作清单（交给实现子代理）

### 5.1 顺序清单（H1）

1. **冻结输入快照**：确认 `w3/xnu` 当前 `bsd/dev/sweet_ufs.c` 的 59/673 行、`bsd/conf/files` 131 行、`xnu/patches` 尾号仍是 0189；`grep -rn 'sweetht\|sweet_haptic' /root/work/w3/xnu/{bsd,iokit,osfmk}` 无冲突；若被别的任务改动，按实际重定位（本文件行号是 2026-12-30 快照）。
2. **写 `bsd/dev/sweet_haptic.c`**：按 §3.1–§3.4。先落 stage 1–2，再决定是否同补丁加 stage 3（推荐加）。日志严格用 `SWEET HAPTIC:` 前缀，逐条对照 §3.5。
3. **改 `bsd/conf/files` + `sweet_ufs.c`**：只追加（§3.1）；不要动旧行上下文。
4. **生成 `0190-sweet-haptic-h1.patch`**：在副本/现有补丁流程上 `git apply --check` 或 dryrun；核对补丁只包含 3 个文件（`.c` 新增、`conf/files` 1 行、`sweet_ufs.c` 2 处）。不 commit、不 push。
5. **离线静态检查**：编译器/现有构建工具只做编译检查（如 `tools/build-m7cX.ps1` 的 dry/单文件语法，按团队现有流程；本子代理不跑）；核对没有导出未用函数警告、头文件齐全、`ARM64_BOARD_CONFIG_SWEET` 包裹正确。
6. **交接主代理上机**：T0（不传 `sweetht`）→ T1（`sweetht=1`）→ T2（`sweetht=2`）→ T3（`sweetht=3`）；串口 `grep 'SWEET HAPTIC:'` 贴回并对照 §4.1。T2 出现 `chip id 0x97 (aw8697)` 即 H1 通过。**不碰手机/USB/adb/fastboot/CI 是本研究的约束；上机由主代理按现有流程做。**
7. **并行准备 H2（不阻塞 H1）**：另开任务按 `hfsvm-putfw.sh` 流程从 root30 克隆 root31，加 `aw8697_haptic.bin` 并要求列出 `/fw` + sha256；H1 通过后再改 `sweetht=4`、`load_waveforms`、`sweet_adsp_fw_file`。
8. **H1 通过后的 Go/No-Go**：若 T2 无 ID → 停止 H2 代码投入，按 §4.3 R1/R2 诊断（只读）；若 T2 通过 → 进 H2；T3 失败但 T2 通过 → 单独查 configure 哪条写失败（可能寄存器/时序/上电），仍不写 PMIC。

### 5.2 给实现子代理的一页任务书（可直接粘贴）

> 在 w3/xnu 上做 AW8697 H1 最小驱动，**只改** `bsd/dev/sweet_haptic.c`（新增）、`bsd/conf/files`（追加 1 行）、`bsd/dev/sweet_ufs.c`（extern + 调用 2 处），产出 `xnu/patches/0190-sweet-haptic-h1.patch`，不 commit、不跑手机/CI。以 `notes/M14-haptic-h1-plan.md` 为准：
> - 引脚：TLMM `0x0f500000`，SDA=GPIO60（CFG `0x0f53c000`/IO `+4`）、SCL=GPIO61（`0x0f53d000`）、IRQ=GPIO47（`0x0f52f000`）、RESET=GPIO72（`0x0f548000`）；bit-bang 照 `sweet_speaker.c:107-270`，复位照 apollo `hardware_reset`（GPIO72 high 5ms→low 5ms→high 5ms；PIN_INT 用 47）。
> - 节点 `/dev/hakios-haptic` 必须在 `sweet_haptic_init()` **同步**建好（HAL 会永久缓存 open 失败）；H1 `d_write` 接受并丢弃（`uio_resid=0`）。不传 `sweetht` 必须零副作用：不建节点/map/线程/GPIO。
> - boot args：`sweetht`（默认 0；1=只读 ID，不 pulse reset；2=reset+ID；3=再跑 `configure()`+standby；4/5/6 不实现），`sweethtdelay`（ms，默认 2000，0..60000）。日志统一 `SWEET HAPTIC: `，核心通过行 `SWEET HAPTIC: chip id 0x97 (aw8697) at 0x5a after N attempt(s)`。
> - 不从 apollo 搬 GCC/SE/RPMh/QUP/I2C-控制器初始化；不写 PMIC；H1 不读 fw、不播放、不写 `GO`、不建 serve。`sweet_audio.c:304-322` 是 cdev/devfs 模板，`sweet_bt.c:970-1005` 是线程模板。
> - 验收：补丁通过 `git apply --check`；T0 无 `SWEET HAPTIC:`；`sweetht=2` 出现 `chip id 0x97` 且无 panic；如实现 stage 3，`sweetht=3` 出现 `healthy` + `GLB_STATE 0x00`。风险与边界见计划 §4.3。

### 5.3 仍需主代理/用户确认的问题

1. **硬件路线**：是否已知 PDRM00 的振动实际由 AW8697 驱动（而非 `qcom,haptics@c000` 的 PMIC LRA）？H1 的 `sweetht=2` 会给出答案；若已知走 PMIC LRA，请先告诉实现者，不要按本计划做 AW8697。
2. **当前 boot 的 root**：`root30.img` 是最新，但是否手机上实际使用的是 root30/root29？H1 无关；H2 的新 root31 注入前需确认当前基线镜像和 `/fw` 分支（root30 只有 ADSP）。
3. **命名**：确认使用 `sweetht`/`sweethtdelay` 取代 M14 草案的 `sweet_haptic*`（本计划默认采用；无冲突）。
4. **上机窗口**：是否需要先只交 `sweetht=1/2`（最小 diff）还是同补丁带 `=3`（推荐，省一轮构建）。若只需最小验证，先把 stage 3 留到第二补丁也可。
5. **供电失败时的授权边界**：若 ID 读不到且只读诊断指向 PMIC/boost，是否允许提交单独方案给用户审批？本计划不预设任何 PMIC 写授权。

---

## 附：证据索引（方便复核）

- `device-report/fdt.dts`：
  - `aw8697_haptic@5A` 28053-28062；`i2c@a8c000` 28036-28051；`qupv3_se11_i2c_active/sleep` 15703-15734
  - TLMM `phandle 0x51` 11744-11752；`aw_haptics`/`aw_irq_gpio_default` 16475-16493；aliases 34828-34829；GPIO72 的 tsif 出现 14759-14768
  - `regulator-haptics-boost` 32795-32802；`qcom,haptics@c000` 4741-4753（`vdd-supply=0x635` 4752）
- `hal/audio_plugin.c`：Actuator 注释 26-28；设备表 220；`haptic` 变量 983；`actuator_write` open/write/日志 996-1006
- `research/fw-pdrm00/haptic/aw8697_haptic.bin`：5,765 B，sha256 `7b2b4df43c4a6ee4ea1ee8de6be67f0dc8242847dcc906486e2973a289df7be1`
- root30 只读查看：`/root/work/ios16/root30.img`，`/fw` 20 项（adsp.*）；HAL md5 `f153ff21a8caa9f7e546e2fe9f02ae29`（68,416 B）
- `/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c`：
  - 常量/寄存器 491-557；`regs_read` 493-497；`reset_pin`/`reset_is_high` 193-206；`give_up` 560；`get/put/upd` 570-614；`healthy` 616-651；`chip_answers` 655-665；`show_registers` 669-690；`hardware_reset` 694-705；`to_standby` 709；`configure` 716-760；`wait_standby` 766-782；`load_waveforms` 790 起；`start_waveform` 877；`play_effect` 914；`serve` 1039；`prepare` 1199；`haptic_thread` 1252；`apollo_haptic_init` 1294；`quiesce` 1314
- `/root/work/w3/xnu`（2026-12-30 快照）：
  - `bsd/conf/files` sweet 条目 107-131（`sweet_mic.c` 131）；`bsd/dev/sweet_ufs.c` extern 51-59、init 661-673
  - `bsd/dev/sweet_speaker.c` 25-28、67-77、93-99、107-116、118-136、138-270、560-611
  - `bsd/dev/sweet_touch.c` 114-118、340；`bsd/dev/sweet_audio.c` 22-33、81、304-322；`bsd/dev/sweet_bt.c` 47-55、970-1005；`bsd/dev/sweet_adsp.c` 1034/1040
  - `xnu/patches/` 尾：`0189-sweet-bt-w1.patch`（`0188` 为 apple80211）
- `notes/M14-sensors-haptic-plan.md`：9（总体结论）、38-39（引脚/上拉）、45（fw 结构）、112-125（寄存器序列）、173-181（初版集成）、213-218（H0–H5）、242-244（红线/风险）
