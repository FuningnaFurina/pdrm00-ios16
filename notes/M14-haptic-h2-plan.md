# M14 振动 H2（固件下载 + 触发振动）与 root31 前瞻规划

> 状态：**规划稿**（2026-12-30 23:05 快照；由子代理 `haptic-h2-plan` 写；本次只新增本文件，未改任何其它仓库文件、未 commit/push、未改 w3/xnu）。
> 前置：`notes/M14-haptic-h1-plan.md`、`notes/M14-sensors-haptic-plan.md`、H1 实现 `.tmp/haptic-h1-impl/`（`sweet_haptic.c` 852 行）、`hal/audio_plugin.c`、`research/fw-pdrm00/haptic/aw8697_haptic.bin`。
> H1 = `sweetht=1/2/3`（只读 ID / reset+ID / +configure），补丁 0190 已提交、本地静态检查过，**真机与 CI 结果以 next-session 当时为准**；H2 以 H1 的 T2（ID `0x97`）通过为前提。

---

## 0. 一页结论（先看这里）

1. **H2 沿用 `sweetht=4/5/6` 三档，不另设 boot-arg 命名**（H1 的 `>3` 钳位改为 `>6`）：
   - `sweetht=4`：H1 的 1–3 + **载入并回读校验** `/fw/aw8697_haptic.bin`（5,765 B，基址 `0x0800`，载荷 5,761 B，32 B 分块）到 AW8697 RAM；不写 `GO`、不振。**必须 root31**。
   - `sweetht=5`：= 4 +（可选 `sweethtf0=1` 的 F0 测量，默认关）+ **单次自检**：波形 1 单次（tap，最长 1000 ms）→ 150 ms 间隔 → 波形 11 循环 `sweethtms`（默认 300，上限 1000，0 = 跳过）→ `GO=0` 停回 standby。线程跑完即结束；HAL 写入仍丢弃（这一档只给人看/听自检）。**必须 root31**。
   - `sweetht=6`：= 4 + **HAL serve**（不自动自检）：`/dev/hakios-haptic` 的 `write()` 开始统计 int16 PCM 峰值/时序，内核线程按 apollo 的 tap/loop 状态机发 `GO`/改增益/停止；iOS 的系统触感才真正由 HAL 触发。**必须 root31**。
2. **HAL 对接结论（从 `hal/audio_plugin.c` 读出的硬事实）**：HAL **不调用任何 ioctl、不 read、不 seek、无参数结构**；在首次 `actuator_write()` 调用时 `open("/dev/hakios-haptic", O_WRONLY|O_NONBLOCK)` 一次（不管 peak 是否为 0），失败置 `haptic = -2` **且以后不再重试**；成功则每次 `write(haptic, samples, frames*2)`，内容是 **int16 单声道 48 kHz** PCM（`HAKIOS_AUDIO_RATE 48000`），返回值不看。→ H2 **不需要新 ioctl**，只需要两件事：**(a)** 节点在 HAL 第一次 `actuator_write()` 前就存在（H1 在 `sweetht!=0` 时同步 `devfs_make_node`，已满足）；**(b)** `write()` 在阶段 6 把“丢弃”换成“读样本 + 统计”，由服务线程驱动马达。
3. **root31 = root30 的克隆 + 只新增 `/fw/aw8697_haptic.bin`（5,765 B，sha256 `7b2b4df4…`）**。**不要放 `/usr/local/share/firmware`**：HAL 不读固件；H2 走内核 `sweet_adsp_fw_file() → root_file() → /fw/%s`（`bsd/dev/sweet_adsp.c:1034`）。不放别的文件、不加 rectest、不改 launchd、不改 boot/system/super。
4. **不需要改 HAL 的 `-2` 问题，root31 也不修它**：`-2` 是“节点不存在/打开失败”被永久缓存，根因在节点；H1 只要传 `sweetht` 就同步建节点，所以 **H2 测试内核始终带 `sweetht=4/5/6` 即可绕过**。若某次忘了传 `sweetht` 而 iOS 已触发过触感，`-2` 会留到重启；重启并带 `sweetht` 即可。改 HAL（重编 `HakiosAudio`）不在 H2 范围。
5. **授权边界不变**：H2、root31 **不写 PMIC / SPMI / RPMh / regulator / GCC / QUP**，不改 `qcom,haptics@c000`，不碰 `vdd_hap_boost`。现有旧授权仅 GPIO6 `0x41=1`（keys，0185）。**若后续诊断证明必须写 PMIC 或使能外部供电/boost（含 `qcom,haptics@c000`），必须先停下、列明寄存器与依据、作为“需用户新授权项”申请，不得假定已授权。**
6. **补丁编号（0192 相机、0193/0194 GPU、0195/0196 BT 之后的 0197+）**，建议三拆：
   - `0197-sweet-haptic-h2-fw.patch`：阶段 4（固件载入 + 校验 + 回读）；
   - `0198-sweet-haptic-h2-play.patch`：阶段 5（`GO`/`STOP`、自检、可选 F0）；
   - `0199-sweet-haptic-h2-serve.patch`：阶段 6（HAL `write()` 统计 + serve 状态机，H2 收尾/H4 本体）。
   每个补丁**只改 `bsd/dev/sweet_haptic.c`**（无需动 `conf/files`、`sweet_ufs.c`、`sweet_adsp.c`）；若其它线占用编号则整体顺延。
7. **0185 / 0191 无关项**：任务提到的 io_map 16 MiB 是 **0191**（`osfmk/arm/io_map.c` 的 `IO_MAP_SIZE 8→16 MiB`）；**0185 是 keys 通道映射（GPIO6 0x41=1）**，不是 io_map。两者都是 kernel-only，与 root31 无关；H2 不新增 `ml_io_map`（H1 的 TLMM 0x0f500000 映射不变），H2 kernel 仍基于含 0191 的现有补丁链构建。
8. **工作量**：root31 离线 0.5–1 h；H2 代码 + 静态检查 + CI + 上机约 **1.5–2.5 人日 + 约 1 人日上机/调参**（2–4 轮 `fastboot boot`；root31 只刷一次、约 10 min）。总计约 **2–3 个工作日**（不含 CI 排队与用户操作时间）。

---

## 1. 现状与前提（H2 开写前的已核实事实）

### 1.1 H1（0190）现在有什么、缺什么

- 文件：`xnu/patches/0190-sweet-haptic-h1.patch`（33,009 B，sha256 `5b0b89cf…`）；w3 树 `bsd/dev/sweet_haptic.c` 852 行、md5 `bb3c1b86…`；`bsd/conf/files` +1 行；`bsd/dev/sweet_ufs.c` +5 行（`sweet_haptic_init()` 在 `:678`，紧跟 `sweet_adsp_init()`）。
- 能做什么：TLMM bit-bang I2C（SDA=GPIO60、SCL=GPIO61、IRQ=GPIO47、RESET=GPIO72；映射 `0x0f500000` 1 MiB）；`sweetht=1` 只读、`2` reset+读 ID、`3` 追加 `haptic_configure()`（aw8697 全套寄存器 + offset 校准 + BEMF + boost 配置 + healthy）；**`sweetht` 缺省/0 零副作用**；`sweethtdelay`（默认 2000 ms）后才动总线；`/dev/hakios-haptic`（0666）在 `sweet_haptic_init()` 里**同步**建节点，先于线程 bring-up；失败/中断后 `haptic_give_up()`，线程末尾把 reset 拉低。
- 不做什么：不读 fw、不写 RAM、不写 `GO`、不播放、不 serve、不写 PMIC/SPMI/RPMh；`sweetht>3` 目前会钳到 3 并打印 `this patch only has stages 1..3 ... using stage 3`。`sweet_haptic_write()` 目前只是 `uio_setresid(uio, 0); return 0;`（不读样本）。
- 可直接复用的 H1 内部函数（行号为 22:46 快照）：`haptic_get` L420、`haptic_put` L433、`haptic_upd` L455、`haptic_healthy` L475、`haptic_to_standby` L533、`haptic_wait_standby` L540、`haptic_read_regs` L291、`haptic_write_regs` L325、`haptic_wait_ms` L157、`haptic_give_up` L410、`haptic_show_registers` L507、`haptic_hardware_reset` L560、`haptic_configure` L578、`haptic_chip_id` L660、`haptic_map_pins` L696、`sweet_haptic_thread` L712、`sweet_haptic_write` L799、`sweet_haptic_init` L817。
- ⚠ 命名坑：H1 的 `haptic_stop()`（L200）是 **I2C bus STOP**，不是停马达。马达停止函数必须叫 `haptic_halt()`（照 apollo）或 `haptic_playback_stop()`，`haptic_start_waveform()` 是开始，不要重名。
- ⚠ 时间函数：H1 只有 `haptic_wait_ms()`（`delay_for_interval(ms, NSEC_PER_MSEC)`）；自检/服务需要真实流逝时间（`mach_absolute_time()` + `timebase_info`，apollo 的 `now_us()` 做法）。H1 已 `#include <kern/clock.h>`（L42），H2 可在 `sweet_haptic.c` 里加 `haptic_now_us()/haptic_now_ms()` helper（用 `mach_absolute_time()`+`timebase_info` 或 `clock_get_uptime()`），不改别的文件。

### 1.2 HAL 到底怎么用这个节点（`hal/audio_plugin.c`）

- `actuator_write(const int16_t *samples, UInt32 frames)`（L987 起）：
  - 算 `peak = max(abs(sample))`；
  - `if (haptic == -1) { haptic = open("/dev/hakios-haptic", O_WRONLY | O_NONBLOCK); haptic = haptic >= 0 ? haptic : -2; }`；
  - `if (haptic >= 0) write(haptic, samples, frames * 2);`（忽略返回值）；
  - 仅前 12 次正峰值打印 `hakios: audio: the actuator plays: %u frames, peak %d of 32768%s\n`，其中 `haptic < 0` 时后缀 ` (no /dev/hakios-haptic: not felt)`。
- 设备表：`OBJECT_ACTUATOR`（uid `"Actuator"`），`output_channels = 1`，`input_channels = 0`；音频拓扑 `d22_actuator_general`。
- 格式：`HAKIOS_AUDIO_RATE` = **48000**（`hal/hakios.audio.h:22`）；16-bit LinearPCM（`hal/audio_plugin.c:313-321`），单声道 → **int16 mono 48 kHz**。
- **没有 ioctl、没有 read、没有 seek、没有参数结构**；HAL 只做 `open` + `write`（+ `close`）。HAL 的 `haptic` 在首次 `actuator_write()` 调用时惰性打开（不管 peak 是否为 0）；之后永不重试。HAL 二进制/源码 md5 与 root30 中的 `HakiosAudio` 对齐（`f153ff21a8caa9f7e546e2fe9f02ae29`，68,416 B），H2 不改它。
- 结论：**“让系统真正振动”需要的设备接口 = 一个 0666 字符设备 `/dev/hakios-haptic`，`d_write` 接受 int16 mono PCM（48 kHz），非阻塞、总返回 0 并排空 `uio`；外加一个内核服务线程把样本活动解释成波形 1 / 11 的 `GO`/增益/停止。** 节点在 H1 已同步创建。阶段 4/5 的 `write()` 可以继续丢弃；阶段 6 才需要统计 + serve。

### 1.3 固件与 root 基线

- 固件：`research/fw-pdrm00/haptic/aw8697_haptic.bin`，**5,765 B**；md5 `875ca9b8f9923c9a317b4df53e44ddaf`；sha256 `7b2b4df43c4a6ee4ea1ee8de6be67f0dc8242847dcc906486e2973a289df7be1`；来源 ColorOS 13 PDRM00 `odm.img` → `firmware/aw8697_haptic.bin`（`research/fw-pdrm00/SOURCE-cos13.md`、`notes/M10-firmware-source.md`）。首 8 字节 `25 ab 08 00 85 08 25 09`。
- root30（已核实）：`/root/work/ios16/root30.img` = `/mnt/d/hackios-images/ios16-root30.img`（D 盘全名，**17,179,869,184 B**，12-29 12:37）；md5 `dc5be57d14bf99f80c6a5fe4923cd871`；sha256 `1307b6c0a972d90176543d76fed8fadcac6e60c788b1314091e774a4dcb9fa3c`。root30 = root29 + wifid 两 plist；root29 = root25 清 rectest（`launchd-clean.plist`）。`/fw` 只有 **20** 个 ADSP 文件（`adsp.mdt`+`adsp.b00..b18`），**没有 `aw8697_haptic.bin`、没有 network 配置**。`/root/work/ios16/` 与 D 盘目前都没有 root31。
- root30 是开发测试盘（旧录音/WiFi 偏好/日志/TCC 可能残留）；**H2 不清理这些**（与振动无关、风险大）；root31 只做“+1 个 `/fw` 文件”。
- 参考实现：
  - **apollo**：`/root/work/apollo/clean/bsd__dev__hakios.apollo_haptic.c`（1,330 行；设备树副本 `/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c`，1,324 行）——同款 AW8697（小米 10T），**RAM 载入、play/halt、serve/tap/loop/gain/duty 全套**；H2 的寄存器序列与状态机主要抄它；把 `hakios_image_file("fw","aw8697_haptic.bin",…)` 换成 `sweet_adsp_fw_file("aw8697_haptic.bin",&size)`。
  - **haxi0 instantnoodle**（OnePlus，AW8697 专用）：`configure_aw8697()`、`load_waveforms()`、`a7_start/a7_sleep/a7_stop`；FIFO 阈值与 UVLO mask/单次 boost 的细节比 apollo 更“AW8697 专版”，**播放时采用它的做法**（见 §4.3）；其 configure 数值与 H1 不同，H2 **不擅改 H1 configure**。
  - **主线上游 AW8697 驱动 v3**（Armandas Kvietkus，2026-10-13，POCO F3 实测）：寄存器表、RAM 初始化、`f0_calibrate`（F0 测量 + `TRIMLRA`）——**F0 唯一可抄的成熟流程**；见 §4.2。
- 读 `/fw` 的现成 API（**直接用，不新增文件读取代码**）：
  - `const uint8_t *sweet_adsp_fw_file(const char *name, uint64_t *size);`（`bsd/dev/sweet_adsp.c:1034`，原型 `bsd/sys/hakios.audio.h:80`）→ 内部 `root_file(name,size)` 读 `/fw/%s` 整文件到内核内存（kalloc 副本，`*ours`）；
  - `void sweet_adsp_fw_free(const uint8_t *data, uint64_t size);`（`:1040`，`kfree_data`）；原型 `hakios.audio.h:81`。
  - 与 apollo 的差别：apollo 的 `hakios_image_file()` 可能返回镜像内指针（曾 kfree panic，所以 apollo 不 free）；`sweet_adsp_fw_file()` 明确是“内存中的副本、可归还”，H2 用 `sweet_adsp_fw_free()` 释放是安全的。
  - 需要在 `sweet_haptic.c` 加 `#include <sys/hakios.audio.h>`（H1 的 include 列表到 `pexpert/pexpert.h` 为止，没有该头，也没有 `sweet_adsp_fw_file` 的声明）。
  - 读取时机：H1 线程 `sweethtdelay` 默认 2000 ms，在 root 已挂载之后（`sweet_adsp_init()` 同样在 `sweet_ufs_init()` 后由线程读 `/fw`）；为防极早启动时 root 尚未就绪，H2 在 `sweet_adsp_fw_file` 返回 NULL 时 **`haptic_wait_ms(500)` 重试 3 次**，仍 NULL 才报“缺失”。

### 1.4 供电/PMIC（H2 的硬边界，详细见 §6）

- DTS `aw8697_haptic@5A`：无 `vdd-supply`/`vddio`/`vbus`；reset=GPIO72、IRQ=GPIO47、I2C=GPIO60/61；`qcom,haptics@c000`（pm8150b）另有 `vdd_hap_boost`（`regulator-fixed`，无 GPIO，无 always-on/boot-on，仅被 `qcom,haptics@c000` 引用）——**与 AW8697 无 DT 关联**。AW8697 自身是片内 boost（`BSTDBG1-4`、`BSTCFG`、`SYSCTRL[1]` + `BST_AUTO[2]=0`）。
- 结论：H1/H2 假设 **AW8697 的数字/模拟供电由 PMIC 常开 rail 或 bootloader 已使能**（T2 ID 0x97 只证明数字 I/O 与总线通）；H2 **不写任何 PMIC/SPMI/RPMh/regulator/GCC/QUP**。若载入成功但马达完全不响应，把“供电/boost rail 是否需 PMIC 写”列为待查项；**任何 PMIC 写都属需用户新授权项**（§6）。

---

## 2. H2 总设计：三档语义、启动参数、线程结构

### 2.1 `sweetht` 阶段表（H2 定义）

| `sweetht` | 做什么 | 是否要 root31 | 马达动作 | 预计日志（`SWEET HAPTIC:` 前缀） |
|---|---|---|---|---|
| 缺省 / 0 | 不解析、不建节点、不建线程、不映射 TLMM（零副作用） | 否 | 无 | **无任何 `SWEET HAPTIC:`** |
| 1 | H1：映射引脚、只读 ID（不改 reset、不写寄存器） | 否 | 无 | H1 原文 |
| 2 | H1：reset 时序 + 读 ID（硬判据 `chip id 0x97 (aw8697) at 0x5a after N attempt(s)`） | 否 | 无 | H1 原文 |
| 3 | H1：2 + `haptic_configure()` + `healthy` + standby | 否 | 无 | H1 原文 |
| **4** | 1–3 + **`haptic_load_waveforms()`**：校验文件 → RAMINIT → 写 5,761 B → 回读比对 → 关 RAMINIT → standby → healthy；**不写 `GO`** | **是** | 无 | 见 §3.6 示例（`firmware: ...` / `waveforms: ...` / `healthy: after the waveforms` / `GLB_STATE 0x00 (standby); waveforms loaded (stage 4)`） |
| **5** | 4 +（`sweethtf0=1` 才做 F0 测量）+ **自检**：`GO` 播波形 1 一次 → 等回 standby（≤1000 ms）→ 停稳 → 150 ms → 波形 11 循环 `sweethtms` ms（默认 300，0 跳过，上限 1000）→ `GO=0`、等 standby、`to_standby`、healthy；线程结束（写入仍丢弃） | **是** | **短“嗒” + 约 0.3 s 连续振**（用户实感） | 见 §4.4（`tap: waveform 1 once: back in standby after N ms ...` / `vibration: waveform 11 repeated for 300 ms ... back in standby ...`） |
| **6** | 4 + **serve**（不自检、不额外播）：`sweet_haptic_write()` 统计 PCM，线程进入 §7 的 tap/loop/duty 状态机；永不返回直到 `haptic_broken` | **是** | **iOS 触感由 HAL 写入触发** | 见 §7.4（`tap N: ...` / `vibration N: ...` / 每 50 ms `healthy: while playing`） |

- `sweetht>6` 钳到 6 并打印 `sweetht=%u: this patch only has stages 1..6 ... using stage 6`（0197 时支持到 4、0198 到 5、0199 到 6，逐补丁改钳位与提示）。
- `sweetht=5` 是**一次性自检**不是常驻服务：自检完线程 `thread_terminate()`，芯片 standby；HAL 后续写入仍按 H1 丢弃（HAL 日志会显示 `plays` 但马达不会动，属预期，别误判）；**iOS 系统触感必须用 `sweetht=6`**。
- `sweetht=6` 不自检：若 iOS 一直没触感写入，马达保持静默是正常的；要听自检请用 `sweetht=5`。
- `sweetht=4` 只载入：马达静默是**成功判据的一部分**（证明不是 configure 意外触发），不能把“没振”当失败。

### 2.2 新增/沿用的 boot-arg 一览

| 参数 | 默认 | 适用阶段 | 含义 / 边界 |
|---|---|---|---|
| `sweetht` | 0（off） | 1–6 | 阶段；H2 测试用 4/5/6；**别省**（见 §9.6 的 `-2`） |
| `sweethtdelay` | 2000 ms | 1–6 | H1 已有；H2 默认不改（0..60000，H1 已钳）；改 3000 可作 root 未就绪时的排查旋钮 |
| `sweethtms` | 300 ms | 5 | 波形 11 循环时长；0 = 跳过循环只测波形 1；上限 1000（clamp）；给 1000 可做最长连续试验 |
| `sweethtf0` | 0（关） | 5、6 | 1 = 载入后、播放/serve 前跑 F0 测量 + 写 `TRIMLRA`；**首轮 H2 不建议开**（§4.2） |

- 参数解析用 `PE_parse_boot_argn("sweethtms", &ms, sizeof ms)`；`unsigned` 解析后 clamp。
- 兼容性：H1 已占用的 `sweetht`/`sweethtdelay` 名不变；H2 不引入与现有 boot-arg 冲突的名字（`grep -rn "sweetht" xnu` 核对）。

### 2.3 线程结构（`sweet_haptic_thread()` 增量）

```c
/* after haptic_configure() succeeded and standby is confirmed ... */
if (stage >= 4) {
        if (!haptic_load_waveforms()) {
                printf("SWEET HAPTIC: sweetht=%u: the waveforms are NOT loaded; the chip is left in standby and nothing is played\n", stage);
                goto done;                      /* 非 I2C 错误的失败：不 give_up，芯片留在 standby */
        }
        if (stage >= 5 && f0) {
                if (!haptic_f0_calibrate())
                        printf("SWEET HAPTIC: f0: the measurement failed; the factory trim stays; carrying on\n");
                if (haptic_broken) goto done;
        }
        if (stage == 5) {
                (void)haptic_self_test();       /* logs; faults -> give_up */
        } else if (stage == 6) {
                haptic_serve();                 /* never returns unless haptic_broken */
        }
}
done:
        if (haptic_broken) haptic_reset_pin(false);   /* H1 已有：失败后 reset 拉低 */
        thread_terminate(current_thread());
```

- `stage==4`：`haptic_self_test`/`serve` 都不进，打印完成日志后线程结束（节点保留，写入丢弃）。
- `stage==5`：自检线程结束；节点保留但**无服务**（`sweet_haptic_write` 仍 H1 丢弃）。
- `stage==6`：`haptic_serve()` 常驻；`sweet_haptic_write()` 需在 `stage==6 && haptic_ram_loaded` 时读样本统计，否则走 H1 丢弃路径。
- 所有失败都在线程内收口，不 `panic()`、不阻塞系统启动；`sweet_haptic_init()` 仍然只建节点 + 起线程。

---

## 3. 固件载入（0197 / `sweetht=4`）

### 3.1 文件格式与校验（PDRM00 的 `aw8697_haptic.bin`）

| 偏移 | 长度 | 含义 | 实测值 |
|---|---|---|---|
| `[0..1]` | 2 | 大端 16-bit 校验和 = `sum(file[2..size-1]) & 0xffff` | `0x25ab` |
| `[2..3]` | 2 | 大端 RAM 基址 | `0x0800` |
| `[4..size-1]` | `size-4` | 载荷（version + 波形地址表 + 波形数据；AW8697 的容器格式，由 Android 库生成） | 5,761 B；末地址 `0x0800+5761-1 = 0x1e80`（在 8 KiB RAM `0x0000..0x1fff` 内） |

- 校验：`uint16_t sum = 0; for (i = 2; i < size; i++) sum += file[i];` 必须等于 `(file[0]<<8)|file[1]`；**不通过绝不下发任何 RAM 写**。
- 结构校验：`size >= 8`、`size <= 0x10000`、`base >= 0x0800`、`(uint64_t)base + (size - 4) <= 0x2000`；不通过也不写。
- **不要**照主线上游驱动那样再写 5 字节 header（主线用的是自己的 `{version=1, start=0x0805, end=…}` 5 字节头 + 波形）；PDRM00 文件是 apollo/haxi0 使用的 Android 容器，**从 `file+4` 起原样写入**，不再加头。
- 文件路径固定 `/fw/aw8697_haptic.bin`（`sweet_adsp_fw_file("aw8697_haptic.bin", &size)` → `/fw/aw8697_haptic.bin`）。

### 3.2 寄存器级序列（`haptic_load_waveforms()`，逐条对应地址）

前置：`haptic_configure()` 已成功、`healthy("after the configuration")` 通过、`GLB_STATE[3:0]==0`（H1 的 `haptic_wait_standby(250)` 已确认）。**顺序不能反**：offset 校准会碰 RAM/DETCTRL，必须先 configure 后 load；load 之后**不要再跑 configure**。

| 步 | 操作 | 寄存器（地址） | 值 | 说明 / 失败处理 |
|---|---|---|---|---|
| 1 | 再次确认 standby | `GLB_STATE` (0x46) | `[3:0]==0` | `haptic_wait_standby(250)`；不 standby → `haptic_give_up("the chip is not in standby before the waveforms")` |
| 2 | 开 RAM 初始化 | `SYSCTRL` (0x04) | `|= 0x20`（`upd(0x04,0x20,0x20)`） | RAMINIT=1；读回可选，日志打 `SYSCTRL 0x%02x` |
| 3 | RAM 基址 | `BASEADDRH` (0x21) / `BASEADDRL` (0x22) | `0x08` / `0x00` | 来自 `file[2..3]`，不是常量 |
| 4 | FIFO 阈值 AE | `FIFO_AEH` (0x23) / `FIFO_AEL` (0x24) | `ae = base >> 1 = 0x0400` → `0x04` / `0x00` | **OnePlus/haxi0 约定**（`ae=base>>1`、`af=base-(base>>2)`）；apollo 用 `ae=base>>2=0x0200`，主线上游不写 FIFO。RAM 模式下 FIFO 阈值并非必需，但 OnePlus 的 AW8697 专版这样做；若播放异常可 A/B（§4.3、R2） |
| 5 | FIFO 阈值 AF | `FIFO_AFH` (0x25) / `FIFO_AFL` (0x26) | `af = base - (base >> 2) = 0x0600` → `0x06` / `0x00` | 两派相同（0x0600） |
| 6 | RAM 写指针 | `RAMADDRH` (0x40) / `RAMADDRL` (0x41) | `0x08` / `0x00`（用 `haptic_write_regs(AW_RAMADDRH, addr, 2)` 一次写两字节） | 之后 `RAMDATA` 端口自动递增；回读前要重新写一次地址 |
| 7 | 写载荷 | `RAMDATA` (0x42) | `file[4 .. size-1]`，每块 **32 B**，共 180 整块 + 1 字节（5,761 B → 181 次 `haptic_write_regs`） | `haptic_write_regs(AW_RAMDATA, p, n)`（多次 I2C 事务）；**块间无显式延时**；读回前不读 0x42；`haptic_delay()` 当前 `delay(4)`（约 100–110 µs/B → 32 B ≈ 3.5 ms） |
| 8 | 回读校验 | 先写 `RAMADDRH/L = 0x0800`，再 `haptic_read_regs(AW_RAMDATA, back, n)` | 每块 32 B，逐块 `memcmp` | 读回同样 181 次；任何一块不等 → 打印偏移、写/读字节，`haptic_give_up("the RAM at 0x%04x does not read back as written")`（之后线程拉低 reset） |
| 9 | 关 RAM 初始化 | `SYSCTRL` (0x04) | `&= ~0x20`（`upd(0x04,0x20,0x00)`） | RAMINIT=0 |
| 10 | 收尾确认 | `GLB_STATE` (0x46) → `haptic_healthy("after the waveforms")` | `wait_standby(250)` 成功；healthy 读 `SYSINT`（读清）并判 flags | H1 healthy 容忍 UVLO `0x20`、boost `0x80`（“told, not a fault”）；`0x40/0x04/0x02` 为 fault → give_up；`0x10/0x08`（FF_AE/FF_AF）H1 的 `SYSINT_FAULTS 0xe6` 没包含，H2 在此额外打印并视为失败（见 §5） |

- **不做**：不 `GO`、不写 `WAVSEQ*`/`WAVLOOP1`/`DATDBG`、不改 `BSTDBG*`、不重跑 configure、不动 `SYSINTM`（load 阶段不需要）。
- 读回不通过时应 `give_up()`（RAM 内容不可信，后续 `GO` 可能发出奇怪波形/故障）；文件缺失/校验错则**不要** `give_up()`（芯片没被写坏，保持 standby 即可），但也不能进阶段 5/6 的播放/serve。
- 回读后的收尾：`haptic_to_standby()` 可选（H1 的 standby 路径）；日志打 `GLB_STATE 0x00 (standby)`；`haptic_ram_loaded = true`。

### 3.3 分块、延迟、超时、耗时

- **分块 = 32 B**（apollo 与 haxi0 都用 32 B；H1 的 `haptic_write_regs` 支持多字节）。180×32 + 1 = 5,761 B；回读同理。不要用一次性大块（bit-bang 缓冲与 `haptic_write_regs` 的栈/事务长度未验证），不要逐字节单独写。
- **延时**：块间不加延时；只在块内依赖 H1 的 `haptic_delay()`（`delay(4)`，每半 bit cell）。`haptic_wait_ms()` 只在等待 standby / 重试 / 自检间隔时用。
- **超时**：
  - 单字节/单块 I2C：H1 `HAPTIC_SCL_POLLS 25000`（25 ms 轮询）与 `haptic_tx/rx` 的 error 返回；260 ms? 逐次传播；遇到 NACK/timeout 立即失败、不再写后续块。
  - 整体耗时（估算）：写 5,761 B ≈ 0.6–0.7 s；回读 ≈ 0.6–1.2 s（读每字节多一个 ack 往返）；**总约 1.2–2.0 s**；加上启动 2 s（`sweethtdelay`）+ 3×500 ms 缺失重试最多 +1 s → 最坏 +3 s 启动，可接受（启动到 SpringBoard 数十秒）。
  - `haptic_wait_standby(250)` 超时（250 ms）→ 失败；RAM 写入本身没有独立 watchdog；如果担心卡死，可在每 32 块（约 1 KiB）检查一次已耗时，超过 1500 ms 就放弃并 `give_up("the waveform write took too long")`（可选，非必需）。
  - 回读完后 `haptic_wait_standby(250)`；`healthy` 读 `SYSINT`。
- **重载**：H2 不做运行中重载；每次启动只 load 一次（configure 之后）。AW8697 在 standby 下 RAM 保持；软重启/重新上电后下次启动重新 load。若 H4 未来要“运行中复位芯片后重载”，可保留 5.7 KB 缓冲并再次调用同一函数；H2 先用完 `sweet_adsp_fw_free()` 归还（或保留到线程结束，5.7 KB 可忽略；二选一，建议统一 free 以免泄漏）。

### 3.4 文件读取失败与回退（`sweetht=4` 在 root30 上的预期）

- root30（无 `/fw/aw8697_haptic.bin`）：`sweet_adsp_fw_file` 返回 NULL（重试 3 次），H2 打印：
  ```
  SWEET HAPTIC: firmware: /fw/aw8697_haptic.bin could not be read after 3 tries (root30 has no such file: root31 is needed)
  SWEET HAPTIC: sweetht=4: the waveforms are NOT loaded; the chip is left in standby and nothing is played
  ```
  不 panic、不写 RAM、不写 `GO`、不 `give_up`（芯片原本 configure 成功，仍 standby）；线程结束，`/dev/hakios-haptic` 仍存在（HAL 可 open，写入丢弃）。**这就是 H2 在 root30 上的预期负结果**；如果期间看到 `GO`/振感/`healthy` 报 fault，那是 bug。
- 文件存在但 `size<8` / `size>0x10000` / 校验错 / 基址越界：打印具体原因（`size`、`sum` vs `want`、`base`、`end`），不写芯片。
- 文件读到了、但 I2C 写失败/回读不等/standby 超时：`haptic_give_up(...)`；日志说清失败位置（寄存器 / 偏移 / 块号 / 写读字节）；线程末尾 `haptic_reset_pin(false)`（H1 已有收尾行为）；**不写 `GO`**；重启（或下一轮）重新来。
- 若 `sweet_adsp_fw_file` 在 root31 上也失败：先看 `sweethtdelay` 是否太早（可试 3000/5000）、确认 root31 `/fw` 列表、确认 `root_file` 的 `/fw` 挂载路径；必要时在串口日志里找 `SWEET ADSP` 对 `/fw` 的报错。
- 3 次重试仅用于“root 可能还没挂好”；**不要无限重试**（避免启动卡住/日志风暴）。

### 3.5 预期日志（示例；时间/十六进制为示意，实现时按 H1 风格统一）

```
SWEET HAPTIC: firmware: /fw/aw8697_haptic.bin is 5765 bytes: checksum 0x25ab, base 0x0800, 5761 bytes of waveforms (ends at 0x1e80)
SWEET HAPTIC: firmware: the bytes add up: 0x25ab = sum of the 5763 bytes after them
SWEET HAPTIC: waveforms: standby confirmed; RAMINIT on (SYSCTRL 0x24); base 0x0800, FIFO AE 0x0400, AF 0x0600
SWEET HAPTIC: waveforms: 5761 bytes from 0x0800 written in 181 chunks of 32 bytes in 641 ms; RAMADDR back to 0x0800 for the read-back
SWEET HAPTIC: waveforms: 5761 bytes read back as written (181 chunks, 702 ms)
SWEET HAPTIC: waveforms: RAMINIT off; the waveforms are in the chip's RAM and read back as written (1343 ms)
SWEET HAPTIC: healthy: after the waveforms: SYSINT 0x00, no fault
SWEET HAPTIC: GLB_STATE 0x00 (standby); waveforms loaded (stage 4); the motor stays still
```

（如果 `haptic_put/upd` 自己已经逐寄存器打印，保持 H1 已有格式即可，不要重复刷屏；`show_registers` 的 dump 在 RAM 载入前后都可选，**它跳过 0x42 RAMDATA**，不会扰动 RAM。）

### 3.6 代码骨架（0197；行号/命名以实际 0190 文件为准）

```c
#include <sys/hakios.audio.h>   /* sweet_adsp_fw_file / sweet_adsp_fw_free (hakios.audio.h:80-81) */

#define HAPTIC_FW_NAME          "aw8697_haptic.bin"
#define HAPTIC_RAM_BASE         0x0800u
#define HAPTIC_RAM_END          0x2000u          /* AW8697: 8 KiB of RAM */
#define HAPTIC_RAM_CHUNK        32u              /* apollo & haxi0 both use 32 bytes */
#define HAPTIC_GAIN             0x80u            /* Android's full gain, DATDBG */
#define HAPTIC_MAX_MS           1000u
#define HAPTIC_TEST_MS_DEFAULT  300u

static bool haptic_ram_loaded;

static bool
haptic_load_waveforms(void)
{
        const uint8_t *file = NULL;
        uint64_t size = 0;
        uint32_t length, at, started, wrote = 0, read = 0;
        uint16_t want, sum = 0, base;
        uint8_t back[HAPTIC_RAM_CHUNK], addr[2];
        bool ok = false;

        for (unsigned attempt = 0; attempt < 3 && file == NULL; attempt++) {
                file = sweet_adsp_fw_file(HAPTIC_FW_NAME, &size);
                if (file == NULL && attempt < 2)
                        haptic_wait_ms(500);
        }
        if (file == NULL) {
                printf("SWEET HAPTIC: firmware: /fw/%s could not be read after 3 tries (root30 has no such file: root31 is needed)\n", HAPTIC_FW_NAME);
                return false;
        }
        want = (uint16_t)((file[0] << 8) | file[1]);
        base = (uint16_t)((file[2] << 8) | file[3]);
        for (uint64_t i = 2; i < size; i++)
                sum = (uint16_t)(sum + file[i]);
        length = (uint32_t)size - 4;
        printf("SWEET HAPTIC: firmware: /fw/%s is %llu bytes: checksum 0x%04x, base 0x%04x, %u bytes of waveforms (ends at 0x%04x)\n",
            HAPTIC_FW_NAME, size, want, base, length, base + length);
        if (size < 8 || size > 0x10000 || sum != want || base < HAPTIC_RAM_BASE ||
            (uint64_t)base + length > HAPTIC_RAM_END) {
                printf("SWEET HAPTIC: firmware: not usable (size %llu, sum 0x%04x vs 0x%04x, base 0x%04x, end 0x%04x); nothing is written\n", ...);
                goto out;
        }
        if (!haptic_wait_standby(250)) { haptic_give_up("the chip is not in standby before the waveforms"); goto out; }
        if (!haptic_upd(AW_SYSCTRL, 0x20, 0x20)) goto out;             /* RAMINIT on */
        addr[0] = (uint8_t)(base >> 8); addr[1] = (uint8_t)base;
        if (!haptic_put(AW_BASEADDRH, addr[0]) || !haptic_put(AW_BASEADDRL, addr[1])) goto out;
        {   uint16_t ae = (uint16_t)(base >> 1), af = (uint16_t)(base - (base >> 2));
            if (!haptic_put(AW_FIFO_AEH, ae >> 8) || !haptic_put(AW_FIFO_AEL, ae) ||
                !haptic_put(AW_FIFO_AFH, af >> 8) || !haptic_put(AW_FIFO_AFL, af)) goto out;
        }
        if (!haptic_write_regs(AW_RAMADDRH, addr, 2)) goto out;
        started = haptic_now_ms();
        for (at = 0; at < length; at += HAPTIC_RAM_CHUNK) {
                uint32_t n = length - at; if (n > HAPTIC_RAM_CHUNK) n = HAPTIC_RAM_CHUNK;
                if (haptic_write_regs(AW_RAMDATA, file + 4 + at, n) != 0) {
                        haptic_give_up("the waveform data could not be written to the RAM");
                        goto out;
                }
                wrote += n;
        }
        if (!haptic_write_regs(AW_RAMADDRH, addr, 2)) goto out;         /* back to the start for read-back */
        for (at = 0; at < length; at += HAPTIC_RAM_CHUNK) {
                uint32_t n = length - at; if (n > HAPTIC_RAM_CHUNK) n = HAPTIC_RAM_CHUNK;
                if (haptic_read_regs(AW_RAMDATA, back, n) != 0) {
                        haptic_give_up("the waveform data could not be read back from the RAM");
                        goto out;
                }
                if (memcmp(back, file + 4 + at, n) != 0) {
                        printf("SWEET HAPTIC: waveforms: the RAM at 0x%04x does not read back as written: wrote %02x %02x..., read %02x %02x...\n", ...);
                        haptic_give_up("the RAM does not read back as written");
                        goto out;
                }
                read += n;
        }
        if (!haptic_upd(AW_SYSCTRL, 0x20, 0x00)) goto out;             /* RAMINIT off */
        if (!haptic_wait_standby(250)) { haptic_give_up("the chip is not in standby after the waveforms"); goto out; }
        if (!haptic_healthy("after the waveforms")) goto out;
        haptic_ram_loaded = true;
        printf("SWEET HAPTIC: waveforms: RAMINIT off; %u bytes written and %u read back in %u chunks, %u ms\n", wrote, read, (length + 31) / 32, haptic_now_ms() - started);
        printf("SWEET HAPTIC: GLB_STATE 0x00 (standby); waveforms loaded (stage 4); the motor stays still\n");
        ok = true;
out:
        if (file != NULL) sweet_adsp_fw_free(file, size);
        return ok;
}
```

- `haptic_now_ms()`：`mach_absolute_time()` 经 `timebase_info` 换算（或 `clock_get_uptime`）；可放文件静态 helper。
- 实际实现可把「校验通过」与「完全载入成功」分开日志，便于在 root30 上分清“文件缺失”和“载入失败”。
- `haptic_give_up()` 只置 `haptic_broken`，H1 线程末尾统一拉低 reset；不要在 `haptic_load_waveforms()` 内自己 `haptic_reset_pin(false)` 后再继续用总线。

---

## 4. 配置（F0 等）与触发振动（0198 / `sweetht=5`）

### 4.1 configure：沿用 H1，不在 H2 改

- H1 的 `haptic_configure()`（L578–L648）已经在做：软复位 `0xaa` → 等 2 ms → 读 ID `0x97` → `to_standby` → `PWMDBG[6:5]=2`（24 kHz）→ `BSTDBG1/2/3 = 0x30/0xeb/0xd4` → `0x4d=0x12`、`0x5d=0x68` → `ANADBG[3:2]=3`（4.65 A）→ `BSTCFG[2:0]=5`（3.5 A）→ `DETCTRL[5]=1` → `PWMPRC[7]=0`、`PRLVL[7]=0` → `BST_AUTO[2]=0` → **offset calibration**（`SYSCTRL|=0x20`、`DETCTRL|=0x01`，轮询 DETCTRL bit0 ≤500 ms，`SYSCTRL&=~0x20`，`ADCTEST|=0x40`）→ BEMF `0x74..0x77=00 08 03 f8` → **`BSTDBG4[5:1]=0x11<<1`（写 `0x22`）** → `healthy("after the configuration")`。
- **H2 不修改这些值**（它们来自 apollo 对同款 AW8697 的已验证配置；且 H1 真机 T3 尚未回填，先保持单一变量）。只有一个顺序约定：**configure 在前、load 在后**，不要 load 后再 configure。
- 已知差异（仅作将来 A/B 线索，**不放进 0197/0198 首版**）：OnePlus/haxi0 的 configure 里是 `ANADBG |= 0x0f`、`BSTCFG |= 0x07`、`DETCTRL |= 0x20`、`0x31=0x30 0x32=0xeb 0x33=0xd4 0x4d=0x12 0x5d=0x68`、`BSTDBG4[5:1]=0x11<<1`，且它把 **BSTDBG4 放在 configure 里写**；H1 把 BSTDBG4 放最后写；两者有些许次序/掩码差异。若 H2 载入通过但完全无振感/力度异常，再考虑按 haxi0 值做对照实验（一次只改一组）。
- H1 用 `SYSINTM` 只设了 UVLO mask（`to_standby` 里 `SYSINTM |= 0x20`）；H2 播放前按 §4.3 清 `SYSINTM[5]`、播完 `to_standby` 再置回。

### 4.2 F0 测量与 `TRIMLRA`（可选，默认关；只有 `sweethtf0=1` 才跑）

- 来源：主线上游 AW8697 驱动 v3 的 `aw8697_f0_calibrate()/aw8697_f0_measure()`（唯一成熟参考）；OnePlus 与 apollo 都**不**做 F0，保留出厂 trim。**首轮 H2 建议 `sweethtf0=0`**：先证明 RAM 载入 + 波形播放，再评估 F0。
- 目的：给 PDRM00 的 LRA 测谐振频率 `f0`，把差值换算成 `TRIMLRA`（0x5b，[5:0]）写回；可能改善振感/效率，但也会在测量时让马达发出短促“嗡”（CONT 模式），并引入额外写寄存器风险。
- 需要的常量（主线）：`F0_CLK_DHZ = 3846154`、`F0_REF_DHZ = 1700`（=170.0 Hz，单位 0.1 Hz）、容差 ±7%（1581–1819）、每单位 400 步；`f0 = 3846154 / period`（period 为 `FLRAF0H/L` 大端 16 位，读回周期）；`step = round((f0 - 1700) * 400 / f0)`，写入 `TRIMLRA = step & 0x3f`。
- 序列（在 load 成功后、自检/serve 前；先 `haptic_wait_standby(250)`）：

| 步 | 操作 | 寄存器（地址） | 值 | 说明 |
|---|---|---|---|---|
| 0 | 保存原值 | `TRIMLRA` (0x5b) | 读 1 字节保存 | **失败/越界时恢复原值**，不要把出厂 trim 留在 0 |
| 1 | 写 0 开始测 | `TRIMLRA` (0x5b) | `0x00` | 主线先清零再测 |
| 2 | 进 CONT 模式+boost | `SYSCTRL` (0x04) | `upd(0x04, 0x0f, 0x0a)`：bits3:2=2 (CONT)、bit1=1 (boost)、bit0=0 | 非 RAM 模式；只在这里临时用 |
| 3 | 开 F0 检测 | `CONTCTRL` (0x48) | 写 `0x04`（F0_DETECT；会清 CLOSE_PLAYBACK 0x08） | 主线 `regmap_update_bits(CONTCTRL, 0x04, 0x04)` |
| 4 | 测频模拟前端 | `DATCTRL` (0x2b) / `ANACTRL` (0x36) | `DATCTRL |= 0xc0`（FC_1000HZ [7:6] + LPF_EN [5]）；`ANACTRL |= 0x20`（LRA_SRC_REG） | 保存原值以便恢复 |
| 5 | 频率控制字 | `FPREH` (0x49) / `FPREL` (0x4a) | `0x08` / `0xd6`（`fpre = 3846154/1700 = 2262`） | 大端 16 位 |
| 6 | 驱动/计数参数 | `DRVLVL` (0x7b) / `NUMF01` (0x7d) / `NUMF02` (0x7e) / `NUMF03` (0x7f) | `0x49` / `0x93`（PRE=9, WAIT=3）/ `0x01` / `0x1f` | 主线 f0_measure 固定值 |
| 7 | 清旧中断 | 读 `SYSINT` (0x02) | 读一次清除 | |
| 8 | 启动 | `GO` (0x05) | `0x01` | CONT 模式下开始测量 |
| 9 | 等完成 | `SYSINT` (0x02) | 轮询 bit0 `DONEI`，每 10 ms，上限 **500 ms** | 超时 → 失败：`GO=0`、等 standby、恢复原 `TRIMLRA` 与寄存器、返回 false（不致命，自检继续） |
| 10 | 读周期 | `FLRAF0H` (0x68) / `FLRAF0L` (0x69) | 大端 16 位 `period` | `f0 = 3846154 / period`（0.1 Hz） |
| 11 | 停止 | `GO=0` → `haptic_wait_standby(250)` → `CONTCTRL` 恢复/写 `CLOSE_PLAYBACK` (0x08，清 F0_DETECT) | | 主张 `stop` 与 `CONTCTRL` 写 8 |
| 12 | 判定/写 trim | `TRIMLRA` (0x5b) | 仅在 `f0` 在 1700±7% 且 step 合理时写 `step & 0x3f`；否则恢复步 0 保存的原值 | 日志：`f0: period 0x%04x -> %u.%u Hz; trim 0x%02x (was 0x%02x)`；失败：`f0: ... out of range, the factory trim 0x%02x is kept` |
| 13 | 恢复模拟前端（建议） | `DATCTRL`、`ANACTRL`、`FPREH/L`、`DRVLVL`、`NUMF01-03` | 恢复步 0 保存值（至少 `DATCTRL`/`ANACTRL`） | 主线不恢复这些；H2 保守恢复，避免影响后续 RAM 播放 |

- 风险与建议：F0 测量会实际驱动马达（CONT 模式），**只在阶段 5/6 已能正常振之后再做**；`sweethtf0=1` 放在 0198 的可选功能里，默认 0。若测量超时/越界：**必须恢复原 `TRIMLRA`**，并继续自检/查看是否只是 F0 不支持；不要因为 F0 失败就否定 RAM 播放。
- 另：主线用 `DRVLVL=0x49` 是它自己板子的驱动电平；PDRM00 的 LRA 是否适用未知——这也是首选不默认开 F0 的理由之一。

### 4.3 触发振动：`haptic_start_waveform()` / `haptic_halt()`（AW8697 的 RAM 波形模式）

采用 **haxi0/OnePlus 的 AW8697 播放序列**（兼容 apollo 的 RAM 模式），与 H1 的 `haptic_stop()`（I2C STOP）区分命名：

| 步 | 操作 | 寄存器（地址） | 单次（tap） | 循环（loop） | 说明 |
|---|---|---|---|---|---|
| 1 | 选波形 | `WAVSEQ1` (0x07) | `1`（短效果；自检）或由 serve 选 | `11`（长循环） | 波形 1–10=短效果，11=长循环（Android 表） |
| 2 | 第二波形 | `WAVSEQ2` (0x08) | `0x00` | `0x00` | |
| 3 | 循环次数 | `WAVLOOP1` (0x0f) | `0x00` | `0xf0`（[7:4]=15=forever） | apollo 同 |
| 4 | 增益 | `DATDBG` (0x39) | `0x80`（全增益；serve 时按峰值） | 同左 | Android full gain = 0x80 |
| 5 | 播放模式 | `SYSCTRL` (0x04) | `upd(0x04, 0x0f, 0x02)`：RAM 模式（bits3:2=0）+ **boost 开**（bit1=1）+ active（bit0=0） | `upd(0x04, 0x0f, 0x00)`：RAM 模式 + active，**boost 旁路**（haxi0 循环不开 boost） | 0x0f 掩码；单次/循环的差别在 bit1 |
| 6 | 清旧 flags | `SYSINT` (0x02) | 读一次（清） | 同左 | 读清除；检查是否已有 fault |
| 7 | 放开 UVLO 屏蔽 | `SYSINTM` (0x03) | `upd(0x03, 0x20, 0x00)`（清 bit5） | 同左 | haxi0 在 start 前清、sleep 时置回 |
| 8 | 等 2 ms | — | `haptic_wait_ms(2)` | 同左 | apollo 也 wait 2 ms |
| 9 | 启动 | `GO` (0x05) | `0x01` | `0x01` | **只有前面全部成功才写** |

**停止 `haptic_halt()`**：

1. `GO=0`（`haptic_put(AW_GO, 0x00)`；若总线已坏，`put` 会直接返回 false，不再尝试）。
2. `haptic_wait_standby(200)`：每 2 ms 读 `GLB_STATE & 0x0f`，直到 0（返回 true）或 200 ms 超时（打印 `STILL PLAYING after 200 ms: stopped`；`haptic_states_seen` 打状态位图）。
3. `haptic_to_standby()`（H1 已有：`SYSINTM |= 0x20`、`SYSCTRL |= 0x01`）→ 把 UVLO mask 置回、standby。
4. 日志：`back in standby after %u ms (states seen 0x%x)`。

**单次自检 `haptic_play_once()`（阶段 5 用）**：

```c
if (!haptic_wait_standby(250)) return false;
if (!haptic_start_waveform(1, false, HAPTIC_GAIN)) return false;
t0 = haptic_now_ms();
if (!haptic_wait_standby(HAPTIC_MAX_MS)) {          /* 1000 ms; 每 2 ms 轮询 GLB_STATE */
        printf("SWEET HAPTIC: STILL PLAYING after %u ms: stopped\n", HAPTIC_MAX_MS);
        haptic_put(AW_GO, 0x00);
        (void)haptic_wait_standby(200);
        (void)haptic_to_standby();
        (void)haptic_healthy("after the self test");
        return false;
}
ms = haptic_now_ms() - t0;
(void)haptic_to_standby();
printf("SWEET HAPTIC: tap: waveform 1 once at gain 0x%02x: back in standby after %u ms (states seen 0x%x)\n", HAPTIC_GAIN, ms, haptic_states_seen);
```

- 自检顺序（阶段 5）：
  1. `haptic_wait_standby(250)`；打印 `SWEET HAPTIC: self-test: waveform 1 once ...`。
  2. 波形 1 单次：`start_waveform(1,false,0x80)` → 等 `GLB_STATE==0`（最多 1000 ms）→ `to_standby` → `healthy("after waveform 1")`；超时则 `GO=0`、等 200 ms、`to_standby`、`healthy`，**返回失败，不再做 loop**（`STILL PLAYING` 是明确失败）。
  3. 间隔 150 ms（给用户区分两次感觉，也给马达泄放）。
  4. 若 `sweethtms > 0`：`start_waveform(11,true,0x80)` → `haptic_wait_ms(ms)` → 读一次 `GLB_STATE`（应在播放态，记录 `GLB_STATE 0x0?`）→ `haptic_put(AW_GO,0)` → `wait_standby(200)` → `to_standby` → `healthy("after the self test")`；若 `wait_standby(200)` 超时打印 `STILL PLAYING after 200 ms: stopped` 并 `give_up`；日志 `vibration: waveform 11 repeated for %u ms at gain 0x%02x: back in standby after %u ms (states seen 0x%x)`。
  5. `sweethtms=0`：仅第 2 步短 tap，然后 `healthy` 收尾。
- 上限：`sweethtms` clamp 到 1000 ms（H2 的占空比保护；H4 完整 serve 另有 1 s / 2 s 占空窗口）；单次 tap 也 ≤1000 ms（超时强制停）。`sweethtms` 很大只允许到 1000，避免长时间驱动/发热。

### 4.4 阶段 5 预期日志示例

```
SWEET HAPTIC: self-test: waveform 1 once at gain 0x80 (standby confirmed)
SWEET HAPTIC: playing: waveform 1 once at gain 0x80: SYSCTRL 0x02, GO=1
SWEET HAPTIC: tap: waveform 1 once at gain 0x80: back in standby after 43 ms (states seen 0x1b)
SWEET HAPTIC: healthy: after waveform 1: SYSINT 0x00, no fault
SWEET HAPTIC: self-test: waveform 11 over and over for 300 ms at gain 0x80
SWEET HAPTIC: playing: waveform 11 forever at gain 0x80: SYSCTRL 0x00, GO=1
SWEET HAPTIC: vibration: waveform 11 repeated for 300 ms at gain 0x80: back in standby after 306 ms (states seen 0x1b)
SWEET HAPTIC: healthy: after the self test: SYSINT 0x00, no fault
SWEET HAPTIC: self-test done (waveform 1 once, then waveform 11 for 300 ms); the motor is in standby
```

（`states seen` 的位图只是示例；真实值取决于芯片经过的状态码。时间数字按实际。）

### 4.5 为什么不用 RTP / CONT 播放

- 不采用 RTP（实时流）与 CONT（连续）模式做“系统触感”：
  - 两个参考实现（apollo、haxi0）与主线都只用 **RAM 波形播放**；PDRM00 的 `aw8697_haptic.bin` 就是给 RAM 波形表用的（11 段）。
  - bit-bang I2C（每字节约 100 µs，32 B≈3.5 ms）无法实时喂 48 kHz 的 RTP 流；RTP 还会引入未验证的寄存器序列与功耗/发热风险。
  - 阶段 5 的 F0 测量临时用 CONT 模式是唯一例外（可选、默认关），用完恢复。
- 若未来 iOS 需要更丰富触感（CoreHaptics 细粒度）：H4 的 serve 只需在波形 1/11 + 增益上做文章；必要时才评估 RTP/更多波形文件（如 `aw8697_haptic_170.bin`/_235）、但那超出 H2。

---

## 5. IRQ、读状态与健康检查

- **H2 不安装 IRQ handler**（H1 只把 GPIO47 配成上拉输入；未接 GIC/TLMM 中断、未验证极性/去抖）。理由：apollo 也是轮询；播放窗口 ≤1 s，2 ms 轮询 `GLB_STATE` 足够；启动/服务逻辑简单可靠。
  - 若未来要 IRQ（省电/更快响应）：需另立任务确认 TLMM→GIC SPI 映射、触发方式、`SYSINT` 读清、线程唤醒；H2 不做，避免引入不可控的 panic/中断风暴。
- **读状态的寄存器**：
  - `GLB_STATE` (0x46) `[3:0]`：`0` = standby；H1 `haptic_wait_standby()` 已按 2 ms 轮询并记录 `haptic_states_seen` 位图（自检日志用）。播放中读到非 0 表示在跑；停止后为 0。
  - `SYSINT` (0x02)（**读清除**）：`0x80` boost error、`0x40` over-voltage、`0x20` under-voltage、`0x10` FF_AE、`0x08` FF_AF、`0x04` over-current、`0x02` over-temperature、`0x01` done。
    - H1 `haptic_healthy()`：忽略 `0x20` 与 `0x80`（“told, not a fault”，照 Xiaomi），其余在 `SYSINT_FAULTS 0xe6` 内的 `0x40/0x04/0x02` → `haptic_give_up("a fault")`；`0x10/0x08` 不在 H1 的 fault 掩码里 —— **H2 在播放前后/停止后额外检查 `flags & 0x18`**（FIFO AE/AF 错误，主线视为 error），打印并从 `healthy` 的“no fault”里区分出来：
      ```c
      if (flags & 0x18) printf("SWEET HAPTIC: healthy: %s: FIFO underflow/overflow flags 0x%02x (FF_AEI/FF_AFI)\n", when, flags);
      ```
      若在 `start_waveform()` 前看到 `0x18`：先 `healthy()` 清一下或直接 `give_up`？建议：**打印并 `haptic_give_up("FIFO fault flags before playing")`**，因为这意味着 FIFO 阈值/时序不对，继续播放不会成功。若在播放后看到：打印并在下次启动前清/重试；若反复出现 → A/B FIFO 阈值（§4.3、R2）。
  - 播放中每 50 ms `haptic_healthy("while playing")`（apollo 的 serve 做法）；fault → 停表、`give_up`、线程结束。
- **状态打印**：`haptic_show_registers()` 跳过 `0x42`（RAMDATA，读有副作用）和 `0x06`（H1 注释）；H2 不改。失败时（例如 standby 超时）可 dump 一次 help 诊断，但注意 RAMDATA 永不在 dump 中。
- **读 `SYSINT` 的时机**（避免旧 flags 干扰）：configure 结束的 `healthy` 已读清；load 结束 `healthy` 再读清；`start_waveform` 前读一次（`SYSINT`），把 flags 里残留的 0x20 忽略/记录；`GO` 后不再把 0x01（done）当故障（`SYSINT_FAULTS` 不含 0x01）。

---

## 6. 电源、boost 与“需用户新授权项”

### 6.1 已核实的 DT / 供电事实

- `aw8697_haptic@5A`（i2c@a8c000 / qup11）：`awinic,reset-gpio = gpio72`（H1 用）、`interrupts-extended = gpio47`（H2 不使用）、I2C on gpio60/61；**没有 vdd/vddio/vbus supply 属性**。
- `regulator-haptics-boost`：`regulator-fixed`、`regulator-name = "vdd_hap_boost"`、`startup-delay-us = 0x3e8`、`enable-active-high`、`status = "okay"`，**没有 gpio、没有 always-on/boot-on**；只被 `qcom,haptics@c000`（pm8150b@3 节点：`vdd-supply = <0x635>`、`qcom,vmax-mv = 3600`、`play-rate-us = 6667`，LRA）引用。DT 里 AW8697 与该 regulator/PMIC 节点无连接。
- 结论：
  1. AW8697 的供电 rail 未在 DT 暴露给该驱动；H1 也没做任何 PMIC/regulator 操作，T2 若读到 ID `0x97` 只说明 I2C 数字域与芯片响应正常（可能来自常开 rail/bootloader 已使能）。
  2. AW8697 的 **boost 在片内**（`BSTDBG1-4`、`BSTCFG`、`SYSCTRL[1]`、`BST_AUTO[2]`）；H1 configure 已写 `BSTDBG1/2/3=0x30/0xeb/0xd4`、`BSTCFG=5`、`BSTDBG4=0x22`、`BST_AUTO[2]=0`；单次播放 `SYSCTRL[1]=1` 开 boost，循环用 `SYSCTRL[1]=0`（旁路）——这是 haxi0 的做法。
  3. **H2 不写**任何 PMIC/SPMI/RPMh/regulator/GCC/QUP 寄存器；不调用 regulator 框架；不操作 `qcom,haptics@c000`；不改 `vdd_hap_boost`；不把 GPIO47/72 以外的 TLMM 引脚挪作他用；不写 PMIC 的 LDO/boost/GPIO 使能。
- 若 H1 T2 读不到 ID：H2 不启动；按 H1 计划只读诊断（上拉/供电/reset 时序），**绝不通过写 PMIC 来“试”**。

### 6.2 若“载入/自检都通过但马达不动”的排查顺序（先不碰 PMIC）

1. 软件先排除：`WAVSEQ1`/`WAVLOOP1`/`DATDBG`/`SYSCTRL` 值是否与 haxi0 一致；`GO` 是否真写进去（读回/日志）；`GLB_STATE` 在播放中是否非 0；`SYSINT` 是否有 fault/UVLO/boost error；`TRIMLRA` 未默认开 F0，保持原值。
2. FIFO 阈值 A/B：把 `FIFO_AE` 从 `base>>1=0x0400` 改为 apollo 的 `base>>2=0x0200`（AF 不变 `0x0600`）；或都按 apollo；每次只改一项、重新载入验证。
3. 配置 A/B（一次一组）：`ANADBG`/`BSTCFG` 改 haxi0 值；`BSTDBG4` 保持/改写；观察电流/振感；仍不改 PMIC。
4. 若软件都合理且 `GLB_STATE` 显示已播放但无物理振动：怀疑硬件路径/供电（AW8697 的 VDD/VBO、boost 供电、LRA 接点、马达本身是否接到 AW8697 而不是 PM8150B 的 LRA 通道）。这一步**需要用户决策/新授权**：任何 PMIC 写（如使能 PM8150B 的 haptic LDO/boost/GPIO、检查 `qcom,haptics@c000`）、改外部供电/硬件测量，都要先停下列出：
   - 要写的总线/寄存器（如 SPMI 地址/偏移/值）、当前读值、依据（datasheet/参考驱动/DT）；
   - 为什么不能用现有授权（旧授权仅 GPIO6 `0x41=1`）；
   - 预期效果、失败回退（写回原值/不持久化）。
   **未获新授权前，不做任何 PMIC/SPMI/regulator 写。**
5. 没有证据前不要改 H1 的 reset 时序（high5–low5–high5）或 configure 序列；H1 T2/T3 是照 apollo 验证过的基线。

### 6.3 需用户新授权项清单（若 H2 走到这一步）

- **A1（H2 不做，遇阻才申请）**：任何 SPMI/PMIC 写（含 pm8150b 的 haptic/boost/LDO/GPIO 寄存器、`qcom,haptics@c000` 驱动相关寄存器）。
- **A2（H2 不做）**：通过 regulator/RPMh/GCC/QUP 使能外部时钟/电源；修改 TLMM 其他引脚复用；写 `vdd_hap_boost` 或任何 regulator 节点。
- **A3（H2 不做）**：改 boot/system/super 分区或 `fastboot flash` 任何分区（始终 `fastboot boot` + TWRP 刷 root 镜像）。
- **A4（H2 不做）**：修改 HAL 二进制（`HakiosAudio`）——`-2` 逻辑不需要改；若要改则需重编/替换 root 镜像并重新评估，属另一个任务。
- 旧授权（仅 GPIO6 `0x41=1`，0185/keys 通道映射）**不等于**上述任何一项；H2 只用 GPIO60/61/47/72（H1 已用）与硬件 I2C 的既有授权。
- root31 的“写 root 镜像 + TWRP 刷写”属既有流程授权（与 root29/root30 相同），不涉及 boot/system/super；但若不确认用户是否仍授权本轮刷 root31，**先向 lead/用户确认**。

---

## 7. 阶段 6：HAL serve（0199；H2 收尾 / H4 本体）

> 目标：iOS 的触感事件 → HAL `actuator_write()` 写 PCM → 内核统计 → serve 线程驱动马达。只有 `sweetht=6` 才启用。

### 7.1 `sweet_haptic_write()` 的三个阶段

| 阶段 | 行为 |
|---|---|
| `stage < 6` 或 `!haptic_ram_loaded` | **保持 H1 行为**：直接 `uio_setresid(uio, 0); return 0;`（或排空 `uio` 后返回 0；不统计、不 I2C） |
| `stage == 6 && haptic_ram_loaded` | 读走 `uio` 的全部字节：每次最多 256 个 `int16_t`（512 B），`bytes = min(uio_resid, 512) & ~1`，`uiomove()`，算 `peak = max(abs(s))`，更新“有没有声/最后一次有声/峰值/onset”等统计量；**不睡眠、不做 I2C**；返回 0（HAL 不看返回值，但必须总成功并排空，避免 HAL 线程被拖） |
| `haptic_broken` 后 | 排空 `uio`、返回 0；首次可打印一次 `the motor is given up: samples dropped`；不再启动任何 GO |

- `write` 里**不要**直接 `haptic_start_waveform`/`put`（HAL 在音频 IO 线程调用，I2C 一次事务毫秒级；必须在 serve 线程里做）。
- 若 `uio_resid` 为奇数（理论不会；HAL 写 `frames*2`）：丢弃末字节、`uio_setresid(uio, 0)` 返回 0，避免卡住。
- 统计量与 apollo 一致：`onset_us`（这一“段声音”开始）、`heard_us`（最近一次有声）、`quiet_us`（最近一次静音；用于判断一段结束）、`heard_peak`（段内最大峰）、`heard_us != 0 && now - heard_us < ACTIVE_US` = active。时间用微秒（`mach_absolute_time`）。

### 7.2 serve 状态机（照 apollo `serve()`，行号约 L1045–L1200）

- 常量：`ACTIVE_US = 30000`（30 ms 无声就算一段结束）、`SILENT_BELOW = 256`、`TAP_US = 60000`、`SETTLE_US = 8000`、`FOLLOW_US = 20000`、`HAPTIC_MAX_MS = 1000`、`DUTY_WINDOW_MS = 2000`、`DUTY_SLOT_MS = 100`、`ANDROID_GAIN = 0x80`；`gain_for(peak)`：`top=0x80`、`low=top*5/8=0x50`、`third=32767/3`，`peak>=third → top`，否则 `low + (top-low)*peak/third`。
- 状态：`IDLE / TAP / LOOP / REST`，每轮 `haptic_wait_ms(4)`：
  - **TAP**：`active && onset_us != tap_onset && now - onset_us >= 8000`（8 ms 稳定）→ 若占空窗口允许，`start_waveform(1, false, gain)`，`state=TAP`，`taps++`，日志 `tap %u: iOS's waveform peaks at %u of 32768: Android's waveform 1 at gain 0x%02x; the chip's state %u`；`TAP_US`（60 ms）内若仍 active 且 `quiet_us < tap_onset` → `halt()` + `start_waveform(11, true, gain)` → `state=LOOP`，日志 `vibration %u: iOS goes on playing (peak %u): Android's waveform 11 over and over at gain 0x%02x, %u ms at most`；若 60 ms 后不再 active → `halt()` → `IDLE`；`tap` 自动结束（`wait_standby`）由服务轮询 `GLB_STATE` 确认。
  - **LOOP**：每 `FOLLOW_US`（20 ms）如果 `heard_peak` 有变化（>8）→ `put(AW_DATDBG, gain)` 跟随 iOS 强度；`!active` 或 `now - since > 1000 ms` → `halt()`；超 1000 ms 截断计 `capped++`、进入 `REST` 1 s；日志 `vibration %u: %s after %llu ms (its strength changed %u times, last to gain 0x%02x); the chip is in standby`。
  - **占空保护**：100 ms 槽、2 s 窗口；窗口内累计驱动时长 ≥ `HAPTIC_MAX_MS`（1000 ms）→ 强制 `halt()`、REST 1 s、打印 `%llu ms of driving in the last %u ms: the motor is STOPPED and rests ...`；防连续长振/发热。
  - 每 50 ms（非 IDLE/REST）`haptic_healthy("while playing")`；fault → `halt()`、`haptic_give_up()`、退出 serve。
  - 结束/退出：打印 `the motor is given up on (%u taps and %u vibrations played, %u cut at %u ms)`；线程 `thread_terminate()`。
- 关键差异（从 apollo 移植时）：
  - 节点已在 H1 `sweet_haptic_init()` 建好（**服务里不要再 cdevsw/devfs_make_node**；不要改名 `apollo-haptic`）。
  - 不检查 GENI/时钟（PDRM00 用 TLMM bit-bang）；`now_us()` 用 `mach_absolute_time`。
  - `haptic_halt()` 用 §4.3 的；`chip_state()` 直接 `haptic_get(AW_GLB_STATE) & 0x0f`（失败 0xff）。
  - serve 的 `healthy` 额外打印 FIFO flags `0x18`（§5）。
  - `sweet_haptic_write()` 用 H1 的 `struct uio` 接口（apollo 同名函数可直接改写）。
- 阶段 6 可先在 0199 做完整 serve（约 apollo 代码 200 行，机械移植），也可退一步先做“最小版”：每个从静音到有声的 burst → 播波形 1 一次；持续 >60 ms → 波形 11 循环直到静音或 1 s。但既然 apollo 全套现成，建议一次移植完整版，少一轮上机。

### 7.3 设备接口定义（最终答复“H2 需提供哪种设备接口”）

- `/dev/hakios-haptic`，字符设备，major 在启动日志打印，权限 0666（H1 已建）。
- `d_open`：返回 0（H1 已有；不要求 O_NONBLOCK 也可）。
- `d_write`：接受 int16 mono 48 kHz PCM（HAL 的 `frames*2` 字节）；非阻塞；`uiomove` 消费全部 `uio`；返回 0。阶段 <6 丢弃；阶段 6 统计；永远不返回 I2C 错误给 HAL。
- `d_read`/`d_ioctl`：不需要（HAL 不用）；H1 的 cdevsw 已是 write-only；H2 不新增 ioctl 命令或参数结构。
- 无静音/停止 ioctl：停止由“样本变静音”自然触发（ACTIVE_US 30 ms），HAL 的关闭/写结束不需驱动感知。
- 时序：HAL 何时写由 iOS 音频服务器决定；驱动只按样本时间轴（wall clock）驱动马达；初次触感要在 HAL 首次 `actuator_write()` 之前就完成节点创建（H1 同步建节点；芯片载入在 2 s 后，若此时 HAL 已经写过样本会被丢弃——无妨，第一次触感通常晚于启动 2 s；serve 阶段开始后统计才生效）。

### 7.4 阶段 6 预期日志（示例）

```
SWEET HAPTIC: GLB_STATE 0x00 (standby); waveforms loaded (stage 6); the motor now serves /dev/hakios-haptic
SWEET HAPTIC: serve: iOS writes 16-bit mono samples; tap -> waveform 1, a long press -> waveform 11, at most 1000 ms at a time
SWEET HAPTIC: tap 1: iOS's waveform peaks at 12800 of 32768: Android's waveform 1 at gain 0x5a; the chip's state 0
SWEET HAPTIC: vibration 1: iOS goes on playing (peak 18000): Android's waveform 11 over and over at gain 0x6c, 1000 ms at most
SWEET HAPTIC: vibration 1: iOS stopped after 118 ms (its strength changed 2 times, last to gain 0x6c); the chip is in standby
SWEET HAPTIC: healthy: while playing: SYSINT 0x00, no fault
```

（HAL 侧同时应出现 `hakios: audio: the actuator plays: 480 frames, peak 12800 of 32768`，且**没有** `(no /dev/hakios-haptic: not felt)` 后缀。）

---

## 8. 补丁拆分建议（0197+）与实施顺序

> 统一原则：只改 `bsd/dev/sweet_haptic.c`；在现有 H1 代码之后追加，不改 H1 已有函数语义（`stage<=3` 必须逐字节等价行为）；不动 `conf/files`、`sweet_ufs.c`、`sweet_adsp.c`、HAL。每个补丁一个独立功能 + 可独立上机；编号在写补丁当天以 `xnu/patches` 尾号为准（若 GPU/BT 占走 0193–0196 之外的号，H2 顺延）。

| 补丁（建议名） | 内容 | `sweetht` 支持 | 新增代码（`sweet_haptic.c`） | 上机验收 |
|---|---|---|---|---|
| **0197-sweet-haptic-h2-fw.patch** | 阶段 4：固件读取/校验/RAM 写入/回读/healthy；H2 基本常量与 `haptic_now_ms()`；`include <sys/hakios.audio.h>`；`stage` 钳位 3→4；线程 `stage>=4` 分支；`sweetht=4` 文档头注释 | 1–4 | `HAPTIC_FW_*` 常量、`haptic_ram_loaded`、`haptic_load_waveforms()`（约 90 行）、`haptic_now_ms()`、thread 分支 | root31 `sweetht=4`：日志 5 项齐全、无 `GO`、马达静默；root30 `sweetht=4`：missing 错误、不 panic、不写 RAM/GO；T0/T1/T2/T3 回归 |
| **0198-sweet-haptic-h2-play.patch** | 阶段 5：`haptic_start_waveform()`、`haptic_halt()`、`haptic_self_test()`、`sweethtms`、可选 `sweethtf0=1` 的 `haptic_f0_calibrate()`；`stage` 钳位 4→5；thread `stage==5` 分支 | 1–5 | 新寄存器常量（`AW_DATDBG/WAVSEQ*/WAVLOOP1` 已有；`AW_FIFO_*` 已在 H1；F0 用 `0x2b/0x36/0x48/0x49/0x4a/0x5b/0x68/0x69/0x7b/0x7d..0x7f`）；play/halt/self-test 约 150 行；F0 约 100 行（可选子函数） | root31 `sweetht=5`：**人感到短“嗒”+约 0.3 s 振**；日志两段 + 无 `STILL PLAYING`/fault；`sweethtms=0` 只短 tap；`sweethtf0=1` 先不测或作为可选 |
| **0199-sweet-haptic-h2-serve.patch** | 阶段 6：`sweet_haptic_write()` 统计（stage 6）、`haptic_serve()` 状态机、`gain_for`、占空/健康；`stage` 钳位 5→6；thread `stage==6` 分支；H2/H4 接口文档头注释 | 1–6 | `sweet_haptic_write` 改写（约 60 行）+ serve（约 200 行，照 apollo 移植） | root31 `sweetht=6`：HAL 日志出现 `actuator plays` 无 `not felt`；iOS 设置/键盘/长按/铃声振动有实感；tap/vibration 计数增长；无 fault/panic |

- **合并/取舍**：若想减少上机轮次，可把 0197+0198 合成一个补丁（一次构建同时验收 `sweetht=4` 与 `=5`）——两者都只读/自检，风险独立，合并无技术障碍；**建议仍保留 0198 为独立补丁**，便于 `git bisect`/回退。0199 必须单独（行为大、需要 iOS 调试）。若 BT/GPU 没落、编号只到 0192，则 0197/0198/0199 从 0192 后起算（具体以当时尾号为准；lead 统一分配）。
- **H2 是否含 0199**：按本规划 H2 的“触发振动”含三层——固件下载（0197）、马达自检（0198）、HAL 驱动 serve（0199）。若时间紧，**M3（0198 自检）就已证明“固件+马达”可用**；0199 是“系统触感”的必要条件，可按 H4 另排；本文件仍给出全部接口与移植说明。
- **补丁生成**：在 w3 树 `bsd/dev/sweet_haptic.c` 当前 H1 基础上改；`git diff` 生成；apply-check 于 0192 之后（或实际最新）的树；备份在 `/root/work/w3/orig-019x`；CI 与 m7c 构建照现行脚本（如 `tools\build-m7c12.ps1` 的占位方式；H1 的 `m7c12` 等 CI 成功才填 ART 占位）。**本文件不执行这些操作。**
- **回归不变量**：
  - `sweetht=0/缺省`：无 `SWEET HAPTIC:`、无节点、无 TLMM 映射；
  - `sweetht=1/2/3`：日志、寄存器时序与 H1 完全一致；
  - root30 上 `sweetht=4/5/6`：仅 missing-fw 负结果，不 panic；
  - 无 `sweetht` 时 HAL 的 `-2` 行为不变（仍是 H1 的“节点缺失→-2”），我们不改 HAL。
- **worktree/构建注意**：0192 相机补丁当前尚未定稿/提交（P1 待修）；0191 io_map 16MB 与 H2 无关但 0192 依赖它；H2 补丁只碰 `sweet_haptic.c`，不依赖相机/GPU/BT 代码，唯一要求是基线包含 0190 与当前链（建议包含 0191/0192）。若 0192 尚未入树，H2 可先基于 0190 后基线做，之后 rebase。

---

## 9. root31 规划（只加 `/fw/aw8697_haptic.bin`）

### 9.1 基线确认（已核实，不要凭记忆）

- 源：`/root/work/ios16/root30.img` = `/mnt/d/hackios-images/ios16-root30.img`，**17,179,869,184 B**（16 GiB，16,384 MiB），md5 `dc5be57d14bf99f80c6a5fe4923cd871`，sha256 `1307b6c0a972d90176543d76fed8fadcac6e60c788b1314091e774a4dcb9fa3c`（12-29 12:37）。
- 来源链：root30 = root29 + wifid 两 plist（launchd DB 去 `_LimitLoadToDeviceTree` + `/System/Library/LaunchDaemons/com.apple.wifid.plist`）；root29 = root25 清 rectest；**root30 `/fw` = 20 个 ADSP 文件，无 `aw8697_haptic.bin`**（H1 计划已核实）。root30 是开发测试盘，其它录音/WiFi/TCC 残留不动。
- 目标：`/root/work/ios16/root31.img`（新文件，不覆盖 root30）与副本 `/mnt/d/hackios-images/ios16-root31.img`（D 盘全名 `ios16-root31.img`，与 root30 命名一致）；**只新增 `/fw/aw8697_haptic.bin`（5,765 B；md5 `875ca9b8f9923c9a317b4df53e44ddaf`；sha256 `7b2b4df4…`）**；其余内容与 root30 完全一致。
- 不把固件放 `/usr/local/share/firmware` 或 `/System/Library/...`：HAL 不查固件，内核 `sweet_adsp_fw_file()` 固定 `/fw/%s`；root31 只需 `/fw/aw8697_haptic.bin`。其它 `awinic_haptic_params.bin`、`aw8697_listen_pop_53.bin`、`aw8697_reserved_*`、`tfa98xx.cnt` 等**不需要**（H0–H2 不加载；如未来要 RTP/参数校准再评估）。

### 9.2 推荐生成方式（复用现成 QEMU/HFS 脚本，不写新文件系统代码）

现有工具（`tools/wsl/`）：
- `putfw-vm.sh [IMAGE] [TAR]`：起 QEMU，vda=IMAGE（读写）、vdb=TAR（只读）；init 是 `hfsvm-putfw.sh`：`mount -t hfsplus -o rw,force /dev/vda /hfs` → `mkdir -p /hfs/fw` → `tar -xf /dev/vdb -C /hfs/fw` → `ls -la /hfs/fw` → `sync` → `umount` → poweroff；随后脚本跑 `fsck.hfsplus -f -y` 与 `-f -n`。**脚本默认 IMG 是旧 `ios16-root3.img`、默认 TAR 是 `fw-adsp.tar`，必须显式传两个参数。**
- `putroot30-vm.sh`：root29→root30 的克隆/写 plist/拷 D 盘范例（可参考其 `cp --reflink=auto`、QEMU 参数、fsck、`cp` 到 D、md5 流程）；**不要改它**。

步骤（WSL bash；在仓库根/任意目录均可，路径固定）：

```bash
set -euo pipefail
REPO=/mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00
cd /root/work/ios16

# 0) 空间与基线核对：root31 需要 ~17 GiB（WSL）+ ~17 GiB（D 盘副本）
df -h /root/work /mnt/d
md5sum root30.img                       # 应为 dc5be57d14bf99f80c6a5fe4923cd871
ls -l root30.img

# 1) 克隆 root30 → root31（绝不覆盖 root30；--reflink=auto 不支持时自动全量拷贝）
rm -f root31.img                        # 若为首次，本来不存在；重跑时从 root30 重建
cp --reflink=auto root30.img root31.img
sync
ls -l root31.img

# 2) 打只含 aw8697_haptic.bin 的 tar（顶层文件名即 /fw 下文件名）
tar -C "$REPO/research/fw-pdrm00/haptic" -cf /root/work/fw-haptic.tar aw8697_haptic.bin
tar -tvf /root/work/fw-haptic.tar       # 必须只有 1 项 aw8697_haptic.bin，5765 B
md5sum "$REPO/research/fw-pdrm00/haptic/aw8697_haptic.bin"   # 875ca9b8...

# 3) QEMU 写入 /fw（显式传 root31.img 与 fw-haptic.tar；日志留档）
bash "$REPO/tools/wsl/putfw-vm.sh" /root/work/ios16/root31.img /root/work/fw-haptic.tar 2>&1 | tee /root/work/ios16/root31-putfw.log
# 日志检查：ls -la /hfs/fw 中出现 aw8697_haptic.bin 5765；fsck 两次均 clean

# 4) 只读复核 fsck + 记录 root31 哈希（root31 的 md5/sha256 待生成后回填到 next-session）
fsck.hfsplus -f -n /root/work/ios16/root31.img | tail -5
md5sum /root/work/ios16/root31.img
sha256sum /root/work/ios16/root31.img
ls -l /root/work/ios16/root31.img        # 必须仍是 17,179,869,184 B

# 5) 复制到 D 盘并双端复核
cp /root/work/ios16/root31.img /mnt/d/hackios-images/ios16-root31.img
sync
md5sum /root/work/ios16/root31.img /mnt/d/hackios-images/ios16-root31.img
ls -l /mnt/d/hackios-images/ios16-root31.img
# 期望：两端 md5 相同；size 17,179,869,184 B；fsck 干净；/fw 21 项
```

- **镜像内验证**：`putfw-vm.sh` 日志里的 `ls -la /hfs/fw` 是镜像内文件列表证据（应有 21 项，`aw8697_haptic.bin` 5765 B）；host 侧 tar 的 md5 与源文件一致；内核阶段 4 的 `checksum 0x25ab` 会在真机再校验一次内容。若想更强保证，可在 `hfsvm-putfw.sh` 里额外 `md5sum`（需改工具脚本；本次不要求，先不动）。不要用“能用就行”跳过 fsck。
- 可选：把上面步骤固化成新脚本 `tools/wsl/putroot31-vm.sh`（新文件，不改 root30 脚本），并生成 `tools\round31.ps1`（照抄 round30.ps1 改镜像/boot 图/日志名）；**本次规划不改脚本**，由 lead 决定是否落。
- 失败/重做：QEMU 若挂住（I/O 面板）→ 结束该 QEMU 进程，检查 `root31.img`（必要时 `fsck.hfsplus -f -y`），回到第 1 步从 root30 重新克隆；**不要在 fsck 不干净的镜像上刷写**。若 `putfw-vm.sh` 的 fsck 报错，保留日志，重做。
- 时间：复制 17 GB（reflink 秒级；全量拷贝约 20–60 s）、tar+QEMU 约 1–2 min、fsck ~10–30 s、md5/sha256 ~1–2 min、拷 D ~1–2 min；总计约 5–10 min 机器时间（非上机）。

### 9.3 TWRP 刷写与启动（root31 上机流程）

沿用 root29/root30 的成功流程（只 `fastboot boot` + TWRP 写 root 镜像，绝不 `fastboot flash`，不写 boot/system/super）：

1. **先决条件**：root31 镜像已按 §9.2 生成并记录哈希；root30 仍在 D 盘可回退；用户按既有方式把手机进 **TWRP**（bat 脚本自己等 TWRP adb，不自动重启）；USB 稳定、电量充足。
2. 运行刷写（命令行，或 clone `tools\round30.ps1` 为 `round31.ps1` 后运行它；按现行工具链路径）：
   ```powershell
   $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
   & $adb devices                                # 必须看到 recovery / device
   python tools\flash-resume.py D:\hackios-images\ios16-root31.img 0 logs\flash-root31.log
   ```
   - `flash-resume.py` 写 `/dev/block/sda11`，16,384 MiB，按 1 MiB 分段流式 dd，可断点续刷；TWRP 下耗时约 **8.5–11 分钟**（root30 的实测区间）。
   - 注意 `flash-resume.py` 的第三个参数是**起始 MiB**；root31 是全新刷写，用 `0`；不要复用 root30 的日志断点（日志名用 `flash-root31.log`）。
3. **设备端 md5 校验**（必须与主机 root31 的 md5 一致才继续）：
   ```powershell
   & $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"
   ```
   约 1.5–2 分钟；不一致：不要重启进系统，重刷或回 root30（现有 round30 脚本同样会 exit 2 不启动）。
4. 重启到 bootloader：`& $adb reboot bootloader`；等 fastboot 设备出现。
5. 启动 H2 测试内核：`fastboot boot port\pdrm00\shim\m2-<H2 构建>.img`（H2 构建命名/编号由 lead 按当轮 CI 产出；**不是** `fastboot flash`）。boot 参数末尾带 `sweetht=4`（第一轮）或 `sweetht=5`/`6`（后续轮）。shim 的构建脚本照 `tools\build-m7c12.ps1` 的占位方式改 extra（`sweetht=4` 等）；**H1 的 m7c12 尚未产出前，H2 构建也不存在**。
6. 抓串口：clone `round30.ps1` 的 `capture-when-present.ps1 -Name root31 -WaitMin 30 -MaxSecs 1800` 步骤，或手动调用；日志落 `logs\serial-root31.txt`。检查 `SWEET HAPTIC:` 行与是否 panic。
7. 测完可反复 `fastboot boot` 不同 H2 内核（root31 不必重刷）；换回 root30 才需再刷镜像。
- 时间预算：TWRP 刷写 ~10 min + md5 ~2 min + 启动/串口 ~2–3 min（首次到 SpringBoard 可能更久）；全程约 15–20 min/轮 + 用户操作。
- 若用户已授权既有“root 盘更新”流程则按上述执行；**如不确定本轮是否授权刷 root31，先向用户确认**（root31 会覆盖 sda11 的 rootfs 为 root30+1 文件；其它分区不动；可回退 root30）。

### 9.4 风险与回退（root31）

| 风险 | 说明 | 缓解 | 回退 |
|---|---|---|---|
| 刷写中 USB 掉/卡 | 16 GiB 原始 dd | `flash-resume.py` 断点续刷；不要拔线；卡 120 s 自动恢复；用户别操作手机 | 重跑带起始 MiB 的 `flash-resume.py`；或直接回 root30 |
| root31 镜像损坏/无法启动 | QEMU 写入/拷贝坏；HFS+ 不干净 | 只接受 fsck 两次 clean + 两端 md5 一致的镜像；先 `sweetht=3` 或 H1 内核试 root31 是否可启动 | 用 `ios16-root30.img`（md5 `dc5be5…`）按同流程刷回；root31 只多一个文件，H1/旧内核仍可用 root31（忽略 fw） |
| root31 好但 H2 内核 panic | H2 代码 bug | 先看串口日志；回退到 root30 + H1/旧内核（不刷镜像，`fastboot boot` 旧 shim 即可） | root30 镜像始终保留；boot/system/super 未动；9008 救援链在 |
| root31 内容错（多了文件/覆盖 ADSP） | tar 含多项或误用默认 TAR | tar 先 `-tvf` 只 1 项；putfw 用显式参数；`/fw` 应为 21 项（20 ADSP + 1 haptic）；不动其它 root 文件 | 从 root30 重新克隆生成 |
| D 盘空间不足 | root31 副本 17 GiB；WSL 也 17 GiB | 生成前 `df -h /root/work /mnt/d`；不够则先归档/删除旧 root 镜像（先问 lead；root30 绝不能删） | 清理旧的临时镜像（如 root4-vm/27 等，经 lead/用户同意后） |
| 刷成 root31 后用户数据/设置 | rootfs 回到 root30 内容，其它分区不动；root30 已有测试残留 | 不清理旧数据；不在 root31 上加 rectest/test 文件；保持 root30+1 文件 | 回 root30 |

### 9.5 HAL `-2` 问题与 root31 的关系（明确回答）

- 现状：`hal/audio_plugin.c` 在首次 `actuator_write()` 时惰性 `open("/dev/hakios-haptic", O_WRONLY|O_NONBLOCK)`；**失败置 `haptic = -2` 且永不重试**。因此若开机没有节点，本次启动期间 iOS 的触感永远静默（即使之后有节点）。H1 的 `sweet_haptic_init()` 只在传了 `sweetht` 时才建节点（在全系统启动早期、`sweet_ufs_init` 同步执行；远早于 iOS 首次触感）；**H1 传了 `sweetht` 就已经解决**。root30 上没有 H1 节点（未传 `sweetht` 的旧内核）时 HAL 会 `-2`；这跟 root31 无关。
- **root31 不修 `-2`**：root31 只是 `/fw` 多一个文件；设备节点是内核 devfs 在启动时创建的，不能靠 rootfs 放一个静态节点文件解决。
- **无需改 HAL**：H2/H4 所有测试内核都带 `sweetht=4/5/6` → 节点在 HAL 打开前已存在 → `open` 成功 → `-2` 分支不会走到。HAL 日志应**没有** `(no /dev/hakios-haptic: not felt)` 后缀；这是判据之一。
- 若某次忘了传 `sweetht`（节点不存在）而 HAL 已缓存 `-2`：**重启并带 `sweetht`** 即可恢复；或重启 audio server/HAL 进程（不如重启简单）。不需要重刷 root31。
- 可选加固（**H2 不做，另开任务评估**）：① `sweet_haptic_init()` 无条件建节点（即使 stage 0）——会改变 H1 的“零副作用/无节点”语义，HAL 日志也会变（从 `not felt` 变成静默丢弃），需用户/lead 同意；② 改 HAL 在 `-2` 时重试 open——要重编 `HakiosAudio`（root 镜像写 HAL 二进制），风险/收益不划算，不做。
- 结论：**H2 不修改 `hal/audio_plugin.c`，root31 不涉及它；唯一要求是“传 `sweetht` + H1 同步建节点”。**

### 9.6 测试残留、0185/0191 与 root31 的无关性

- **清理**：root30 已清 rectest（root29 = root25 clean）；root31 **不重新加入** rectest/测试二进制/录音；只加 `/fw/aw8697_haptic.bin`。如 H4 需要 HAL 测试工具（如 `sound_test haptic`）再单独评估，不放进 root31。root30 的旧录音/WiFi 偏好/日志/TCC 残留不清理（与 H2 无关，清理另有风险）。
- **0185 / 0191**：
  - **0185**（`sweet-keys-channel-map-size` 之类）：keys 通道（GPIO6 `0x41=1`）的映射；不是 io_map。
  - **0191-sweet-io-map-16mb.patch**（346 B）：`osfmk/arm/io_map.c` 的 `IO_MAP_SIZE` 从 8 MiB 改 16 MiB；解决 BT/相机等新增 `ml_io_map` 挤爆 8 MiB submap（m7c11 的 `kmem_alloc ... failed with 3`；m7c13 依赖它；0192 相机 2,166,784 B 映射先合 0191）。**它是 kernel-only**，改的是内核虚拟映射，不写 rootfs，不需要 root31、也不受 root31 影响。
  - **H2** 只用 H1 已创建的 TLMM `0x0f500000` 1 MiB 映射，**不新增 `ml_io_map`**；因此 H2 与 0191 的 16 MiB 无直接关系；H2 测试内核按现行补丁链构建（含 0191/0190 及相机等），root31 的生成/刷写与 0191 无关。
  - root31 与“0185 io_map 16MB”无关（如果任务表述是把 0185 误写成 io_map：0185 是 keys，0191 才是 io_map；两者都跟 root31 无关）。

---

## 10. 里程碑、进入条件与停止条件

| 里程碑 | 内容 | 进入条件 | 完成判据（GO） | 停止条件（STOP / 不继续） |
|---|---|---|---|---|
| **M0** H1 真机 | 0190 内核 `sweetht=2`（T2）、再 `=3`（T3） | CI 过、构建出 m7c12；用户上机 | 串口 `chip id 0x97 (aw8697)`；T3 `healthy` 无 fault、`GLB_STATE 0x00` | T2 读不到 ID：**H2 开写暂停**，按 H1 只读诊断；不写 GO/RAM/PMIC；root31 可先离线做好但不刷 |
| **M1** root31 镜像 | §9.2 生成/校验 | root30 md5 核对通过（若与本文不符以实际为准并记录） | `/fw` 21 项；`aw8697_haptic.bin` 5765 B；fsck `-f -y/-f -n` clean；WSL/D 两端 md5 相同且大小 17,179,869,184 B；root31 md5/sha256 记入 next-session | fsck 不 clean / 镜像大小异常 / 两次重做仍失败：不刷写，重做；不要在坏镜像上 TWRP 刷 |
| **M2** 0197 载入（`sweetht=4`） | 代码+静态检查+CI+构建；root31 上机 | M0 通过 + M1 完成 + 0197 入 w3/CI 通过 | root31 `sweetht=4` 日志：文件 5765/校验 0x25ab、5761 B 写+回读一致、`healthy` 无 fault、`GLB_STATE 0x00`（stage 4 完成）；马达静默；root30 `sweetht=4` 只有明确 missing 错误、不 panic；T0/T1/T2/T3 无回归 | root31 上 load 失败：先查 root31 文件/`sweethtdelay`；仍失败 → 试 FIFO A/B（`ae=base>>2`）或 `haptic_delay` 6→8 后**再试一轮**；两轮仍失败则停，回看 `show_registers`/SYSINT/健康，**不写 GO** |
| **M3** 0198 自检（`sweetht=5`） | 代码+CI+上机（可与 0197 同构建） | M2 通过 | 日志：波形 1 单次回 standby（N ms，无 `STILL PLAYING`）、150 ms、波形 11 循环 300 ms 停回 standby、`healthy` 无 fault；**用户实感：短促“嗒” + 约 0.3 s 连续振**；`sweethtms=0` 只 tap；root30 负例正常 | 载入通过但**物理无振感**：先排查软件/FIFO/boost 设置；仍无 → **停**，把供电/PMIC 疑点列给用户申请新授权；**不要此时直接做 0199/不要写 PMIC** |
| **M4** 0199 HAL serve（`sweetht=6`） | 代码+CI+上机；iOS 触感 | M3 通过 | HAL 日志出现 `the actuator plays: N frames, peak X of 32768` 且**无** `not felt`；`SWEET HAPTIC:` 出现 `tap N`/`vibration N`；iOS 设置/键盘/长按菜单等触发实际振感；tap/loop 时长达标（≤1 s）、无 fault、`healthy while playing` 无错；`/dev/hakios-haptic` 仍 0666 | HAL 日志完全没有 `actuator plays`（或一直 `not felt`）：这是 HAL/节点/audio 路由问题，不是驱动状态机；查节点/-2/是否传 `sweetht`/HAL md5；**不要改驱动状态机硬凑**；若 HAL 有写入但马达无响应 → 回 M3 的供电/强度排查；出现 panic/fault 反复 → 回退 0198 内核 |
| **M5** 收尾/可选 F0/回归 | 可选 `sweethtf0=1`；回归；记录 | M3 或 M4 通过 | T0/T1/T2/T3 行为与 H1 一致；root30 负例；`sweetht=5/6` 重复成功；F0 若开：`f0` 在 1700±7% 内、trim 合理，失败时恢复原 trim；更新 next-session/相关 notes（由 lead 做） | F0 失败/异常：默认关掉，恢复原 trim，不影响 RAM 播放；任何稳定性回归：回 root30 + 上一版内核 |

- **硬止损**：任何 panic / 死机 / 反复 `kmem_alloc` 失败 / 芯片 fault 反复 → 立即停止新增功能，回退到上一版能工作的内核/root30；保留串口日志。绝不通过改 boot/system/super 或写 PMIC 来“救”。
- **一轮上机最少能看到什么**：M2 只需 root31+`sweetht=4`；M3 需 `sweetht=5`；M4 需 `sweetht=6` + iOS 触感。若 0197/0198 合并在同一内核，一次启动可先 `=4` 再重启 `=5`（各自 `fastboot boot`，不用重刷 root31）。

---

## 11. 真机测试矩阵与判据

### 11.1 矩阵（root + boot-arg）

| # | root 镜像 | boot-arg（除公共） | 预期 | 证据 / 判据 |
|---|---|---|---|---|
| N0 | root30 或 root31 | **不传 `sweetht`** | 无任何 `SWEET HAPTIC:`；无 `/dev/hakios-haptic`；（若 iOS 触发触感 → HAL `not felt` 且 `-2`） | 串口无 HAPTIC 行；这是零副作用回归 |
| N1 | root30 | `sweetht=3` | H1 既有行为（ID+configure） | 与 H1 日志一致 |
| N2 | root30 | `sweetht=4` | 明确 missing-fw 错误；不 panic；不写 RAM/GO；节点存在 | `firmware: ... could not be read` + `NOT loaded ... nothing is played` |
| **T4** | **root31** | `sweetht=4` | 载入/回读/healthy/standby 成功；**马达静默** | 日志（§3.5）；无 `GO`/无 `playing`；`GLB_STATE 0x00` |
| T4b | root31 | `sweetht=5 sweethtms=0` | 只播波形 1 一次 | 日志 `tap: waveform 1 once ... back in standby`；感到短“嗒”；无 loop 日志 |
| **T5** | **root31** | `sweetht=5`（默认 ms=300） | 短“嗒” + 约 0.3 s 连续振 | §4.4 日志；用户实感；无 `STILL PLAYING`/fault |
| T5b | root31 | `sweetht=5 sweethtms=1000` | 约 1 s 连续振 | 日志 `repeated for 1000 ms ... back in standby after ~1006 ms`；不超 1 s |
| T5f | root31 | `sweetht=5 sweethtf0=1` | 先 F0 测量（短啸叫/振），再自检成功 | F0 日志在 1700±7%；失败则原 trim 保留且自检仍可跑（可选） |
| **T6** | **root31** | `sweetht=6` + iOS 触发触感 | 系统触感实际出现（短 tap/长 loop 符合） | HAL `actuator plays`（无 `not felt`）；`tap N`/`vibration N` 日志；用户实感；健康检查无 fault |
| T6b | root31 | `sweetht=6 sweethtms=…` | `sweethtms` 在阶段 6 不生效（serve 用占空保护） | 仅作为澄清；无异常 |

### 11.2 判据定义（避免“日志=振了”的误判）

- **阶段 4 成功** = 日志显示校验和/长度/回读全部通过 + `healthy` 无 fault + `GLB_STATE 0x00` + **马达不震** + 无 panic。**不能只看“没有报错”**：必须看到 `read back as written` 与 `stage 4` 完成行。
- **阶段 5 成功** = 日志两段 + **用户实感**（短“嗒”与约 0.3 s 连续振，能分辨两次）；若用户没感觉但日志显示“back in standby after N ms”，只能说明芯片状态机走了，不能算振动成功——按“无物理响应”处理（§6.2）。
- **阶段 6 成功** = HAL 日志 `the actuator plays`（无 `not felt`）+ `SWEET HAPTIC: tap N / vibration N` 计数增长 + **用户实感与 iOS 操作对应** + 无 fault/panic；至少两种不同触感（如键盘短触 vs 长按/铃声）可区分。
- **节点判据**：启动日志含 `/dev/hakios-haptic ready ...`（H1 已打印），`open` 成功；HAL 首次 actuator 日志若无 `not felt` 即节点被 HAL 接受。HAL 只 open+write，无 ioctl/read 可测。
- **回归判据**：N0/N1/N2 与上述一致；root30 上 H2 内核不会因为缺 fw 而挂；H1 的 `sweetht=1/2/3` 行为/日志逐行不变（同 H1 输出）。
- **失败判据（出现任一即 STOP 并保留日志）**：panic；`haptic_give_up` 反复；`STILL PLAYING after 1000 ms`（tap 停不下来）；`SYSINT` 报 `0x40/0x04/0x02` fault；`GLB_STATE` 长时间非 0；`-2`/`not felt` 出现在阶段 6 却查不出节点/参数问题；kernel `kmem_alloc` 失败或 boot 卡住。
- 记录：每轮保存 `logs\serial-root31*.txt`、`flash-root31.log`、镜像 md5/sha256、boot 镜像名与完整 cmdline（`extra`）、用户实感描述（短/长/强度/位置）；由 lead 回填 next-session。

---

## 12. 工作量估计

| 工作项 | 内容 | 估计 | 轮次/备注 |
|---|---|---|---|
| root31 离线 | 建镜像（clone+tar+QEMU+fsck+hash+拷 D） | **0.5–1 h**（机器操作 ~10–20 min + 人工核对） | 独立于 H1/H2，可在等 CI 时做；建议 M0 后再刷 |
| root31 上机刷写 | TWRP 刷 + md5 + 启动 | **~15–20 min**（刷 ~10 min + md5 ~2 min + boot/串口） | 只刷一次；之后换 H2 内核仅 `fastboot boot` |
| 0197 固件载入 | 代码/日志/校验/回读 + 静态检查 + CI + 上机 | **0.5–1 人日** + 上机 0.5 h | 1 轮上机（root31 `=4` + root30 负例） |
| 0198 自检 | start/halt/self-test + `sweethtms`（+可选 F0 ~0.3–0.5 天） | **0.5–1 人日** + 上机 0.5–1 h | 可与 0197 同构建；F0 可后置 |
| 0199 serve | 移植 apollo write/serve/gain/duty + 联调 | **0.5–1 人日** + 上机 0.5–1 h + 调参 0–0.5 天 | 1–2 轮上机（iOS 触感） |
| 文档/回归 | 本计划回填、next-session、H1/H2 测试记录 | 0.5 h | lead 汇总 |
| **合计** | | **1.5–2.5 人日代码/CI + 约 1 人日上机/调参**（≈ **2–3 个工作日**，不含 CI 排队/用户时间） | 2–4 次 `fastboot boot`；1 次 root31 刷写 |

- 关键路径：M0（H1 真机）→ M2（0197）→ M3（0198）→ M4（0199）。root31 可与 0197 并行。CI 排队/等待用户上机是主要不确定性。
- 若只做到 M3（自检成功）为止，H2 核心（fw+触发振动）已达成，约 1–1.5 人日 + 上机；0199 可并入 H4。

---

## 13. 风险清单

| # | 风险 | 概率/影响 | 应对 / 停止条件 |
|---|---|---|---|
| R1 | H1 T2 读不到 ID（供电/上拉/时序/芯片不在 AW8697） | 中 / 阻塞 | H2 前提。只做只读诊断，不写 GO/RAM/PMIC；H2 开写等待 T2 通过（root31 可先离线建但不刷） |
| R2 | RAM 载入回读通过但无振感/波形不播：FIFO 阈值（`ae=base>>1` vs `>>2`）、`BASEADDR`、波形索引、`GO`/boost 设置 | 中 / 高 | 先用 haxi0 的 FIFO `ae=base>>1`；失败 A/B apollo `ae=base>>2`；检查 `WAVSEQ1=1`/`WAVLOOP1`/`SYSCTRL`/`DATDBG`；检查 `SYSINT` 的 FIFO flags `0x18`、UVLO `0x20`、boost `0x80`；两轮仍失败 → 停并回看 `show_registers` |
| R3 | bit-bang I2C 不稳/超时：`haptic_delay=4` 太快、长写 5.7 KB 中途 NACK | 低–中 / 中 | H1 已在短寄存器序列上验证（待真机）；H2 分块 32 B；若失败把 `haptic_delay` 改 6 或 8（约慢 1.5–2×，总启动 +1–2 s）并保留日志定位；`HAPTIC_SCL_POLLS` 已 25 ms；失败 `give_up` 不无限重试 |
| R4 | 物理无振感但软件全通过（AW8697 供电/boost/LRA 接点/PMIC rail 未使能） | 中 / 高（决定 H2 成败） | 按 §6.2 先软件 A/B（FIFO、configure 值）；**不写 PMIC**；若需 PMIC/regulator/GPIO 改配 → 停并列出“需用户新授权项”（§6.3）；不要靠改 boot/system/super 绕过 |
| R5 | F0 测量风险：`TRIMLRA=0` 覆盖出厂 trim、测量超时、`f0` 越界、额外噪声/振感 | 中 / 中（可选功能） | 默认 `sweethtf0=0`；先保存原 `TRIMLRA`，失败恢复；超时 500 ms；仅 1581–1819（±7%）才写 trim；恢复 `DATCTRL/ANACTRL`；M3 通过后再评估；不作为 H2 首轮判据 |
| R6 | HAL `-2` 缓存 | 中 / 中（系统触感全无） | 始终传 `sweetht`（H1 同步建节点）；H2 不改 HAL；忘了传 → 重启带 `sweetht`；HAL 日志无 `not felt` 作为判据；root31 不修 `-2`（§9.5） |
| R7 | `write()`/serve 并发：HAL 音频线程里做 I2C/睡眠会被拖；统计量竞争 | 中（0199）/ 高影响 | `write()` 只 `uiomove`+整数统计、不做 I2C/不睡；serve 在 kernel 线程做 I2C；统计量用简单原子/自旋（或保持单写单读的 volatile 语义，照 apollo）；每次 `write` 排空 `uio` 并返回 0；阶段 6 才启用 |
| R8 | 播放停不下来（`STILL PLAYING`）、超时/占空失控、发热 | 低–中 / 中 | `GO=0` → `wait_standby(200)` → `to_standby`；tap 最长 1000 ms；`sweethtms` ≤1000；0199 用 1 s/2 s 占空窗口 + REST 1 s；每 50 ms healthy；fault → 停+`give_up`；出现 `STILL PLAYING` 不忽略、不继续 loop |
| R9 | root31 刷写失败/镜像损坏/占空间 | 低 / 中 | fsck 两次 clean + 两端 md5 + 大小核对才刷；`flash-resume.py` 可续；root30 始终保留可回退；刷前查 `df`；不删 root30；用户按既有 TWRP 流程 |
| R10 | 与其它线补丁编号/基线冲突（0192 未定稿、0193–0196 占号） | 中 / 低 | 只改 `sweet_haptic.c`（不碰相机/GPU/BT 文件）；编号以写补丁当天尾号为准；0192 未入树也可先基于 0190 后基线做再 rebase；每次 rebase 后 apply-check/静态检查/回归 |
| R11 | 回归：H2 改动影响 H1 的 0–3 阶段或默认行为 | 低 / 高 | 新代码全部在 `stage>=4` 分支；`stage<=3` 保持原调用/日志；N0/N1/N2 回归；默认不传 `sweetht` 零副作用；不无条件建节点 |
| R12 | 固件路径/内容错（放 `/usr/local/share/firmware`、tar 多项、文件截断、缓存旧 root30） | 低 / 中 | 固定 `/fw/aw8697_haptic.bin`；tar `-tvf` 只 1 项；root31 双端 md5；内核 `0x25ab` 校验兜底；`/fw` 21 项；不用 D 盘短名别名（D 上就是 `ios16-root31.img`） |
| R13 | 运行中芯片掉电/复位导致 RAM 波形丢失（H2 不做 runtime reload） | 低 / 中 | H2 每次启动 load；standby 下 RAM 保持；若测试中发现休眠/掉电丢表 → 记录现象、后续 H4 在 serve 前检查/重载；H2 先不实现 |
| R14 | 编号/文档混淆：把 `haptic_stop()`（I2C STOP）当停马达；把 `sweetht=5` 当系统服务；把 `not felt` 当驱动失败 | 低 / 中 | 本文件明确：马达停叫 `haptic_halt()`；`sweetht=6` 才是系统触感；`sweetht=5` 是自检且线程结束；HAL 日志判据见 §11.2 |
| R15 | root31 之外的文件被顺手改（rectest、launchd、HAL、时区/偏好） | 低 / 中 | 只加 `/fw/aw8697_haptic.bin`；不动 HAL/launchd/测试残留；本次只写本规划文件；后续改动按各自任务单独授权/验证 |

---

## 14. 未决问题 / 交接给 lead

1. **H1 真机结果**（T2 ID `0x97`、T3 configure）尚未回填；H2 的 M2 依赖它。CI 当前状态与 m7c12 构建在 next-session 跟踪。
2. **FIFO 阈值选型**：首版按 haxi0 `ae=base>>1`（0x0400 / 0x0600）；若播放异常，A/B apollo `ae=base>>2`（0x0200 / 0x0600）。本文件未在真机验证。
3. **AW8697 的板级供电/boost rail**：DT 无 vdd 属性、`vdd_hap_boost` 只被 PMIC haptics 节点引用；实际供电是否常开/由 bootloader 使能未知。若需 PMIC 写 → §6.3 新授权项，未授权不动。
4. **F0 是否值得做**：默认关；等 M3 通过后再评估（主线参数是否适用于 PDRM00 LRA 未知）。
5. **0199 排期**：建议 H2 拆 0197/0198/0199；若时间紧，M3（0198）已达成“固件+触发振动”，0199 可并入 H4；编号 0197+ 可能被其它线占用，实际以 lead 分配为准。
6. **root31 是否本轮就刷**：需用户按既有流程进 TWRP 并确认授权；root31 只是 root30+1 文件，失败可回 root30；H2 在 root30 上只能得到 missing 负结果。
7. **0185 / 0191 与 root31 无关**：0185 是 keys 通道映射（GPIO6 `0x41=1`），0191 才是 io_map 16 MiB；两者都只在内核（§9.6）。
8. **H4 的 `serve` 调参**（增益映射、tap/loop 边界、占空窗口）属 0199 上机后微调；本文件给的是 apollo 的实测默认，不预判 PDRM00 手感。

---

## 附录 A：证据索引（关键文件/行号）

- H1 计划与实现：`notes/M14-haptic-h1-plan.md`（阶段表 §2.2；HAL/root30/T5/风险/工作量 §4–§5；`load_waveforms` 等参考行号 §5.2）；`notes/M14-sensors-haptic-plan.md`（AW8697 方案、固件表、H0–H4）；`.tmp/haptic-h1-impl/`（README、notes-for-main.md、`sweet_haptic.c` 852 行）；`xnu/patches/0190-sweet-haptic-h1.patch`（33,009 B，sha256 `5b0b89cf…`）。
- H1 源（22:46 快照，`/root/work/w3/xnu/bsd/dev/sweet_haptic.c`，852 行）：寄存器常量 L356–391；`haptic_read_regs` L291、`haptic_write_regs` L325、`haptic_get` L420、`haptic_put` L433、`haptic_upd` L455、`haptic_healthy` L475、`haptic_show_registers` L507、`haptic_to_standby` L533、`haptic_wait_standby` L540、`haptic_hardware_reset` L560、`haptic_configure` L578、`haptic_chip_id` L660、`sweet_haptic_thread` L712、`sweet_haptic_open` L789、`sweet_haptic_write` L799、`sweet_haptic_init` L817；`haptic_stop()` L200 是 I2C STOP（勿重名）。
- 固件读取：`bsd/dev/sweet_adsp.c:1034` `sweet_adsp_fw_file()`、`:1040` `sweet_adsp_fw_free()`；`bsd/sys/hakios.audio.h:80-81` 原型；`sweet_ufs.c:668` `sweet_adsp_init()`、`:678` `sweet_haptic_init()`。
- HAL：`hal/audio_plugin.c:987` `actuator_write()`（open→`-2` 永久、write 不看返回、`the actuator plays ... peak ... of 32768`、`not felt` 后缀）；`:220` Actuator 设备（`output_channels=1`）；`:313-321` format；`hal/hakios.audio.h:22` `HAKIOS_AUDIO_RATE 48000`。
- 参考驱动：
  - apollo：`/root/work/apollo/clean/bsd__dev__hakios.apollo_haptic.c`（1330 行；同内容 `/root/work/hakios-apollo/devices/mi-10t/xnu/files/bsd/dev/hakios.apollo_haptic.c` 1324 行）：`load_waveforms` L796–867、`halt` L871、`start_waveform` L883、`play_effect` L920、`haptic_write` L971、`serve` L1045–1200、常量/`gain_for` 在文件上部。
  - haxi0（OnePlus，AW8697）：`configure_aw8697`、`load_waveforms`（FIFO `ae=base>>1`、`af=base-(base>>2)`、32 B）、`a7_start/a7_sleep/a7_stop`；原补丁当时在 `/tmp/haxi0-ea398c8d.patch`（23:00 复查该临时文件已不在磁盘；FIFO 地址等由 H1 源码常量与先前记录确认）。
  - 主线 AW8697 v3（Armandas Kvietkus，2026-10-13，lore.kernel.org/linux-input/20261013-mainlining-v3-2-fca981f62b57@proton.me/raw）：寄存器表、`ram_init`、`f0_calibrate/f0_measure`；F0 值见 §4.2。
- 固件：`research/fw-pdrm00/haptic/aw8697_haptic.bin`（5,765 B；md5 `875ca9b8f9923c9a317b4df53e44ddaf`；sha256 `7b2b4df43c4a6ee4ea1ee8de6be67f0dc8242847dcc906486e2973a289df7be1`）；`research/fw-pdrm00/SOURCE-cos13.md`、`notes/M10-firmware-source.md`。
- root 工具：`tools/wsl/putfw-vm.sh`（`[IMAGE] [TAR]`）、`tools/wsl/hfsvm-putfw.sh`（mount→tar→/fw→umount）、`tools/wsl/putroot30-vm.sh`（克隆/写 plist/拷 D/md5 范例）；`tools/flash-resume.py`（`IMG START LOG`；`/dev/block/sda11`，1 MiB 分段，STALL 120 s 续刷）、`tools/round30.ps1`（等 TWRP→刷→设备 md5→fastboot boot→capture；root31 可照此 clone）。
- root 镜像：`/root/work/ios16/root30.img` = `/mnt/d/hackios-images/ios16-root30.img`（17,179,869,184 B；md5 `dc5be57d14bf99f80c6a5fe4923cd871`；sha256 `1307b6c0a972d90176543d76fed8fadcac6e60c788b1314091e774a4dcb9fa3c`）；`/root/work/ios16/` 现无 root31；D 盘 `hackios-images` 现含 root4-vm/25/27/29/30。
- 补丁：`xnu/patches` 尾 `0190`（H1）、`0191`（io_map 8→16 MiB，346 B；`osfmk/arm/io_map.c:62-65`）、`0192`（相机 C1，80,234 B，待定稿）；`0185` 为 keys 通道映射；0193/0194 GPU、0195/0196 BT 为规划号（写本文件时尚未产生）。
- 时间快照：2026-12-30 23:05；next-session 22:34 快照、H1 计划 22:46 的 w3 状态（后续以 lead 实际为准）。

## 附录 B：boot-arg 与脚本速查

```text
# H2 stages (extra 末尾追加)
sweetht=4                       # load firmware only (root31)
sweetht=5                       # load + self-test: wave 1 once, then wave 11 for 300 ms
sweetht=5 sweethtms=0           # load + wave 1 once only
sweetht=5 sweethtms=1000        # load + max 1000 ms loop
sweetht=5 sweethtf0=1           # load + optional F0 trim + self-test (not first run)
sweetht=6                       # load + HAL serve (iOS haptics; no self-test)
sweetht=6 sweethtf0=1           # load + F0 + serve (optional, not first run)
sweetht=3                       # H1 baseline (configure only; no fw)
sweetht=2                       # H1 ID check only
（不传 sweetht：零副作用；HAL 若首次触感失败会缓存 -2，重启并带 sweetht 即可）
```

```text
# root31 build (WSL) — see §9.2 for full comments
cd /root/work/ios16
cp --reflink=auto root30.img root31.img
tar -C /mnt/c/.../hackios-pdrm00/research/fw-pdrm00/haptic -cf /root/work/fw-haptic.tar aw8697_haptic.bin
bash /mnt/c/.../hackios-pdrm00/tools/wsl/putfw-vm.sh /root/work/ios16/root31.img /root/work/fw-haptic.tar 2>&1 | tee root31-putfw.log
fsck.hfsplus -f -n root31.img | tail -5
md5sum root31.img; sha256sum root31.img
cp root31.img /mnt/d/hackios-images/ios16-root31.img; sync; md5sum root31.img /mnt/d/hackios-images/ios16-root31.img

# TWRP flash (Windows; existing process)
python tools\flash-resume.py D:\hackios-images\ios16-root31.img 0 logs\flash-root31.log
adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"   # must equal host md5
adb reboot bootloader
fastboot boot port\pdrm00\shim\m2-<H2 build>.img      # never `fastboot flash`; extra includes sweetht=4/5/6
# serial: tools\capture-when-present.ps1 -Name root31 -WaitMin 30 -MaxSecs 1800
```

—— 完 ——
