# M12 GPU G0 / G1 落地设计：空 IOAcceleratorES → Adreno 650 探测（PDRM00）

> **性质**：前瞻设计 / 实现蓝图。本任务只新增本文件；未改 `w3/xnu`、未 commit、未碰手机/USB/adb/fastboot/CI、未跑构建。
> **日期**：2026-12-30（证据核对到 19:50）。**目标**：OPPO Reno5 Pro+ PDRM00（SM8250 kona，Adreno 650 `0x06050002`，1080×2400）。
> **基线**：`/root/work/w3/xnu` 已应用到 **0190**（`sweet_haptic` 已入树；`xnu/patches/` 在 19:44 已落盘 `0190-sweet-haptic-h1.patch`）；**下一个空号从 0191 起**（落盘前务必 `ls xnu/patches | tail` 复核）。CI 绿色 `m7c11`（k66，0188+0189，`sweetbt=5`）；上一版 `m7c10`（k65，0187+0188）。**注意**：0190 合入后 `bsd/dev/sweet_ufs.c` 的 init 链比 0189 基线后移了 5 行（见 §2.1），文中行号以 19:57 现树为准，落盘前用 grep 复核。
> **主参考**：`qcom-toolbox/ios-umi`（本地只读 `/root/gpu-ref/ios-umi`，HEAD `9a040610`，2026-11-19；315 个补丁）。本文所有 donor 结论来自读其 `xnu/patches/0087、0160、0161、0162–0177、0239、0313`、`docs/GPU-HANDOFF.md`、`phone/metal2/README.md`、`phone/NativeAdrenoABI.h`，以及本机 `device-report/fdt.dts`、`research/fw-pdrm00/gpu/`、`ref-tools/mkadt.py`、`w3/xnu` 的核对。
> **命名**：按委托范围，本文 **G1 = 0160 + 0161**（`sweetgpu=3` → `=6`），内部拆 G1a（0160，只读第 1–3 步）与 G1b（0161，第 4–6 步）。M12 当前 §3 把 0160 单列为 G1、把 0161 列为 G2a；是同一组工作，只是阶段名不同。

---

## 0. 一页结论

| 问题 | 结论 |
|---|---|
| **w3 现在有 0087 空桩吗？** | **没有**。`grep -R IOAcceleratorES /root/work/w3/xnu` 无结果；0087 只在 ios-umi 补丁里。G0 是**移植** 0087，不是改现有代码。 |
| **G0 改哪里？** | 只改 C++ 文件 `iokit/Kernel/arm/SweetFramebuffer.cpp`（+24 行）：新增 `class IOAcceleratorES : public IOService`（`OSDeclareDefaultStructors` + `OSDefineMetaClassAndStructors`），在 `AppleCLCD::start` 的 `registerService()` 之后分配、`setName("sgx")`、`attach(this)`、`registerService()`。**无 ADT 节点、无 IOKit 匹配表、无 conf 改动**；`IOServiceMatching("IOAcceleratorES")` 按 class 名命中。 |
| **G0 预期日志** | `SWEET FB: empty IOAcceleratorES published (no 30 s wait in CAMetalContextCreate)`；`sweetaccel=0` 时不出现。 |
| **G1 最小文件集** | **3 个文件**：新增 `bsd/dev/sweet_adreno.c`（0160 的 334 行 + 0161 的 251 行，净约 584 行，C 不是 C++）；`bsd/conf/files` 加 1 行；`bsd/dev/sweet_ufs.c` 加 `extern` 与在 `sweet_bt_init();` 后加 1 行调用。**不需要** `SweetAdreno.cpp`、`SweetGPUABI.h`、`iokit/conf/files.arm64`、ADT、固件、`ZAP_MEMORY`、sysctl。 |
| **G1 开关** | 只有 boot-arg：`sweetgpu=N`（默认 0=完全不启动线程）、`sweetgpupause`（默认 2200 ms）。**没有 sysctl**。分四轮：`sweetgpu=3`（只读）→ `=4`（CX）→ `=5`（时钟）→ `=6`（GMU 读）。 |
| **固件** | 7 个 `a650_*` 已在本机 `research/fw-pdrm00/gpu/`，今天复核 sha256 与本机记录一致，**总计 102,396 B**；来自 TWRP 拉取的 vendor 固件。G2c/G3（0163/0164/0166）才用；G0/G1 不碰。 |
| **进 ADT 方式** | donor 把 7 个文件作为 `/sweet-gpufw` 节点的同名原始字节属性；PDRM00 的 `ref-tools/mkadt.py` 目前**还没有**这段（需另开实现任务补）。ADT 从 16,576 B 增至约 120 KB；loader 无固定上限。 |
| **两个最大后续风险** | ① **`ZAP_MEMORY`**：donor 0166 硬编码 umi 的 `0x8681a000`，PDRM00 的 `pil_gpu_region` 是 **`0x8e21a000`（0x2000）**；0166 合入前必须改，否则 zap 加载错地址。② **905 MHz**：PDRM00 是 speed bin 0，OPP v2 有 8 档、最高 905 MHz；donor 只验证到 670，905 的 RPMh level 未知；**G1 只读不投频，任何阶段都不要把 905 当已知档**。 |
| **SweetMetal2** | G6 用户态；需要 G5 的内核服务和 NativeAdreno ABI 就绪，且要 **macOS/Xcode** 构建（ios-umi 仓库只有补丁与 README，没有预编译 bundle）；可与内核并行做“可行性构建”，不能替代 G1，也不能在 G0 里提前设 `MetalPluginName`。 |
| **预计工作量** | G0 0.5–1 天；G1（含 G1a+G1b）2–4 天；ADT 0.5 天（并行）；SweetMetal2 构建 2–4 天（macOS，并行）。G0+G1 合计 **3–5 专注工作日**，真机窗口约 5–7 次 RAM-boot。 |

### 0.1 与 M12 当前文本的差异（以源码/DT 为准）

1. **阶段名**：M12 §3 现在写 G1 = 0160（只读 1–3 步），G2a = 0161（4–6 步）；本文按委托范围把二者合称 G1（G1a/G1b）。两者不冲突。
2. **`SweetAdrenoClass` 不存在**：ios-umi 全树没有这个类名（`grep` 确认）。G5 的真实名字是 `class SweetAdreno : public IOService` 与 `class SweetAdrenoUserClient : public IOUserClient`（`iokit/Kernel/arm/SweetAdreno.cpp`，0173 引入），ABI 头是 `iokit/Kernel/arm/SweetGPUABI.h`（`NativeAdrenoABI`，0175）。它们属于 **G5**，不属于 G1。
3. **没有 sysctl**：0087、0160–0177、0239、0313 里没有任何 `sysctl`；所有闸门都是 `PE_parse_boot_argn`：`sweetaccel`、`sweetgpu`、`sweetgpupause`、`sweetgpuspeed`、`sweetgpuhold`、`sweetmtl`、`sweetadreno`、`sweetfiles`、`sweetgpuirq`、`sweettop`、`sweettopthreads`、`sweetfb_hz`。G0/G1 只用前三个。
4. **`gcc_gpu_cfg_ahb` off 的处理**：M12 §3 G1 行写“若 `gcc_gpu_cfg_ahb is off`，这不是失败——G2 的步骤 4 才开”。源码不支持：0161 的 `sa_gpucc_answers()` 在 `GCC_GPU_CFG_AHB_CBCR(0x171004)` bit31=0（off）时打印 `not touching the GPU clock controller` 并返回 false（bit31=1 才是 `gpucc answers` 并继续）；**0161 全文只写 `GCC_PLL_VOTE(0x152000)` 的 bit16（`gpu_gpll0_div_clk_src` 投票），从不写 `gpu_cfg_ahb`（0x71004）**。所以 G1a 若读到 off，应停下并上报，不能假设后续步骤会打开它。
5. **G0 在 w3 尚不存在**（上面已说）；当前 `w3/xnu` 已有 `sweet_mdp.c`、`sweet_sound` 等，和 M12 某句“PDRM00 无 MDP”不一致（`ref-tools/mkadt.py:216` 也生成了 `sweet-mdp` 节点），但 **G0/G1 不依赖 MDP**，另案处理。
6. **固件按名读取清单**：按 0163/0164/0166 补丁文本，`sa_firmware()` 只按名读 4 个：`a650_zap.mdt`、`a650_gmu.bin`、`a650_sqe.fw`、`a650_zap.b02`；`.elf/.b00/.b01` 未按名读取（仍全部入 ADT 无妨）。M12 表把 `.elf` 写作步骤 12 直接读取，与源码不符，建议以本表为准。

---

## 1. G0：空 `IOAcceleratorES`（补丁 0191）

### 1.1 目标与边界

- **要做的**：让 `AppleCLCD` 启动后发布一个**没有 `MetalPluginName`/`MetalPluginClassName` 的空 `IOAcceleratorES` 服务**。QuartzCore 的 `CAMetalContextCreate`（每进程一次）用 `IOServiceMatching("IOAcceleratorES")` 轮询 300 次、每次 100 ms；找不到就白等约 30 秒。空服务能被找到；Metal 的 `MTLRegisterDevices()` 看到它但没有插件属性就跳过，渲染器保持原样。这是 donor 的 **0087**（原来源 ios-topaz 0138），在 umi 上实测有效。
- **不做的**：G0 **不产生 GPU 加速、不能 open、不能呈现**。第一个真正的“GPU 画帧/呈现”是 G4（0168/0169/0170），第一个 Metal 设备是 G6。本文件把“可被加载”定义为：服务出现在 IORegistry 且能被 `IOServiceMatching("IOAcceleratorES")` 命中；**“呈现”不在 G0 范围**。
- **不改**：`sweetmtl`/`MetalPluginName`/`MetalPluginClassName` 等属性（那是 G5 的 0175 才加的；G0 若提前设会让 Metal 去找不存在的 `SweetMetal2.bundle`）。不碰任何 GPU 寄存器/ADT/固件。

### 1.2 唯一改动文件与锚点

文件：`w3/xnu/iokit/Kernel/arm/SweetFramebuffer.cpp`（当前 776 行）。该文件第 69 行已 `#include <pexpert/pexpert.h>`、已有 `IOKit/IOService.h`、`OSSafeReleaseNULL` 可用，因此**不需要加 include、不需要新文件、不需要改 `bsd/conf/files` 或 `iokit/conf/files.arm64`**。

1. **类定义**：在 `AppleCLCD` 类结束的 `};`（约 150 行）之后、`OSDefineMetaClassAndStructors(AppleCLCD, IOMobileFramebuffer);`（153 行）**之前**插入：

```cpp
/*
 * The graphics accelerator's service class. QuartzCore (CAMetalContextCreate,
 * once per process) polls IOServiceMatching("IOAcceleratorES") 300 times,
 * 100 ms apart, before it goes on: thirty seconds at every backboardd start.
 * One without MetalPluginName/MetalPluginClassName is found and then passed
 * over by Metal (MTLRegisterDevices), which leaves the renderers as they were.
 * (From ios-topaz 0138, via ios-umi 0087.)
 */
class IOAcceleratorES : public IOService {
	OSDeclareDefaultStructors(IOAcceleratorES);
};

OSDefineMetaClassAndStructors(IOAcceleratorES, IOService);
```

2. **发布**：在 `AppleCLCD::start` 的 `registerService();`（256 行）之后、`IOLog("SWEET FB: AppleCLCD %ux%u ...`（257 行）之前插入（0087 的原始块，boot-arg 可关）：

```cpp
	uint32_t accelOn = 1;
	(void)PE_parse_boot_argn("sweetaccel", &accelOn, sizeof(accelOn));
	IOAcceleratorES *accel = accelOn ? OSTypeAlloc(IOAcceleratorES) : NULL;
	if (accel != NULL && accel->init()) {
		accel->setName("sgx");
		if (accel->attach(this)) {
			accel->registerService();
			IOLog("SWEET FB: empty IOAcceleratorES published (no 30 s wait in CAMetalContextCreate)\n");
		}
	}
	OSSafeReleaseNULL(accel);
```

- 类名/父类：`IOAcceleratorES : IOService`（与 donor 逐字一致；没有 `IOUserClientClass`、没有成员函数）。
- 匹配节点：**没有 ADT/设备树节点**；`AppleCLCD::start` 里 `accel->attach(this)` 把它挂在 `AppleCLCD`（display 节点）之下；`setName("sgx")` 只是 IORegistry 里的名字（沿用 PowerVR 历史名字），**匹配的是 class 名 `IOAcceleratorES`**。PDRM00 ADT 里不要再造什么 `gpu` 节点给 G0 用（`sweet,display`/AppleCLCD 已有，见 `mkadt.py:162–166`）。
- 为什么放 `start` 里：它只对匹配到的 display 启动一次（正常每 boot 一行 `SWEET FB: AppleCLCD ...`），不要放全局构造；`attach` 失败/`init` 失败要释放。

### 1.3 预期日志（串口 / persistent log）

正常（默认；或显式 `sweetaccel=1`）：

```
SWEET FB: empty IOAcceleratorES published (no 30 s wait in CAMetalContextCreate)
SWEET FB: AppleCLCD 1080x2400 ... (原有日志)
```

- 每 boot 只应出现 **1 次**；若 0 次：确认 `sweetaccel` 未被其他 boot-arg 覆盖（默认 1）、`AppleCLCD::start` 走到了 `registerService`（原有 `SWEET FB: AppleCLCD` 日志应仍在）、没有在 `attach/init` 失败路径。
- 负对照：`sweetaccel=0` 启动，**不得出现**该行，其余启动与基线一致。
- 注意：`IOLog` 输出可能受 console 设置影响；但该文件现有 `SWEET FB:` 日志在 m7c11 串口可见，G0 用同一 `IOLog`，可同样在串口/持久日志看到。

### 1.4 如何验证 CA/Metal 是否“探到”

G0 没有 user client，**无法从内核直接看到 Metal open**；按下面顺序取证，并把结论写清“只证到发现，不证到使用”：

1. **服务本身**：串口出现上述日志行（负对照 `sweetaccel=0` 不出现）且系统正常启动 → `AppleCLCD::start` 成功发布并注册了 `IOAcceleratorES`。
2. **CA 的 30 秒等待 A/B（donor 的实测现象）**：用**同一镜像、同一 rootfs**，只改 boot-arg：
   - A 组 `sweetaccel=1`（或默认）；B 组 `sweetaccel=0`。
   - 比较从 `SWEET FB: AppleCLCD ...` / backboardd 启动到首个 CA/Metal 相关里程碑的耗时；若本机 rootfs 真的会走 `CAMetalContextCreate`，每进程应节省约 30 秒（300×100 ms）。若 B 组根本没有该等待（rootfs 未跑 CA/Metal），则记录“本机基线无 30 s 等待，G0 收益无法用时间差体现”，**不要伪造 30 秒收益**。
   - 注意日志采集脚本本身不加时间戳；可用“整轮 boot 到同一里程碑的墙钟时间”或现有带时间戳的用户态日志（若有）。先测一次 G0 前基线，避免把 WiFi/首次启动抖动算成收益。
3. **直接查 IORegistry（可选、更硬）**：若 rootfs 有 `ioreg`：`ioreg -l -w0 | grep -i -A3 IOAcceleratorES`（或 `ioreg -c IOAcceleratorES`）应看到 class `IOAcceleratorES`、name `sgx`、parent 为 `AppleCLCD`；也可写一个极小的签名 helper 调 `IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAcceleratorES"), &it)` 打印匹配数（仅当已有构建/安装通道时做，不作为 G0 门槛）。
4. **Metal 是否“使用”它**：G0 **不会**被 Metal 使用：无 `MetalPluginName`/`MetalPluginClassName` 时 `MTLRegisterDevices()` 跳过，CA 继续用原 renderer。要证“Metal 使用”，必须等 G5 的 0175 属性（`sweetmtl=2`）与 G6 的 SweetMetal2 包，届时日志：`SWEET FB: the accelerator points Metal at SweetMetal2 (sweetmtl=2)`、`MTL2[...]`、`SWEET ADRENO: v2 client (Turnip ABI): window 0x...`。G0 不通过 `sweetmtl` 验证。

### 1.5 风险、开关与回退

- 无 GPU 硬件访问；风险仅限 IORegistry 多一个服务，以及默认开（`sweetaccel` 默认 1）对启动路径的微小改变。donor 在全套 23 步之前就把 0087 作为基线，说明它与后续兼容。
- 回退：boot-arg 加 `sweetaccel=0`（不用重编）；或直接 `fastboot boot` 旧镜像 `port/pdrm00/shim/m2-m7c11.img`。G0 与 Wi-Fi 验证不冲突（不碰 GPU 寄存器），但按 M12 的优先级，Wi-Fi join 的验证窗口仍应优先，G0 可在其前后任意 RAM-boot 窗口做。
- 预期失败模式：编译错（宏/头文件）→ 不合并；`attach` 失败 → 串口无新行，检查 `this`/`registerService` 调用顺序；CA 异常（理论不该发生）→ `sweetaccel=0` 回基线并记录。

### 1.6 补丁形态与 CI

- 建议文件名：`xnu/patches/0191-sweet-empty-ioacceleratores.patch`（format-patch 风格，`Subject: [PATCH] sweet: publish an empty IOAcceleratorES`），内容等价 0087 的 24 行；append-only，不改任何已有补丁/上下文。
- `xnu/patches/**` 的变更会触发 `.github/workflows/xnu.yml`（`paths: xnu/patches/**`；CI 把 `xnu/patches/*.patch` 拷到 `dxb/patches/` 后构建，macOS runner，产物 `xnu-kernel`）。下载/解包/生成镜像沿用 `tools/build-m7c11.ps1` 的流程。
- 验证脚本：复制 `tools/round29w21.ps1` 为 `tools/round-g0.ps1`，只改 boot 镜像名与 capture 名，**不要加任何 flash 步骤**（原脚本本来也没有）。boot-arg：`<m7c11 的 EXTRA> sweetaccel=1`（负对照 `sweetaccel=0`）。

---

## 2. G1：Adreno 650 探测（0160 + 0161）

### 2.1 范围与最小文件集

G1 的全部内容 = ios-umi 的 **0160**（只读步骤 1–3）+ **0161**（写步骤 4–6，带 undo）。**没有 C++、没有 IOKit class、没有固件**。逐文件：

| # | 文件 | 改动 | 基线/适配要点 |
|---|---|---|---|
| 1 | `bsd/dev/sweet_adreno.c`（**新建**） | 0160 的 334 行 + 0161 的 251 行，净约 **584 行**（C 源文件） | donor 0160 用 `#if defined(ARM64_BOARD_CONFIG_SWEET)` 包住全文，`#else` 只留空 `sweet_adreno_init()`；w3 的 `makedefs/MakeInc.def:64` 定义了该宏，会编入。文件内**只有一个板级谓词**需要改（见 2.2）。 |
| 2 | `bsd/conf/files` | 加 1 行：`bsd/dev/sweet_adreno.c			standard` | w3 当前 sweet 块有 `sweet_ufs.c`(107)、`sample`(108)、`keys`(109)、`geni`(110)、`touch`(111)、`rpmh`(112)、`wifi`(113)、`bt`(114) 等和 122–132 的其它 sweet 文件；插在 sweet 块内即可（例如 114 行 `sweet_bt.c` 之后）。**不要套 donor 的 113 行上下文**（donor 有 `sweet_pcie.c`，w3 没有）。 |
| 3 | `bsd/dev/sweet_ufs.c` | +2 行：extern 声明 + 调用 | 现树（含 0190）：extern 块 49–60，`sweet_bt_init` 在 59、`sweet_haptic_init` 在 60 → 在 60 后加 `extern void sweet_adreno_init(void);`。init 链：`sweet_audio_init()` 669、`sweet_bt_init()` 674、`sweet_haptic_init()` 678、`return 0;` 679 → 在 **`sweet_haptic_init();`（678）之后、`return 0;`（679）之前**加 `sweet_adreno_init();`（或紧跟 `sweet_bt_init();` 之后亦可；**以 grep 到的 `sweet_haptic_init();`/`return 0;` 为准，不要依赖固定行号**）。**不要套 donor 的 `sweet_pcie_init()` 上下文**（w3 无该函数）。 |

**G1 明确不需要**（避免子代理浪费/冲突）：

- `iokit/Kernel/arm/SweetAdreno.cpp`、`SweetAdrenoUserClient`、`SweetGPUABI.h`、`iokit/conf/files.arm64` 的 `SweetAdreno.cpp` 行、`SweetFramebuffer.cpp` 的 `sweet_adreno_publish(this)`：**G5（0173–0176）**。
- `osfmk/arm/pmap/pmap.c`（0176 每任务窗口）、FIQ/异常路径（0239）、`sweet_files.c`（0172）、`SweetFramebuffer.cpp` 的 GPU hold（0168/0170）：**G4/G5**。
- ADT `/sweet-gpufw` 与 7 个固件、`ZAP_MEMORY` 改址、GMU 固件装载、SMMU 编程、TZ 调用、CP 启动：**G2c/G3（0163/0164/0166）**。
- GENI、regulator framework、SMEM：**全部不需要**（核对 0160–0167 无 `geni`/`regulator`/`vreg`/`smem`/`shmem`；G1 只是直接映射并读写 GCC/GPUCC/GMU 寄存器，加读 `cmd-db` 0x80860000 与 qfprom 0x780000）。
- 新头文件：0 个；G1 用到的 w3 已有：`sys/param.h`、`sys/systm.h`、`kern/clock.h`、`kern/thread.h`、`machine/machine_routines.h`、`pexpert/pexpert.h` 等（`ml_io_map_wcomb` 原型见 `osfmk/arm/machine_routines.h:707`；0160 自己也 extern 声明了 `ml_io_map`/`ml_io_map_wcomb`）。

### 2.2 与 w3 的版本差异 / 必须改的板级谓词

- donor 0160 末尾（init）用 `sweet_board_is_umi()` 做守卫，并在文件头 `extern bool sweet_board_is_umi(void);`。w3 **没有**任何 `sweet_board_is_*`（`sweet_rpmh.c` 498 行里也没有；那是 umi 0083 才引入的）。必须在 `sweet_adreno.c` 内做 PDRM00 本地谓词，**不要去改 `sweet_rpmh.c`**：

```c
#include <pexpert/device_tree.h>   /* SecureDTLookupEntry / SecureDTGetProperty */

static bool
sweet_board_is_pdrm00(void)
{
	static int pdrm00 = -1;
	if (pdrm00 < 0) {
		DTEntry root;
		void const *prop;
		unsigned int size = 0;
		pdrm00 = 0;
		if (SecureDTLookupEntry(NULL, "/", &root) == kSuccess &&
		    SecureDTGetProperty(root, "compatible", &prop, &size) == kSuccess) {
			const char *p = prop;
			static const char want[] = "oppo,pdrm00";
			for (unsigned int i = 0; i + sizeof(want) <= size; ) {
				if (memcmp(p + i, want, sizeof(want)) == 0) {
					pdrm00 = 1;
					break;
				}
				while (i < size && p[i]) {
					++i;
				}
				++i;
			}
		}
	}
	return pdrm00 != 0;
}
```

  依据：`ref-tools/mkadt.py:247` 生成的 root `compatible` 为 `D22AP, iPhone10,3, xiaomi,sweet, oppo,pdrm00, qcom,sm8250, AppleARM`；donor 的 `sweet_board_is_umi()`（0083）就是扫 root compatible 找 `xiaomi,umi`，这里同样扫 `oppo,pdrm00`。然后把 0160 里的 `extern bool sweet_board_is_umi(void);` 删掉、`!sweet_board_is_umi()` 改成 `!sweet_board_is_pdrm00()`。
- donor 0160 的 `bsd/conf/files`/`sweet_ufs.c` hunks 基于带 `sweet_pcie.c` 的树，**直接 `git apply` 会失败**；只把 `sweet_adreno.c` 作为新文件套用（见 2.4），另两个文件按上表手工加行。
- w3 已有 0180–0190（Wi-Fi/BT/MDP/sound/haptic 等）与 `sweet_bt_init()`/`sweet_haptic_init()` 在 init 链尾；**不要照抄 donor 的 `sweet_pcie_init()` 锚点**。除这些外，w3 没有 `sa_*`、`SA_*`、`sweet_adreno*` 符号（已 grep），无命名冲突。
- `SweetFramebuffer.cpp` 行号与 donor 不同（donor 0087 hunk 约在 124/214，w3 在 150/256）；G0 手工套，不要用 `git apply` 硬套。0160/0161 不碰该文件。
- 版本基线：donor 0160/0161 是 umi 上 2026-10-25 的补丁（commit `029428ec` / `a9fd699e`），其 xnu 底座与 w3 同为 blacktop 的 darwin-xnu 树；0162+ 也都在同一底座上。`sweet_adreno.c` 只依赖 `ARM64_BOARD_CONFIG_SWEET`、板级谓词（替换为 `sweet_board_is_pdrm00`）、标准内核 API；G1 阶段无其他依赖差异。

### 2.3 分阶段闸门：`sweetgpu=3` → `4` → `5` → `6`

`sa_thread()` 先 `sa_sleep_ms(5000)`（“let the persistent log start first”），再打印 `SWEET GPU: steps 1 to N (of 6 written)`，逐步执行到 `sa_step_fn[]` 中第 N 步（G1 共 6 步；函数表含结尾 NULL 共 7 项：1=outside、2=fuses、3=gpucc、4=cx、5=clocks、6=gmu read），不回退；最后 `sa_undo_all()`（0161 起；把记录下来的写按逆序放回）再打印 `SWEET GPU: done`。**`sa_announce` 与 `sa_put` 只在 `sa_step == sa_steps`（最后一步）时按 `sweetgpupause`（默认 2200 ms）睡眠**——这就是为什么每一步用精确的 N 并在最后一步停顿留日志；`sweetgpupause=0` 关掉停顿，早期不要用。注：`sa_undo_all()` 与 `putting back ... writes` 是 0161 才加的；只应用 0192（G1a）时 `=3` 没有这行，属正常；0193 合入后 `=3` 会打印 `putting back 0 writes`（或相近的 0 写提示），同样通过。

| 运行参数 | 执行的步 | 写操作 | 关键日志（除模板外） | 通过判据 | 失败/停止条件 |
|---|---|---|---|---|---|
| `sweetgpu=3`（G1a） | 1→3 | **无** | `steps 1 to 3 (of 6 written)`；`gcc gpu_cfg_ahb` 等读值；`RPMh has "gfx.lvl" ...`；`speed bin 0`；GPUCC 各寄存器值；`done` | 步骤 1–3 全部执行；`gpu_cfg_ahb` bit31=1（on，否则步骤 3 会提前返回）；`speed bin 0`；`RPMh has "gfx.lvl"` 与 `"cx.lvl"`/`"mx.lvl"` 至少 gfx/cx 存在；无复位/挂机 | 任何 `... ended the sequence`；`gcc gpu_cfg_ahb is off`；`speed bin` ≠ 0（则先核对 fuse 读数）；按 1–3 步中出现的第一个错误停，不继续碰 GPUCC/GMU |
| `sweetgpu=4`（G1b-4） | 1→4 | 清 `GPUCC_CX_GDSCR(0x3d9106c)` 的 collapse 位（1 次 `sa_put`，先记录旧值） | `step 4: switch the CX half ...`；`about to write gpucc cx_gdscr at 0x3d9106c: ... (was ...)`；`CX is on`（或 `CX is on already`）；`putting back ... writes`；`done` | `CX is on`（或 already-on），随后 undo 有 `put back ...` 且 `done`；无复位 | `CX does not come on`；`the switch is under hardware control`；`the 3D core (GX) has power already`（意外，先停下分析）；任何复位/挂机 → 退回 `=3` / m7c11 |
| `sweetgpu=5`（G1b-5） | 1→5 | 需要 CX on；投票 `GCC_PLL_VOTE` 的 GPU GPLL0 位；写 GPUCC GMU 时钟源（200 MHz，GPLL0 div/1.5）；开 cxo/ahb/cx_gmu/smmu-vote 等时钟（均记录、undo） | `step 5: GCC: vote the 300 MHz GPLL0 tap ...`；`step 5: gpucc: the GMU's clock source to 200 MHz ...`；`step 5: gpucc: the crystal, register bus, GMU and SMMU-vote clocks on`；之后每个时钟的 `about to write ...`；`putting back ...`；`done` | 无 `stays off`、无 `does not take its new source`、无 `ended the sequence`；有 undo 与 `done`；无复位 | 任一 `... stays off` / `gmu_clk_src does not take` → 停；需要旧值/时钟偏移核查；退回 `=4` / m7c11 |
| `sweetgpu=6`（G1b-6） | 1→6 | 步骤 4/5 的写在最后统一 undo；第 6 步本身只读 | `step 6: read the GMU (0x3d6a000): the first accesses inside the GPU block`；GMU `cm3_sysreset`/`cm3_boot_config`/`cm3_fw_init_result`/`always_on_counter_l`（两次）/`_h`/`sptprac_pwr_clk_status`/`rpmh_power_state`/`hfi_ctrl_status`/`ahb_fence_status` 读值；`always-on counter COUNTS (N ticks in ~1 ms; 19200 expected)`；`done` | 明确 `COUNTS`（不是 `stands still`）；无 `... ended the sequence`；最终 undo + `done`；无复位 | `stands still` → GMU 时钟/上电链路不成立，停，不进入 G2；任何复位 → 停 |

**G1 整体通过（exit criteria）**：`sweetgpu=3/4/5/6` 四轮都满足上表，且 `sweetgpu=0`（不传）时无任何 `SWEET GPU` 行、启动与 m7c11 一致；记录本机事实：`speed bin`、`gfx.lvl/cx.lvl/mx.lvl` 表、`gpu_cfg_ahb` 状态、GPUCC 读值、`gmu_clk_src` 值、always-on counter 数值。另：`sweetgpu=0` 只是不进线程；补丁本身**默认完全惰性**（`sa_steps` 静态为 0）。

### 2.4 移植步骤（可直接照做）

1. 复核空号与基线：`ls xnu/patches | tail`（当前 0190 为 haptic；预计 0191/0192/0193）；`cd /root/work/w3/xnu`，确认 `grep -n'IOAcceleratorES\|sweet_adreno' -R .` 无结果（G0 前）。
2. 建跳板：在 WSL 里对 donor 文件建 scratch（或用 `git apply` 于 w3 的临时副本）：
   ```
   cd /root/gpu-ref/ios-umi/xnu/patches
   git apply --include='bsd/dev/sweet_adreno.c' 0160-*.patch   # 在目标树里新建该文件；只取这一文件
   git apply 0161-*.patch                                       # 只改 sweet_adreno.c
   ```
   若不想用 git：直接取 0160 patch 中 `+++ b/bsd/dev/sweet_adreno.c` 后的全部 `+` 行，再用 0161 的 `+` 行改到中间；注意 0161 里同时有 `-` 行（`sa_announce` 等上下文），手工合并后与 donor 0161 之后的 `sweet_adreno.c` 对照。
3. 在 w3 副本里按 2.1/2.2 修改：新建 `bsd/dev/sweet_adreno.c`（已替换谓词）；`bsd/conf/files` 插入 1 行；`bsd/dev/sweet_ufs.c` 插入 extern 与调用。**不要**动 `bsd/dev/sweet_rpmh.c`、`sweet_sample.c`、`SweetFramebuffer.cpp`。
4. 生成两个补丁（建议）：
   - `0192-sweet-adreno-probe.patch` = 0160 等价（新建 `sweet_adreno.c` 的 334 行版 + conf + ufs）；
   - `0193-sweet-adreno-cx-clocks-gmu.patch` = 0161 等价（只改 `sweet_adreno.c`，+251/−1）。
   若想减少 CI 次数，也可合成一个 0192；但拆开后 `sweetgpu=3` 的只读结果可以先独立验证，失败时定位更清楚。**写补丁时先 `ls xnu/patches` 复核编号，两个实现代理不要并发写同一编号/同一文件。**
5. 生成方式：w3 树没有 `.git`；可用 `diff -u`/`git diff --no-index` 与基线副本生成 unified diff，再包成现有补丁的 `From ... Subject: ... ---` 格式；CI 是 `cp xnu/patches/*.patch dxb/patches/` 后按序打，`git am`/`patch -p1` 等价即可。遵守 append-only，不修改已有补丁。
6. 构建/烧录：按 `tools/build-m7c11.ps1` 下载 CI artifact → 解出 `kernel.development.sweet` → WSL `KERNEL=... bash tools/wsl/mk-touch3.sh <name> '<m7c11 EXTRA> sweetgpu=3'` → `tools/make-r3-image.py` 生成 `m2-<name>.img`；`round-*.ps1` 用 `fastboot boot` 只 RAM 启动并 capture。**不要写任何分区。**
7. 真机流程：先 `=3`（只读）→ 通过后 `=4` → `=5` → `=6`；一轮只改一个变量；每轮串口日志存档到 `logs/`，失败即退（见 §4.2）。

### 2.5 预期日志模板（正常路径）

0160/0161 用 `printf`（不是 `IOLog`），格式固定为 `SWEET GPU: ...`；下列为关键行（`...` 是实测值/可变部分；地址为 donor 代码的物理地址，PDRM00 若偏移不同会体现在日志中）：

```
SWEET GPU: steps 1 to 6 (of 6 written)
SWEET GPU: step 1: read the GPU's clocks in the global clock controller
SWEET GPU: 1: gcc pll votes (0x152000) = 0x...
SWEET GPU: 1: gcc gpu_cfg_ahb (0x171004) = 0x...            # bit31 必须 1（on）
SWEET GPU: 1: gcc gpu_memnoc_gfx (0x17100c) = 0x...
SWEET GPU: 1: gcc gpu_snoc_dvm_gfx (0x171018) = 0x...
SWEET GPU: 1: gcc ddrss_gpu_axi (0x171154) = 0x...
SWEET GPU: step 1: look up the GPU's supply rails in cmd-db (memory at 0x80860000)
SWEET GPU: 1: RPMh has "gfx.lvl" at 0x....; levels: ...
SWEET GPU: 1: RPMh has "cx.lvl" at 0x....; levels: ...
SWEET GPU: 1: RPMh has "mx.lvl" at 0x....; levels: ...
SWEET GPU: 1: RPMh has no "mmcx.lvl"                         # 或实际存在
SWEET GPU: step 2: read the GPU's speed-bin fuse (qfprom 0x78419b)
SWEET GPU: 2: qfprom gpu_speed_bin (0x78419b) = 0x10
SWEET GPU: 2: speed bin 0
SWEET GPU: 2: qfprom gpu_lm_efuse (0x7845c8) = 0x...
SWEET GPU: step 3: read the GPU's clock controller (0x3d90000) as the boot loader left it
SWEET GPU: 3: gpucc cx_gdscr (0x3d9106c) = 0x...
SWEET GPU: 3: gpucc cx_hw_ctrl (0x3d91540) = 0x...
...（gx_gdscr/gx_sw_reset/gx_domain_misc/pll1 mode/pll1 L/gmu_clk_src 等）
SWEET GPU: step 4: switch the CX half of the GPU block on (gpu_cx_gdsc): clear its collapse bit
SWEET GPU: 4: about to write gpucc cx_gdscr at 0x3d9106c: 0x... (was 0x...)
SWEET GPU: 4: CX is on
SWEET GPU: step 5: GCC: vote the 300 MHz GPLL0 tap for the GPU; the GPU's bus and memory clocks on
SWEET GPU: step 5: gpucc: the GMU's clock source to 200 MHz (GPLL0 div / 1.5)
SWEET GPU: step 5: gpucc: the crystal, register bus, GMU and SMMU-vote clocks on
SWEET GPU: step 6: read the GMU (0x3d6a000): the first accesses inside the GPU block
SWEET GPU: 6: gmu cm3_sysreset (0x3d7e000) = 0x...
SWEET GPU: 6: gmu cm3_boot_config (0x3d7e004) = 0x...
SWEET GPU: 6: gmu cm3_fw_init_result (0x3d7e070) = 0x...
SWEET GPU: 6: always-on counter COUNTS (N ticks in ~1 ms; 19200 expected)
SWEET GPU: putting back ... writes
SWEET GPU: put back ...
SWEET GPU: done
```

- `done` **不等于通过**：必须 grep `ended the sequence`（任一失败分支）、`stays off`、`does not take`、`stands still`。`=3` 时输出 `steps 1 to 3 (of 6 written)`；`=4/5/6` 同理。
- `steps 1 to N` 中的 “of 6 written” 是 0161 的表长；即使 `sweetgpu=23`，G1 阶段也只会跑到 6。**G1 不要传 23**（会掩盖后续未移植的步）。
- 预期本机 `speed bin 0`（DT `gpu_speed_bin@419b`，已读到 `0x10`）；`gfx.lvl` 地址/levels 是 donor 的 `0x30050` 对照，不许先假定。

### 2.6 编译/链接坑（G1 重点）

1. **`sweet_board_is_umi` 未定义**：若原样保留 extern 声明并调用，C 编译可能只是隐式声明告警、**链接时报 undefined**；按 2.2 替换为本地 `sweet_board_is_pdrm00`。同时确认 `SecureDT*` 声明来自 `<pexpert/device_tree.h>`（不要漏 include；`pexpert/pexpert.h` 不保证带出）。
2. **`sweet_adreno.c` 是 `.c`**：用 C 语法；不要把 donor C++ 文件的任何片段（`SweetAdreno.cpp`）混进来。`printf` 在 XNU 内核 C 可用（donor 已这样用）；不要改成 `IOLog` 导致格式串/参数类型告警。
3. **`#if defined(ARM64_BOARD_CONFIG_SWEET)`**：w3 的 sweet 内核构建定义了该宏（`MakeInc.def:64`）。若 CI 对其它 board config 也编，`#else` 分支会提供空 `sweet_adreno_init()`；但 `sweet_ufs.c` 的无条件调用需要该 stub 存在——0160 已带，保留。**不要删掉 `#else` 空桩。**
4. **`-Wall/-Werror` 类告警**：0160 的 `sa_get` 返回值在 0161 的时钟辅助里有未使用的情况（donor 能过，说明不是 `-Werror=unused-result`）；若 w3 编译选项更严，优先 `(void)`，不要改逻辑。`sa_rpmh_resource` 的 `snprintf` 截断告警不要用 `-Wno` 掩盖，按 donor 原样。
5. **`ml_io_map_wcomb`、`thread_terminate`、`delay_for_interval`、`NSEC_PER_MSEC`**：w3 都有（`machine_routines.h:707` 等）；0160 自己也 extern 了前两个；保留这些 extern 防止头文件差异。
6. **`bsd/conf/files` 多加/漏加**：漏加 → 链接 `sweet_adreno_init` undefined；加错位置（如条件块内）→ 不编入。确认 `nm kernel.development.sweet | grep -i sweet_adreno` 有符号（或看地图文件）。补丁路径以 `bsd/dev/...` 开头，匹配 CI 的 `-p1`。
7. **`sweet_ufs.c` 调用顺序**：放在 `sweet_haptic_init();`（现树 678）之后、`return 0;`（现树 679）之前（或用 grep 到的当前行；若树回退到 0189 基线则在 `sweet_bt_init();` 之后、`return 0;` 之前）；不要放在 `sweet_ufs_init` 之外，也不要删/移动 0180–0190 的现有调用。
8. **`sweetgpu` 解析**：`PE_parse_boot_argn("sweetgpu", &sa_steps, sizeof(sa_steps))`（返回 bool，未传时保持 0）；`sa_steps` 是 `uint32_t`。不要把 `sweetgpu` 设成字符串/负数；`=3/4/5/6` 整数即可。
9. **`sa_thread` 的 `thread_terminate`/`thread_deallocate`**：按 donor 原样；`kernel_thread_start` 成功后 `thread_deallocate`；不要在 `sweet_adreno_init` 里等待线程（它是异步的，5 秒后打印）。Serial/persistent log 需先起，`sweetgpupause` 与 5000 ms 延迟就是为此。
10. **补丁基线**：0160 对 `bsd/conf/files`/`sweet_ufs.c` 的 hunk 在 w3 会失败；不要花时间用 `git apply --reject` 留 `.rej` 文件；手工改后生成干净的 patch。0161 只改 `sweet_adreno.c`，可在 0160 之后直接套。

### 2.7 若问的是“整个 SweetAdreno”的最小文件集（G2–G6 全景，仅定位用）

| 阶段（M12 名） | donor 补丁 | 组件/文件 | 何时要 | 备注 |
|---|---|---|---|---|
| G1a（M12 G1） | 0160 | `bsd/dev/sweet_adreno.c`、`bsd/conf/files`、`bsd/dev/sweet_ufs.c` | 现在 | 本文 §2 |
| G1b（M12 G2a） | 0161 | `sweet_adreno.c`（追加 CX/GMU 时钟读，步骤 4–6） | 现在 | 本文 §2 |
| G2a | 0162 | `sweet_adreno.c`（RSCC、SMMU 读、GMU data 读写回环、TZ 查询；**无固件**） | G1 后 | 仍只读/小幅写 |
| G2c | 0163、0164 | `sweet_adreno.c`；**ADT `/sweet-gpufw`**、`ref-tools/mkadt.py`、7 个固件 | G1 后 | 首次需要固件；GMU 装入/启动 |
| G2d | 0165 | `sweet_adreno.c`（RPMh/PDC、HFI、core power） | G2c 后 | 首次真正 core 上电；GX 上电后不再 undo |
| G3 | 0166、0167（、0171） | `sweet_adreno.c`；**`ZAP_MEMORY` 改址**；核心 SMMU、SQE、ZAP、CP | 高风险门 | 详见 §3.4 |
| G4 | 0168、0169、0170 | `sweet_adreno.c` + `SweetFramebuffer.cpp`（GPU hold/workloop）；BO/IB/fence、2D fill/present | 首次“GPU 画到面板” | 行宽 4320→两行 8640（64 B 对齐）需实测 |
| G5 | 0172–0177（及后续） | `SweetAdreno.cpp`（`SweetAdreno`/`SweetAdrenoUserClient`）、`SweetGPUABI.h`、`iokit/conf/files.arm64`、`SweetFramebuffer.cpp` 的 `MetalPluginName` 等、`pmap.c`、`sweet_files.c`、`sweet_adreno.c` 的 NativeAdreno 提交路径 | Metal 前提 | **没有 `SweetAdrenoClass`**；ABI v1 见 `NativeAdrenoABI.h`（167 行，方法 1..16，最多 16 个 buffer） |
| G6 | 用户态（无内核补丁） | `SweetMetal2.bundle`、Turnip、bridge | 最终 CA Metal | 见 §5 |
| 后续稳定性 | 0239、0313 等 | FIQ fence IRQ、更高频率 | G5/G6 | 0239 需要 `sle`/exception/`pe_fiq`；0313 漏 441.6 档 |

- **共享内存/固件路径 `/sweet-gpufw`**：最早出现在 G2c（0163/0164）；G1 完全不需要。不要提前把固件塞进 rootfs 的 `/fw` 期待生效（`sa_firmware` 只读 ADT 节点）。
- **`ZAP_MEMORY`**：只在 0166（G3）使用；G1 无。
- **GENI/regulator/时钟**：G1 无线程/框架依赖，只有上述直接寄存器读写 + `cmd-db`；regulator framework、GENI、SMEM 不在 donor 0160–0167 里。

---

## 3. 固件、ADT 与高风险点

### 3.1 7 个固件是什么（本机实测，`research/fw-pdrm00/gpu/`）

| 文件 | 大小 (B) | sha256 | 用途 / donor 使用点 |
|---|---:|---|---|
| `a650_gmu.bin` | 41,548 | `df79fa8482fcc7587bb239b9c9e2b24bce4729893b990fe3f82b30da8175b01c` | GMU 处理器固件（code/data）；0164 步骤 13/14 装载并启动 |
| `a650_sqe.fw` | 31,488 | `2a6a0a8390434de2f27df2ec9d6fa7a30a31b32aa4e799aa75c809167c228a3f` | 3D core 的 SQE 微码；0166 步骤 18 按名读取、映射、拷入 core SQE 区；代码打印 `a650_sqe.fw version %#x (Linux a6xx_ucode_check_version wants >= 0x095)`（仅提示，未按版本拒绝） |
| `a650_zap.b00` | 148 | `ec9b9d5a67456384809624b14a00d15d36297e5f2e75728504cd872bc95e0947` | ZAP 镜像分片（签名镜像集的一部分）；当前代码不按名读取，但全收进 ADT |
| `a650_zap.b01` | 6,712 | `88bad65906fa3d0abdd4b1ec69b60cf0233543ecd98ddc1a9197dd7c1236502c` | 同上 |
| `a650_zap.b02` | 1,676 | `a415e5452fa8f597670a6e51010e97bfabca7d20fbce8044caed64d9d5873113` | **可加载的 zap 运行镜像**；0166 步骤 19 拷到 `ZAP_MEMORY`（0x2000 以内） |
| `a650_zap.elf` | 13,964 | `c2792e4ff1b6b1cc6250980dd2505f51e07dc44f5c50fe132ebb1c1bf756cd9d` | ZAP 签名的 ELF 头/哈希段（mdt 镜像集）；当前代码不按名读取，一并入 ADT |
| `a650_zap.mdt` | 6,860 | `839cf41d5c5d3380bbf8bfc965fc8bd06ddf353e3745588ac4a91955f591b2e9` | ZAP 签名头（MDT）；0163 步骤 12 / 0166 步骤 19 按名读取（`sa_firmware("a650_zap.mdt")`） |

- 合计 **102,396 B**（约 100 KiB）。
- 以上 sha256 是 2026-12-30 在本机 `research/fw-pdrm00/gpu/` 用 `sha256sum` 重新计算所得，与 M12 记录一致；文件 mtime 为 12-17（pull 后的本地时间戳）。
- donor 的 `SA_UNDO`/`sa_firmware()` 查找顺序：`SecureDTLookupEntry(NULL, "/sweet-gpufw", &node)` + `SecureDTGetProperty(node, name, &ptr, &size)`；缺失日志：`SWEET GPU: %u: no %s in the ADT (/sweet-gpufw: research/gpu-fw/umi when the ADT was made)`。**不是** rootfs `/fw`，也不是 `hakios_image_file()`。

### 3.2 从哪里取

- **本机已有全部 7 个，直接使用 `research/fw-pdrm00/gpu/`**；来源是 TWRP 从手机 `/vendor/firmware/` 拉取：`tools/pull-fw-twrp.ps1:46–68`（过滤 `a650*`、目标子目录 `gpu`），`research/fw-pdrm00/pull-log.txt:95–101,139–145`（`/tmp/pull-vendor/firmware/a650_*` → `research/fw-pdrm00/gpu/`，时间 21:16:39–42）。G0/G1 不需要重新拉。
- **ColorOS 官方包**：`D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（**9,795,287,180 B**，ColorOS 13 国行全量包，2025-06 构建；见 `research/fw-pdrm00/SOURCE-cos13.md`）。该文件已记录 `RADIO/modem.img`、`RADIO/bluetooth.img`、`IMAGES/odm.img` 的 wifi/bt/haptic 提取；**gpu 目录不是从它提取的**，SOURCE-cos13 未记录 GPU 提取。若需重新溯源，可在 `IMAGES/odm.img` 的 `firmware/` 中查 `a650_*`（理论上 odm 放 vendor firmware；**未验证**，不要把“odm 里一定有”当事实），取出后与上表 sha256 比对；不要为了 G0/G1 去解包 9.8 GB。
- 若将来重拉：`/vendor/firmware/a650_*` 或 `odm.img` 内；以 sha256 为准，不认文件名之外的版本。

### 3.3 如何进 ADT（G2c/G3 之前完成即可）

- 当前 `ref-tools/mkadt.py`（272 行）**没有** GPU/固件逻辑；`pdrm00.adt` 现为 16,576 B；root children 组装在 `ref-tools/mkadt.py:257`：
  `[chosen, defaults, cpus, arm_io, fbcon, buttons] + board_nodes + product + ([] if qemu else [ufs])`。
- donor 做法（umi）：`research/gpu-fw/umi/` 下所有 `a650_*` → 根节点 `sweet-gpufw`，每个文件一个同名属性，值是**原始字节**（不加 NUL）；`sorted()` 顺序无关紧要。PDRM00 的对应实现（建议）：
  - 常量：`GPU_FW_DIR = <repo>/research/fw-pdrm00/gpu`（用 `os.path.dirname(os.path.abspath(__file__))` 定位，避免 cwd 影响）。
  - `board.NAME == 'pdrm00'` 且目录存在时：`files = sorted(f for f in os.listdir(GPU_FW_DIR) if f.startswith('a650_'))`；断言恰好 7 个；节点 `sweet-gpufw`，属性 `[(fname, open(...).read()) for fname in files]`，挂到根 children 末尾（同 donor mkadt 可带 phandle，`sa_firmware` 不依赖 phandle）。
  - 生成：`python3 ref-tools/mkadt.py port/pdrm00/adt/pdrm00.adt --board pdrm00 --highmem`；用 `--dump`（或读回解析）确认 `/sweet-gpufw` 的 7 个属性名与长度逐一等于上表；当前 ADT 的其余属性/节点不应变化（regen 本来会因随机 phandle 有差异，属正常）。
  - 重新生成 payload：`ref-tools/mkpayload.py` 会带上新 ADT；`ref-shim/loader.c:112–133` 按 `adt_size` 把 ADT 拷到 kernel 之后并设 `boot_args->deviceTreeP/Length`，**loader 无固定大小限制**；但 ADT 由 16,576 B 变为约 **120 KB**（+102,396 B 数据 + 节点/属性头），payload/ramdisk 也会相应变大，需重跑 `make-r3-image.py` 并确认镜像尺寸/加载仍正常。建议在 G1 通过后、G2c 之前用一次无 `sweetgpu` 的启动确认“新 ADT + 旧内核”不受影响。
  - 之后把 `port/pdrm00/adt/pdrm00.adt` 与 `ref-tools/mkadt.py` 一起入库；**不要手改二进制 ADT**；ADT 改动不影响 0189 已经生成的旧镜像。
- 若 G2c 时忘带 ADT：`sa_firmware` 打 `no a650_zap.mdt in the ADT ...`，步骤 12 提前结束；不是静默错。G0/G1 没有 `sa_firmware` 调用，所以不要求先改 mkadt（但改好不会影响 G0/G1）。

### 3.4 高风险点 1：`ZAP_MEMORY` 地址（G3，0166）

- donor 0166 硬编码：`#define ZAP_MEMORY 0x8681a000ull`、`ZAP_MEMORY_SIZE 0x2000u`，把 `a650_zap.b02`（1,676 B）`ml_io_map_wcomb(ZAP_MEMORY, 0x2000)` 写入后请 TZ 认证/启动 zap。
- PDRM00 DT：`/reserved-memory/pil_gpu_region@8e21a000`，`reg = <0x00 0x8e21a000 0x00 0x2000>`（no-map）；alias `pil_gpu_mem = "/reserved-memory/pil_gpu_region@8e21a000"`；`/soc/qcom,kgsl-hyp` 的 `qcom,pas-id = 0x0d`（13）与 `qcom,firmware-name = "a650_zap"`。
- **处理**：0166 合入前把 `ZAP_MEMORY` 改为 **`0x8e21a000ull`**（size 仍 0x2000）；按 M12 §6，先 grep 0166（及后续补丁）确认是否只有一处硬编码。`PAS_GPU` 13 不用改（与 donor 相同）。
- **不改会怎样**：在 PDRM00 上 0x8681a000 不是本机的 pil_gpu_region；可能写进其它 reserved/受保护内存或根本不被 TZ 当作 zap 目标 → TZ 认证/启动失败、静默复位，甚至破坏别的保留区。**在 0166 合入且改址之前，不要运行 `sweetgpu>=19`**；G1/G2 步骤不碰它。
- 验证：G3 步骤 19 日志应出现 `TRUSTZONE HAS AUTHENTICATED AND STARTED THE ZAP SHADER`（M12 G3 行）/ `... zap shader ...`；失败则回 `sweetgpu=17`，不要继续 CP。

### 3.5 高风险点 2：905 MHz（G3 之后，0313）

- PDRM00 是 **speed bin 0**（qfprom `0x78419b` 原始 `0x10` → `(>>5)&7 = 0`）；DT `gpu-opp-table_v2` 有 8 档：305@64、400@128、441.6@144、490@192、525@224、587@256、670@320、**905@416（raw 微伏 0x1a0）**；bin 1 才顶到 670。donor umi 的 0313 `speeds[]` 只有 525@224、587@256、670@320（且漏了 441.6/144），**其验证上限是 670**；905 只在 bin0，donor 从未跑过。
- **G1 完全不上 GFX 时钟、不投 regulator/RPMh 电平**：G1 只读 fuse、RPMh 表，默认 `sweetgpuspeed`（0166 里默认 1=305 MHz）不涉及；所以 905 不是 G1 的门禁项，但必须在后续 G3+ 前保持红线：
  - 不要复制 umi 的 `speeds[]`；不要写 905（或任何未验证档）进 GPUCC/PLL/RPMh；
  - 0313 只在 G3 之后、单独一轮验证 525/587/670；905 需等 `gfx.lvl` 电平表（G1 读到的 `levels:`）确认有对应档位，并单独设计/验证（G4+，可选），无把握就不启用；
  - 若 G1 读到 `speed bin` 不是 0，先停下核对 fuse 读法与 DT，不作猜测。
- 关联风险：M12 记的“905 可能对应 RPMh level 384”**是猜测**；本计划不采用。G1 的 `RPMh has "gfx.lvl" ... levels: ...` 就是第一份本机事实，实现代理必须原样抄回。

### 3.6 其它 G2c/G3 前置（供排期，不在本任务实施）

- GMU SMMU 用 DT `gmu_kernel` 的 **5 / 0x400**（不是 `gmu_user` 4）；核心用 **0 / 0x401**（0167 修复必须从一开始就带；0166 原始 0/0x400 是已知 bug）。
- `a650_sqe.fw` 版本校验只是打印（0166 代码未据此 return）；但若本机版本低于 0x095，需在 G3 前确认 CP 是否接受（潜在固件差异，列开放问题）。
- 0166 步骤 17 之后 GX 已上电就**不再 undo**（“collapsing CX under a powered GX has hung a phone”）；这是 G3 回退只能靠断电/重启的原因，G1–G2d 不涉及。
- 0239（GPU fence IRQ/FIQ）与 0176（pmap 每任务窗口）只在 G5 需要；先不碰 `exception`/`sleh`/`pmap`，避免把 G1 的失败面扩大。

---

## 4. 判据、阶段门、回退、工作量与分工

### 4.1 阶段门总表

| 门 | 补丁（预计编号） | 真机参数 | 通过证据（必须抄回日志） | 失败即停 |
|---|---|---|---|---|
| **G0** | 0191（0087 等价） | `<m7c11 EXTRA> sweetaccel=1`；负对照 `sweetaccel=0` | 串口 `SWEET FB: empty IOAcceleratorES published ...` 恰 1 次；`SWEET FB: AppleCLCD ...` 正常；桌面/触控/声音无回归；负对照无该行；能测 CA 的话对比 30 s 等待（无 CA 则记 N/A） | 编译错；新日志不出现；CA/桌面异常 → `sweetaccel=0` 退回 m7c11，不阻塞 G1 |
| **G1a** | 0192（0160 + PDRM00 谓词） | `<EXTRA> sweetgpu=3`（`sweetgpupause=2200` 默认） | `steps 1 to 3 (of 6 written)`；`gpu_cfg_ahb` bit31=1（on）；`speed bin 0`；`RPMh has "gfx.lvl"`/`"cx.lvl"`/`"mx.lvl"` 读值；GPUCC 读值；`done`；无复位 | `gpu_cfg_ahb is off`；读值不似预期/复位；`speed bin` ≠0；任何 `ended the sequence` → 停，不写寄存器 |
| **G1b-4** | 0193（0161，需 0192 已入且 `=3` 通过） | `<EXTRA> sweetgpu=4` | `step 4 ...`；`about to write gpucc cx_gdscr ... (was ...)`；`CX is on`（或 already）；`putting back ... writes`；`done` | `CX does not come on`；`hardware control`；`GX has power already`；复位/挂机 |
| **G1b-5** | 同上 | `<EXTRA> sweetgpu=5` | `step 5` 三段 announce；各时钟写入；无 `stays off`/`does not take`；undo + `done`；无复位 | `stays off`；`does not take its new source`；`CX is off: step 4`；复位 |
| **G1b-6** | 同上 | `<EXTRA> sweetgpu=6` | `step 6: read the GMU ...`；`always-on counter COUNTS (...)`；`done`；无复位 | `stands still`；复位；不进入 G2 |
| **G1 exit** | 0192+0193 | `sweetgpu=0`（不传） | 无 `SWEET GPU` 行，启动同 m7c11；`=3..6` 全过；事实表齐全（speed bin、RPMh 表、gpu_cfg_ahb、GPUCC、GMU counter） | — |

- 每轮日志的判读脚本/清单建议：`grep -E "SWEET GPU|SWEET FB" serial-*.txt`，再单独检查 `ended the sequence|stays off|does not take|stands still|gpu_cfg_ahb is off`。`SWEET GPU: done` 单独出现不是通过。
- `sweetgpu` 未传时 `sa_steps=0`，线程不创建；`sweetgpu` 不合法/为 0 同样不动作。**不要传 `sweetgpu=23`**（G1 只实现 6 步）。
- 真机窗口：G1 每轮是“新 kernel → 新 boot 镜像 → TWRP 进 fastboot → `fastboot boot` → capture 1800 s”，一轮约 30–60 分钟（含 TWRP 等待/下载/解包）。建议 G1a 通过后不要合并 `=4/5/6` 为一次；每步失败都能定位到具体寄存器/时钟。

### 4.2 回退矩阵（安全内核）

| 场景 | 立即动作 | 回退镜像/参数 | 说明 |
|---|---|---|---|
| G0 回归/CA 异常 | 下次 boot 加 `sweetaccel=0`，或直接旧镜像 | `sweetaccel=0` / `port/pdrm00/shim/m2-m7c11.img` | G0 无硬件访问；最坏只是多一个服务 |
| G1a 读到 `gpu_cfg_ahb is off` 或数值不对 | 不进入 `=4/+`；保留日志，回报 lead | 去掉 `sweetgpu`（同一新内核也安全）或 `m2-m7c11.img` | 需另行设计 GCC AHB 时钟；不要即场试写 0x71004 |
| G1 某步复位/黑屏/挂机 | 长按重启 → 正常重启回 ColorOS（RAM boot 不落盘）；需要再测则 boot `m2-m7c11.img` | `m2-m7c11.img`（k66，0189 基线）或 `m2-m7c10.img` | `fastboot boot` 只进 RAM，**没有写 boot 分区**；9008 EDL 救援链未触碰 |
| G1 连续复位/无法确定停在哪步 | 停止该门；退回 `=3`（只读）或完全去掉 `sweetgpu`；把串口最后几行交 lead | `sweetgpu=0` 的同一新内核 / `m2-m7c11.img` | 不要在复位后重放同一组写；先看 `putting back`/`about to write` 最后一条 |
| 补丁本身要撤 | append-only：不删旧补丁；下次构建用不含 0191–0193 的 patch 集（或 revert 对应文件）；boot 默认无 `sweetgpu`/`sweetaccel=0` | 旧镜像 | 不改写已有补丁、不 rebase 整个树（避免丢 0180–0190） |
| 调试期误加参数 | 只改 boot-arg 重建 image（不改内核） | 任意 | `sweetgpu=0` 与 `sweetaccel=0` 均是安全态 |

- **安全内核定义**：以 lead 当前确认可用的稳定镜像为准——`m2-m7c11.img`（CI k66：0188+0189，`sweetbt=5`，当前最新 CI 构建）为第一回退，`m2-m7c10.img`（k65：0187+0188，上一版/Wi-Fi join 用）为更早备选；两者都先用 `ls -l port/pdrm00/shim/m2-*.img` 核对实际存在并记录 md5/sha256 到轮次日志。若 lead 的稳定镜像是其它名字，以 lead 指定为准。
- G1 新内核（0192/0193）即使保留在镜像里，只要 boot-arg 不传 `sweetgpu` 就**不执行任何 GPU 访问**——这是除回退旧镜像外的第二层保险；但真机窗口若已出现复位，仍以旧镜像为准。

### 4.3 工作量估算

| 项 | 专注工作日 | 说明 |
|---|---:|---|
| G0（0191） | 0.5–1 | 24 行移植 + CI + 1–2 次 RAM boot（正/负对照） |
| G1a（0192，只读步骤 1–3） | 1–2 | 建文件、板级谓词、conf/ufs 挂接、CI、`sweetgpu=3` 1–2 次 boot、抄 RPMh/fuse/GPUCC |
| G1b（0193，步骤 4–6） | 1–2 | 0161 合并、CI、`=4/5/6` 3 次 boot、判读 |
| G1 小计 | **2–4** | 不含真机排队 |
| ADT `/sweet-gpufw` + 校验（可并行） | 0.5 | 不 boot；G1 通过后即可做；G2c 前完成 |
| SweetMetal2 可行性构建（可并行，macOS） | 2–4 | 与 G0/G1 无文件冲突；需 Mac/Xcode；结果只影响 G6 排期 |
| **G0+G1 合计** | **3–5** | 真机窗口约 5–7 次；当前手机不在/用户外出时墙钟拉长；CI 每次几分钟到几十分钟 |

### 4.4 下一步动作清单（供主代理拆子代理）

**现在就能做（不需手机）**

1. **Lead**：确认并冻结编号——截止 19:44 已有 `0190-sweet-haptic-h1.patch`；预计 **G0=0191、G1a=0192、G1b=0193**（落盘前再 `ls xnu/patches | tail`；若 haptic 又占号则顺延）。任何并发写补丁的代理必须只动自己的编号。
2. **`impl-g0`**（0.5–1 d）：在 w3 的 `SweetFramebuffer.cpp` 按 §1.2 加类与发布块（行 150/153、256/257 锚点）；生成 `0191-*.patch`；CI；下载 artifact、生成 G0 镜像并安排一次 `sweetaccel=1`（+ `sweetaccel=0` 负对照）RAM boot；回报串口行、是否测到 30 s 等待变化。写范围：`xnu/patches/0191-*`、`w3/xnu/iokit/Kernel/arm/SweetFramebuffer.cpp`、`tools/round-g0.ps1`、`logs/`。
3. **`impl-g1`**（2–4 d，0192 与 0193 同一 owner）：按 §2.1/2.2/2.4 建 `sweet_adreno.c`（0160+0161，改成 `sweet_board_is_pdrm00`）、改 conf/ufs（当前树已含 0190，`sweet_ufs.c` 锚点见上，先 grep 再改）；先交 0192（`sweetgpu=3`），CI 绿并 boot 通过后交 0193，再依次 `=4/5/6`；回报每轮关键日志与失败行（尤其 `gcc_gpu_cfg_ahb`、`speed bin`、`RPMh levels`、`CX is on`、`always-on counter COUNTS`）。写范围：`xnu/patches/0192-*`、`0193-*`、w3 `bsd/dev/sweet_adreno.c`、`bsd/conf/files`、`bsd/dev/sweet_ufs.c`、`tools/build-m7c12*.ps1`、`tools/round-g1*.ps1`、`logs/`。
   - 为什么不拆 G1a/G1b 两个并行代理：两者写同一个 `sweet_adreno.c` 与同一 patch 序列，必须串行；G0 与 G1 文件不相交，可并行准备，但真机测试由 lead 串行排（且优先 Wi-Fi 验证窗口，见 M12 §4.4）。
4. **`impl-adt`**（0.5 d，G1 通过后、G2c 前）：按 §3.3 改 `ref-tools/mkadt.py`（GPU_FW_DIR、pdrm00、`sweet-gpufw`、append 根）；重新生成 `port/pdrm00/adt/pdrm00.adt`；用 `--dump`/解析核对 7 属性（名称+长度+sha256）；重建 payload 并检查镜像尺寸；不 boot（或只在 lead 给窗口时做一次无 `sweetgpu` 验证）。写范围：`ref-tools/mkadt.py`、`port/pdrm00/adt/pdrm00.adt`、生成的 payload/镜像。
5. **`impl-metal2`**（2–4 d，macOS，可立即启动可行性检查）：先回答“这台机器/可用 Mac 能否装 Xcode iOS16 SDK + Rust 1.98 + Mesa 构建依赖”；再按 donor `phone/metal2/README.md` 与 `docs/GPU-HANDOFF.md` 试构建 `libvulkan_freedreno.dylib` + `SweetMetal2.bundle`；产出物与步骤写 notes（如 `notes/M12-metal2-build.md`，由 lead 分配，不在本任务）。写范围：`phone/metal2/` 或独立 build 目录、`notes/M12-metal2-build.md`。
6. **Lead 决策**：a) 真机窗口：Wi-Fi join 验证优先（M12 §4.4），还是先做 G0；b) 是否允许 `impl-g1` 在 G1a 失败（`gpu_cfg_ahb off`）时停；c) 是否有 macOS 资源启动 SweetMetal2 构建；d) 是否按本文把 0161 归入 G1 门（与 M12 现有 G1/G2a 编号统一）。
7. **验证/记录**：实现代理每轮把串口日志路径、镜像名、boot-arg、CI run/artifact id 写入 `logs/`/`notes/next-session.md`（按协作规则，持续更新）；本文件只做设计，不记录未来实测结果。
8. **暂不做**：0162+、ADT 之外的固件处理、ZAP_MEMORY、`SweetAdreno.cpp`、pmap、FIQ、`sweet_mdp`；这些等 G1 事实出来再排。

### 4.5 建议的子代理并行图

```
lead（编号/窗口/决策）
├─ impl-g0（0191；SweetFramebuffer.cpp）──┐  文件不相交
├─ impl-g1（0192+0193；sweet_adreno.c/conf/ufs）──┼─ 真机 boot 窗口由 lead 串行排
├─ impl-adt（mkadt.py + pdrm00.adt；不 boot）──┘  （G1 后可并行）
└─ impl-metal2（macOS 构建；不依赖内核）──→ 可行性报告
```

依赖：G1b 的 boot 必须在 G1a 通过后；ADT 变更可在 G1a 通过后任意时点做，只需在 G2c 前；SweetMetal2 与 G0/G1 无依赖（可先做工具链检查）。不要同时让两个代理改 `xnu/patches/` 的编号或同一内核文件。

---

## 5. 与 SweetMetal2 的衔接

### 5.1 依赖链（为什么 G0/G1 不能直接接 SweetMetal2）

```
G0 空 IOAcceleratorES（仅被 CA 发现；Metal 跳过）
  └─ G1 时钟/CX/GMU（本文件）
       └─ G2/G3 GMU+CP 启动、ZAP（§3）
            └─ G4 2D/BO/IB/fence/present（SweetFramebuffer GPU hold）
                 └─ G5 SweetAdreno + SweetAdrenoUserClient + NativeAdreno ABI（SweetGPUABI.h）
                      └─ G6 SweetMetal2.bundle（Metal→Vulkan/Turnip）+ 用户态环境
```

- G5（0173/0174/0175/0176/0177）在 `IOAcceleratorES` 上设置 `MetalPluginName="SweetMetal2"`、`MetalPluginClassName="SweetMTL2Device"`、`IOGLBundleName="SweetMetal2"`、`model="Adreno 650"`（0175 的块，仅在 `sweetmtl != 0` 时；默认 0）；日志：`SWEET FB: the accelerator points Metal at SweetMetal2 (sweetmtl=2)`。
- **G0/G1 必须保持 `sweetmtl` 不设/为 0**：否则 Metal 会去找尚不存在的 SweetMetal2 bundle。`sweetmtl=2` 只在 G5 合入后用。
- G5 还需内核侧 `SweetAdreno` 服务与 `SweetAdrenoUserClient`（0173/0174）、`SweetGPUABI.h`（NativeAdrenoABI v1，方法 1..16，最多 16 个 buffer；0175）、`iokit/conf/files.arm64` 加 `SweetAdreno.cpp`、`SweetFramebuffer.cpp` 的 `sweet_adreno_publish(this)`（由 `AppleCLCD::start` 调）、`pmap.c` 的 per-task VA 窗口（0176）、`sweet_adreno.c` 的 NativeAdreno 提交路径（0175 后半、0177 present/fence）。更晚才需 0239 FIQ 或轮询 fence、0313 高频。**上述都不在 G1 范围。**
- G4 的 `sweetgpuhold`/workloop（0168/0170）是面板 GPU hold，亦不属于 G1；G0/G1 不停用现有 CPU 呈现路径。

### 5.2 启动参数与运行时文件（G6 时）

- boot-arg：`sweetgpu` 到完整步数（donor 的记录是 23 步全绿；**我们的步数上限以实际合并的补丁为准，不会超过表长**）、`sweetmtl=2`、`sweetgpuhold`（呈现 hold，按 G4/G5 需要）、`sweetgpupause=2200`（保留日志落盘）。
- `sweetmtl=2` 时 `SweetFramebuffer.cpp` 设置 4 个 Metal 属性（见上）；`sweetmtl=0` 时保持空桩。
- Turnip 默认按 `IOServiceMatching("IOAcceleratorES")` 找加速器；G5 后真正的 driver 是 `SweetAdreno` 服务，因此用户态环境必须设 `TU_DARWIN_SERVICE=SweetAdreno`（donor 放在 `/var/local/mtl2-env`），否则 Turnip 会去打开空桩/错的服务。G5 时再对照 `phone/NativeAdrenoABI.h` 与 Turnip 补丁确认 `SweetAdrenoUserClient` 的类型匹配细节（donor 记录过 type 0x4147 的默认假设，以实际源码为准）。
- 运行环境文件（按 donor NOTES）：`/var/local/mtl2.log`（0666）、`/var/local/mtl2-clients`、`/var/local/m2v-cache`（0777）、`/var/local/mtl2-env`（含 `TU_DARWIN_SERVICE=SweetAdreno`）；Turnip 日志 `/var/local/turnip-<proc>.log`。这些在 rootfs/用户态，不是 G0/G1 内容；做 G6 时放到**单独的 rootfs 副本**，不要污染当前 Wi-Fi 验证用的 `root30`。

### 5.3 SweetMetal2 的 macOS/Xcode 前置（关键外部卡点）

- ios-umi 仓库**不含** `SweetMetal2.bundle` 源码或预编译产物；只有 `phone/metal2/README.md`（补丁顺序/工具链）与 `phone/NativeAdrenoABI.h`、`phone/sweet-gpu-test.c` 等。需要从 donor NOTES 记录的来源重建：
  - Mesa/Turnip：Mesa `85fda3b3` + UniXNU patches/mesa（9 个）+ Turnip darwin KMD 补丁（`phone/turnip` 4 个）；meson cross 文件 `arm64-apple-ios16.0`；需要 `glslangValidator`、`bison` 3、Python 3.13 venv（`mako`、`pyyaml`、`packaging`、`meson`）；产物 `libvulkan_freedreno.dylib`（donor 记录 17.9 MB）。
  - metal2vulkan：`steelbrain/metal2vulkan @720ef1ce` + ios-apollo 的 0001–0016、0100–0102 + `bridge-alias-writes.diff` 等；Rust/cargo 1.98，target `aarch64-apple-ios`；bridge 文件 `NativeMetalBridge.rs/.h`、`NativeMetalObjects.rs`；fixtures 用 `llvm-as`。
  - `SweetMetal2.mm` + `NativeBridgeMetalFrontend.mm`：`xcrun -sdk iphoneos clang++ -target arm64-apple-ios16.0 -x objective-c++ -std=c++20 -fobjc-arc -O2 -g -bundle ...` 链接 bridge 头/库；`Info.plist` 的 `NSPrincipalClass` = `SweetMTL2Device`；dylib 与 bundle ad-hoc 签名（`codesign`/`ldid` 方式按 donor 验证）；安装到 `/System/Library/Extensions/SweetMetal2.bundle`（donor 记录 4 个文件）。
  - 所有这些都需要 **macOS + Xcode（含 iOS 16 SDK）+ Rust/cargo**；Linux/WSL 无法完成 iOS 目标的 clang/ObjC++/bundle 链接与签名。当前本机 Windows/WSL 没有该工具链（待确认是否有可用的 Mac 或 macOS runner；现有 kernel CI 是 macOS 15，但用户态构建需另配缓存/耗时，未验证）。
- 即使有 Mac，也必须在 **G5 内核通过后** 才能做端到端验证；在此之前的产出只是“可构建/可签名”的 bundle 与构建记录，不能证明 GPU 工作。
- 许可证：ios-umi 为 MIT，XNU patches 为 APSL 2.0，Turnip/Mesa 为 MIT；bridge 的许可证需按 M12 §6 核对后再分发。不要从未知来源拿预编译包。

### 5.4 前置检查清单（G6 前）

- [ ] G0/G1/G3/G4/G5 全绿；`sweetmtl=2` 只在 G5 后启用。
- [ ] `SweetGPUABI.h` 与 Turnip 的 kernel-driver ABI 版本一致（NativeAdrenoABI v1；0176 后的 ABI 增量按 donor 对齐）。
- [ ] `TU_DARWIN_SERVICE=SweetAdreno` 与 `/var/local/mtl2-env` 存在；`/var/local` 文件权限正确。
- [ ] rootfs 副本已注入 `SweetMetal2.bundle`（含 `Info.plist`/`SweetMTL2Device` 主类/dylib），ad-hoc 签名有效，安装位置 `/System/Library/Extensions/SweetMetal2.bundle`。
- [ ] 启动日志出现 0175 的 `SWEET FB: the accelerator points Metal at SweetMetal2 (sweetmtl=2)`，随后 `MTL2[...]`、`SWEET ADRENO: v2 client (Turnip ABI): window 0x...`（按 donor 日志格式）；无 `MTL2` 报错/缺插件。
- [ ] 回退：`sweetmtl=0` + 旧 rootfs/旧镜像；不要把 G6 失败归因到 G1 的时钟事实。

---

## 6. 证据、命令速查与开放问题

### 6.1 关键证据位置

- donor 补丁：`/root/gpu-ref/ios-umi/xnu/patches/0087-*.patch`、`0160-*.patch`、`0161-*.patch`、`0162–0177-*.patch`、`0239-*.patch`、`0313-*.patch`。
- donor 文档：`/root/gpu-ref/ios-umi/docs/GPU-HANDOFF.md`（23 步、暂停/日志、`sweetgpu=N`、故障处理）；`phone/metal2/README.md`（工具链/补丁顺序）；`phone/NativeAdrenoABI.h`（ABI）；`NOTES` 里 SweetMetal2 构建/安装记录（3235–3325）。
- w3 锚点：`iokit/Kernel/arm/SweetFramebuffer.cpp:150/153`（类结束/`OSDefineMetaClassAndStructors(AppleCLCD…)`）、`:256/257`（`registerService`/`IOLog`）、`:69`（`pexpert/pexpert.h`）；`bsd/dev/sweet_ufs.c:49–60`（extern，60 `sweet_haptic_init`）、init 链 `sweet_audio_init()` 669 / `sweet_bt_init()` 674 / `sweet_haptic_init()` 678 / `return 0;` 679（含 0190 的现树）；`bsd/conf/files:106–114`（sweet 块；新增行插在 114 `sweet_bt.c` 后即可）；`osfmk/arm/machine_routines.h:707`（`ml_io_map_wcomb`）；`makedefs/MakeInc.def:64`（`ARM64_BOARD_CONFIG_SWEET`）。
- PDRM00 DT（`device-report/fdt.dts`）：root compatible 在原厂 dump 里是 `qcom,kona-mtp…`（3–6 行），`oppo,pdrm00` 是 `ref-tools/mkadt.py` 生成 ADT 时追加的（`ref-tools/boards/pdrm00.py:9`）；`pil_gpu_region@8e21a000`（33604–33609）；`qcom,kgsl-hyp`（32281–32286，pas-id 13）；`qcom,gmu@3d6a000`（32663–32696，`gmu_user` 4/0x400、`gmu_kernel` 5/0x400）；`gpu-opp-table_v2`（32739–32782，含 905@0x1a0）；`qcom,kgsl-3d0@3d00000`（chipid 0x6050002、`rscc` 0x3de0000、`gfx3d_user` 0/0x401、`gfx3d_secure` 0/0x402）。
- ADT/构建：`ref-tools/mkadt.py`（`build()` 根 children 在 257 行；`board_nodes` 210–216；无 GPU 逻辑）；`port/pdrm00/adt/pdrm00.adt`（16,576 B）；`ref-tools/mkpayload.py`；`ref-shim/loader.c:112–133`；`ref-tools/boards/pdrm00.py:9`（`COMPATIBLE` 含 `oppo,pdrm00`）。
- 固件：`research/fw-pdrm00/gpu/a650_*`（本次 `sha256sum` 复核）；`research/fw-pdrm00/pull-log.txt:95–101,139–145`；`tools/pull-fw-twrp.ps1:46–68`；`research/fw-pdrm00/SOURCE-cos13.md`（ColorOS 包与 wifi/bt/haptic 提取；GPU 未记）。
- 流程脚本：`.github/workflows/xnu.yml`（`paths: xnu/patches/**`；cp `*.patch` 到 dxb/patches 构建；artifact `xnu-kernel`）；`tools/build-m7c11.ps1`、`tools/wsl/mk-touch3.sh`、`tools/make-r3-image.py`、`tools/round29w21.ps1`、`tools/capture-when-present.ps1`。

### 6.2 命令速查（实现代理）

```sh
# 0) 先复核空号 / 基线（WSL）
ls /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00/xnu/patches | tail -5
# 当前应看到 0190-sweet-haptic-h1.patch；预计 GPU: 0191/0192/0193

# 1) 锚点确认
grep -n "OSDefineMetaClassAndStructors(AppleCLCD\|registerService()\|SWEET FB: AppleCLCD" \
  /root/work/w3/xnu/iokit/Kernel/arm/SweetFramebuffer.cpp
grep -n "sweet_bt_init\|return 0;" /root/work/w3/xnu/bsd/dev/sweet_ufs.c | tail -8

# 2) 取 donor 新文件（在 w3 的临时副本里）
cd /root/gpu-ref/ios-umi/xnu/patches
git apply --include='bsd/dev/sweet_adreno.c' 0160-*.patch
git apply 0161-*.patch

# 3) 生成 boot 镜像（示意；<EXTRA> = m7c11 的 EXTRA，见 tools/round29w21.ps1）
KERNEL=/root/work/artifacts/<k>/kernel.development.sweet \
  bash tools/wsl/mk-touch3.sh <name> '<m7c11 EXTRA> sweetgpu=3'
python tools/make-r3-image.py --template backup-pdrm00/bk/recovery-current-TWRP.img \
  --ramdisk port/pdrm00/shim/payload-<name>.bin --out port/pdrm00/shim/m2-<name>.img --step 6 --delay 25

# 4) 真机：只 RAM boot（复用 round 脚本流程，绝非 flash）
# 等 TWRP adb → adb reboot bootloader → fastboot boot port\pdrm00\shim\m2-<name>.img
# → tools\capture-when-present.ps1 -Name root... -WaitMin 30 -MaxSecs 1800

# 5) 判读
grep -E "SWEET GPU|SWEET FB" logs/serial-*.txt
grep -nE "ended the sequence|stays off|does not take|stands still|gpu_cfg_ahb is off" logs/serial-*.txt
```

- G0 boot-arg：`<m7c11 EXTRA> sweetaccel=1`（负对照 `sweetaccel=0`）。
- G1 boot-arg：`<m7c11 EXTRA> sweetgpu=3`，之后依次 `=4`、`=5`、`=6`；保持 `sweetgpupause=2200`；不要加 `sweetmtl`/`sweetgpuhold`/`sweetgpuirq`/`sweetadreno`。
- m7c11 EXTRA 参考（`round29w21.ps1`）：`sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a sweetbt=5`。固定 CMD 已有 `wdt=-1`、`sweetlog=1`、`sweetfb_noconsole=1` 等（见 `mk-touch3.sh`），不要改。
- 若需先跑 G0 再跑 G1，建议镜像名分开（如 `m2-m7c11g0.img`、`m2-m7c12g1.img`），日志 capture 名分开，免得覆盖。

### 6.3 开放问题（G1 真机结果回答；不阻塞现在开工）

1. PDRM00 `gcc_gpu_cfg_ahb` 当前是否已由 bootloader 打开（决定 G1a 能否继续）？`gpu pll votes` 值？
2. PDRM00 `gfx.lvl`/`cx.lvl`/`mx.lvl` 的实际 RPMh 地址与 levels 表；905 的 level 是否在表中（影响 G3+）。
3. 本机 `gpu_speed_bin` 是否确为 0（预计 `0x10`）；`gpu_lm_efuse` 原始值。
4. 当前 rootfs（`root30`）是否真的跑 `CAMetalContextCreate`、是否存在可测的 30 s 等待（决定 G0 收益的 A/B 证据）；若没有，G0 仅以服务发布日志 + 负对照验收。
5. w3 合并 0160/0161 后的实际行数/告警（是否与 donor 584 行一致；`-Werror` 是否触发）。
6. ADT `/sweet-gpufw` 实现后的 `--dump` 长度/属性校验、payload 尺寸；loader 在 ~120 KB ADT 下的启动是否正常（G1 通过后无 `sweetgpu` 验证一次）。
7. 本机 SQE 固件版本（打印值）是否 >= 0x095；若不是，G3 前需评估 CP 兼容性。
8. 可用的 macOS/Xcode 资源；若没有，SweetMetal2 构建停在“不可行/需外部资源”，不阻塞 G0/G1/G3/G4。
9. M12 与本文的命名/编号统一（G1 是否含 0161）；`0190` haptic 之后若又有并发补丁，GPU 编号顺延。

---

*本文件是本次前瞻研究的唯一产出；没有修改任何代码、补丁、ADT、固件或构建脚本。*
