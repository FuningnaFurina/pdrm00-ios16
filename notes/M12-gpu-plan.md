# M12 PDRM00 GPU（Adreno 650 / SM8250）Metal 硬件加速：前瞻与可执行方案

日期：2026-12-30  
状态：只读调研完成（未改代码、未构建、未碰手机/串口/CI）  
性质：前瞻研究 + 下一阶段行动建议；其中硬件数字均**待 PDRM00 真机探针确认**，不要当成已验证结论。  
取代关系：本文取代 `notes/M7-gpu-plan.md` 的路线判断（见 §1.4 逐条更正）；M7 的历史记录保留。

---

## 0. 结论先行

1. **可行，而且不用从零写。** 当前最成熟的同 GPU、同系统版本先例是 **`qcom-toolbox/ios-umi`（小米 10 umi，SM8250 + Adreno 650，iOS 16.7.16，iPhone X userland）**：内核侧 23 步 A650 bring-up 已全绿，用户态用 **`SweetMetal2`（metal2vulkan 桥 + Mesa Turnip Vulkan）**，CoreAnimation 和 App（含 Safari）都走 Metal。另有 `JNP101/ios-pipa`（小米平板 6，SM8250-AC + A650，iPadOS 16.7.16）的 Metal-over-Turnip 成功记录。
2. **首选路线 = ios-sweet 系“内核 SweetAdreno + 用户态 SweetMetal2”**：
   `Metal.framework → IOAcceleratorES 插件 (SweetMetal2.bundle) → metal2vulkan → Mesa Turnip → NativeAdreno ABI (SweetGPUABI.h) → SweetAdreno user client → bsd/dev/sweet_adreno.c → A650/GMU/CP/SMMU`。
   - 不是纯用户态：内核必须提供 A650 KMD（BO/IB/fence/IRQ/SMMU 窗口）。
   - 不是把 Vulkan 架在 Metal 上；方向是 **Metal → Vulkan**，Turnip 是底层 Vulkan 驱动。
   - 不需要复刻 HakiOS-metal 的“内核内 AIR→NIR→ir3 + 自写 MTLDevice 插件”；只复用/构建 SweetMetal2 用户态包。
3. **工作量**：不是 M7 的“6–12 周从零”。有 ios-umi 全套补丁可参照时，内核 G0–G5 约 **2.5–4 周专注工作**，用户态联调到 CA Metal 桌面再加 **2–4 周**；含适配/构建/偶发挂机，现实预算 **6–9 周**。若只做 G0 空桩，**0.5–1 天**。用户态包构建（macOS + Xcode + cargo + Mesa）是唯一可能让项目停在 G5 的外部卡点。
4. **风险与优先级**：GPU 是性能/功能增强，不阻塞桌面；**当前 Wi-Fi join（0186/0187）优先级更高**。真机 GPU 探针可能静默复位或挂机并冲掉 pstore/串口证据，**不要和 Wi-Fi 验证共用同一轮真机窗口**。现阶段只适合做不碰硬件的准备与 G0。
5. **如果只做一件事：先做 G0** —— 把 ios-umi 基线里的 `0087-sweet-empty-ioacceleratores.patch`（24 行空 `IOAcceleratorES`）移植进我们的 `SweetFramebuffer.cpp`，`sweetaccel=1` 启动一次，确认串口发布日志且桌面不回归。它不产生 GPU 加速，但半天可完成、零硬件风险、不动 Wi-Fi，能消除 CA 的 30 秒 Metal 探测等待，并验证我方基线确实只差这一步。  
   如果你愿意投入一周而不是半天，那一周应给 **G1（`sweetgpu=3` → `=6`：RPMh/fuse/时钟/GMU 上电）**；它才是“整个 GPU 项目是否成立”的 go/no-go，G0 通过后不要停在空壳。

---

## 1. 架构与先例

### 1.1 iOS 16 的 GPU 栈与发现链（已核实到什么程度）

- **发现入口**：CoreAnimation/Metal 的用户态部分通过 IOKit 找 `IOServiceMatching("IOAcceleratorES")` 的服务。HakiOS 的实测日志与 ios-sweet 0087 的注释相互印证：`CAMetalContextCreate` 每进程会轮询 300 次、每次 100 ms；找不到 `IOAcceleratorES` 时 backboardd 启动要等约 30 秒。
- **空桩行为**：只发布一个没有 `MetalPluginName` / `MetalPluginClassName` 属性的 `IOAcceleratorES : IOService`（0087 的 24 行），Metal 的 `MTLRegisterDevices()` 会找到它但跳过，**CA 继续用 CPU renderer**，只省掉 30 秒等待。这一步不需要实现任何 `MTLDevice` 方法。
- **插件发现**：节点属性 `MetalPluginName` / `MetalPluginClassName`（ios-umi 0175 还设 `IOGLBundleName`、`model`）告诉 Metal 到 `/System/Library/Extensions/<MetalPluginName>.bundle` 加载哪个 `MTLDevice` 子类。HakiOS 的实测（`-initWithAcceleratorPort:`、`-featureProfile`、`-maxBufferLength`、`-newCommandQueue:`、`-setCompletionQueue` 等）说明 iOS 16.5 的 CA/Metal 确实走这套；ios-umi 在 **iOS 16.7.16** 上把 `MetalPluginName` 指向 `SweetMetal2`、类名 `SweetMTL2Device`，并成功让 CA 走 Metal。因此 M7 所担心的“iOS 16.7 的 CA 未必认 MetalPluginName”**已被先例消除**。
- **HakiOS 路线（M7 的基准）**：内核/用户态把 Metal 命令直接翻成 Adreno PM4，着色器 AIR→NIR→ir3，全部插件内完成；它证明了 ABI 可行，但依赖 A642L 移植且 A650 结果不佳（`hakios-psyche` 上 A650 的 hakios-metal `metal=1`  hangs）。它仍可作 iOS 16 ABI 的旁证，但**不是本项目的首选代码来源**。
- **ios-sweet 路线（本项目直接相关）**：内核 `SweetAdreno` 提供类 DRM 的对象/提交/围栏 ABI；用户态 `SweetMetal2.bundle` 基于 metal2vulkan + Turnip，把 Metal 翻译成 Turnip 的 Vulkan 调用再落到精致的 A650 KMD；IOAcceleratorES 只是把两者接起来的声明。真正困难的 GPU 上电/微码/CP 在 `sweet_adreno.c`，真正困难的 Metal 语义在 metal2vulkan，两者都不要求我们新写编译器。

### 1.2 先例矩阵（外部 web 信息只作线索；未在 PDRM00 复现）

| 先例 | 硬件 / 系统 | 方案与已声称状态 | 对本项目价值/限制 |
|---|---|---|---|
| **qcom-toolbox/ios-umi**（本地只读副本 `/root/gpu-ref/ios-umi`，HEAD `9a040610`，2026-11-19） | 小米 10 umi，SM8250，**A650**，iOS 16.7.16，iPhone X userland | **首选**。SweetGPU 0160–0200 的 23 步 bring-up 全绿；`SweetAdreno` user client + NativeAdreno ABI；metal2vulkan bridge + Turnip；`SweetMetal2.bundle` 供 CA 与所有 App（Safari 也 Metal）；有 `docs/GPU-HANDOFF.md`、实测记录与后续 0239–0251/0282/0311–0313 稳定性修复。 | 同芯片同 GPU 同 OS 版本；其补丁与文档最完整。限制：umi 是 Mi 10 且其**基线**与我们的 `w3` 树不同；其 1080p 面板/呈现路径、MDP 与我们的 SweetFramebuffer 基线可能有差异；补丁编号 `0186/0187` 与我方撞车。 |
| **JNP101/ios-pipa** | 小米平板 6 pipa，SM8250-AC，**A650**，iPadOS 16.7.16 | `SweetGPU` + `SweetAccelerator`（IOAcceleratorES、`sweetmtl=2`）→ `SweetMetal2`（metal2vulkan + Turnip）+ 内核内 A650 2D blitter（CP_BLIT）；声称 A650 实测 670 MHz、Metal 合成器工作。 | 说明同代 A650 + 16.7.16 的 SweetMetal2 路线可跨设备；其 2D blitter/显示缩放不是我们的必需路径（我们无 MDP），仅作参考。 |
| **aTechGeekDev/ios-apollo**（另有 YurumeeMi/ios-apollo） | 小米 10T apollo，SM8250，**A650**，iOS 16.7.16 | 2026-10-30 README：Mesa OpenGL ES 3.2 freedreno + CA bridge 完成 75%，整 UI（含 blur/material）可画，25–55 fps；Turnip 在该 A650 通过测试，**Metal/Turnip 当时仍在做**；`sweetgpu=22 sweetgpukeep=1 sweetgpulevel=6`。 | 与我们和 HakiOS-apollo 同 SoC；证明 A650 GL ES/CA 桥先能跑，是 **G6 失败时的 GL 备选**；也说明其 Metal 进度晚于 ios-umi。 |
| **HakiOS-apollo**（工作区参考树 `/root/work/hakios-apollo`） | 小米 10T apollo，SM8250，**A650**；HMDM？iOS 16.5 体系 | `apollo_adreno.c`（3651 行）+ `apollo_gpu.cpp`（1621 行）+ ApolloGPU；README 推荐 GL=1/EAGL(Mesa freedreno) 路径，**未提供已工作的 Metal**。 | A650 硬件数字的第二来源，但被 ios-umi 的 A650 Metal 全套先例盖过；只做交叉核对，不并线移植两套 KMD。 |
| **HakiOS main / `oosexgang/hakios-xnu-kernel`** | POCO X5 Pro 5G，SM7325，**A642L**（不是 A635），iOS 16.5，xnu-8796.121.2 | `hakios-metal`（直接 PM4、AIR→NIR→ir3）与 `metal2vulkan` 两条路都工作；默认仍 `gpu=1`、GL/Mesa；文档记录了 IOAcceleratorES 插件发现与 Metal 调试细节。 | 纠正 M7 的芯片/系统事实；iOS 16 ABI 证据；不适合作为 A650 驱动基线。 |
| **UniXNU sheng / alioth / j716f 等** | SM8550（A740）/ SM8250-AC（A650） | UniXNU 文档称 Metal → **AdrenoMetal**（MTLDevice 前端）→ **metal2vulkan** → **Turnip** → Darwin KMD；alioth 文档记录 `GPUROW24 METAL ok`、`PIPA_GPU_ACCELERATOR`；j716f 报告 A650 Metal 实跑（247 pipelines、140 render passes、76 submits、82 IRQs、0 CP/SMMU fault 等）。 | 证明部件链本身；其内核/UEFI 底座不是我们的 ios-sweet，不能直接套。ios-umi/ios-pipa 的 SweetMetal2 是这条链在 ios-sweet 上的落地。 |
| 反例/边界 | `C4i-0825/hakios-xiaomi-psyche`（A650） | web 检索称其 hakios-metal `metal=1` 会卡死，稳定选择是 OpenGL ES。 | 不要押注 HakiOS-metal/A650；验证性差。 |
| 其他（低相关） | `18178786617/UniXNU-nio`（Moto Edge S，SM8250-AC）、`UniXNU-pipa`、`xVanTuring/UniXNU-pipa`、`ios-sweet-camellia`（MT6833 假 GPU 服务） | 均为不同底座或不同 GPU；camellia 文档的“先 publish IOAcceleratorES + 假 MetalPluginName”对我们只证明 G0 方向，不能证明 A650。 | 仅作检索线索。 |

> 外部来源只是公开声明；本机唯一可直接审阅的是 `/root/gpu-ref/ios-umi` 的补丁/文档和 `/root/work/hakios-apollo`。真机验证归 G0–G6。

### 1.3 HakiOS core 与 apollo 到底做到哪一步（看代码/文档后的核实）

- **HakiOS main（core）**：`hakios-metal` 插件 + `hakios-metal/` 的 A6xx 寄存器表/PM4/AIR→NIR→ir3 编译器 + `drivers/gpu/hakios.gpu.cpp` 是真实可工作路径；另有 metal2vulkan 路径。历史资料里记录过刷屏/滑动帧率、helper 脚本 `tools/ca-metallib.py`（把 QuartzCore 的 shader 模块合出 CA 要的 `default.metallib`）等。它证明“IOAcceleratorES → MetalPluginName/MetalPluginClassName → bundle → MTLDevice 子类”在 iOS 16 上成立，但芯片是 A642L，不属于 A650 先例。
- **HakiOS-apollo**：仅到“A650 内核 bring-up + GL=1/EAGL”的层次；未见可用的 Metal 路径（apollo README/笔记推荐 EAGL）。它的 `apollo_adreno.c`、`apollo_gpu.cpp` 仍覆盖 GCC/GPUCC/GMU/SMMU/CP 等硬件步骤，可对照读。
- **UniXNU（sheng）**：在 Adreno 740 上把同样思路（AdrenoMetal + metal2vulkan + Turnip + Adreno KMD）端到端跑通，并文档化。其 A650 变体（alioth/j716f）也声称 Metal 工作，但都是 UniXNU 自己的启动/内核体系。
- **结论**：本项目不应“从 HakiOS core 再发明一套”。最强参考是 **ios-umi**（A650 + iOS 16.7.16 + 完整补丁/文档/后续修复）；HakiOS-apollo 只用于硬件常量交叉核对；HakiOS main 用于 iOS16 插件 ABI 解释。

### 1.4 对 M7 的逐条更正（`notes/M7-gpu-plan.md`）

| M7 的说法 | 调研后的事实 | 影响 |
|---|---|---|
| HakiOS main 做的是 iOS 26/27，我们是 16.7，私有 ABI 不同 | HakiOS main 是 iOS 16.5（POCO X5 Pro 5G，A642L，xnu-8796.121.2）；iOS 26/27 是别的分支/UniXNU。**ios-umi 在 iOS 16.7.16 上已让 CA 走 Metal**，ios-pipa 在 iPadOS 16.7.16 同样。 | CA 认 `MetalPluginName` 的最大未知已消除；仍要在我们板/我们的 root 上实测。 |
| A650 = 0x06000500 | A650 是 **0x06050002**（PDRM00 DT `qcom,chipid=0x6050002`；Linux 同）。M7 数字写错。 | 驱动里的 chip ID/寄存器表按 0x06050002。 |
| “G0 假插件”：给 framebuffer 加只会打印的插件看 CA 是否加载 | 已有现成基线补丁 `0087`：只要**空 `IOAcceleratorES`**即可去掉 30 s 等待，不需要假 MTLDevice；真正的插件是 SweetMetal2，G6 才接。**我方 `w3/xnu` 里完全没有 IOAcceleratorES**，需要补 24 行。 | G0 从 3–5 天“最大未知探针”变成 0.5–1 天确定性小改。 |
| G2“编译器”：移植 AIR→NIR 前端 + 交叉编译 Mesa ir3 | 不用。ios-umi/ios-pipa/UniXNU 都是复用 **metal2vulkan + Turnip**；不写内核编译器。 | 省掉 2–3 周；改为用户态构建 SweetMetal2。 |
| G3“按 iOS 16.7 Metal 私有 ABI 自写 MTLDevice 壳” | 复用 SweetMetal2 用户态实现 + ios-sweet 的 `MetalPluginName/ClassName` 属性块；我们只写内核 KMD/桥接，不造 MTLDevice。 | 主要工作变成移植已有代码与构建。 |
| 总计 6–12 周（不含触控，风险 G0/G3 最高） | 有 ios-umi 全套可抄时：内核 2.5–4 周，用户态联调 2–4 周；现实 6–9 周。最高风险变为 **PDRM00 硬件差异/挂机** 与 **用户态构建**。 | 可以立项，但先做 G0/G1 分阶段止损。 |
| firmware 只需 `a650_sqe.fw`、`a650_gmu.bin` | 还需 `a650_zap.*`（mdt/elf 给签名，b02 给 zap 运行镜像，b00/b01 为分段）；7 个文件已全部在 `research/fw-pdrm00/gpu`，sha256 见 §2.2。 | 通过 ADT `/sweet-gpufw` 送入，不走 `/fw`。 |

---

## 2. 精确文件清单、固件与依赖

### 2.1 我方基线与移植策略

我方 `w3/xnu` 是 ios-sweet 的 PDRM00 补丁树，当前补丁到 **0187**；GPU 相关代码**完全缺席**：

- 不存在：`bsd/dev/sweet_adreno.c`、`iokit/Kernel/arm/SweetAdreno.cpp`、`iokit/Kernel/arm/SweetGPUABI.h`、`bsd/dev/sweet_files.c`。
- 已有可复用基线：`iokit/Kernel/arm/SweetFramebuffer.cpp` **776 行**（头注释明确：CPU renderer、1080×2400 a8r8g8b8、CPU 拷贝 SwapEnd、60 Hz timer）、`SweetSurface.cpp` **902 行**、`SweetSurface.h` **71 行**、`bsd/dev/sweet_rpmh.c` **428 行**、`bsd/dev/sweet_sample.c` **88 行**、`bsd/dev/sweet_ufs.c`（含 `sweet_*_init` 调用链；在 663–668 行附近）。
- 我方在 `sweet_ufs.c`/`sweet_rpmh.c` 中**没有** ios-umi 的 `sweet_board_is_umi()` 一类板级谓词；GPU 补丁不能只改名字，要把 donor 的板级分支改为 PDRM00 常量或无条件执行。
- **不能直接 `git am` 0188+ 或套用 ios-umi 编号**：ios-umi 的 `0186`/`0187` 是 GPU 的 gmem/macrotile 修复，我方的 `0186`/`0187` 是 Wi-Fi/Apple80211；其 0160–0200 基于与我方不同的 `SweetFramebuffer.cpp` 基线。策略：
  1. 保留我方已有 0180–0187（Wi-Fi 等）不动；
  2. 以 `/root/gpu-ref/ios-umi` 为 donor，逐组把 GPU 文件与 `SweetFramebuffer/SweetSurface` hunk 手工并进我方树，适配后作为**新补丁 0188 起**（名字带 PDRM00 标识）追加；
  3. 先只追加 G0 的 0087 等价物；其余按 §3 的 gate 一组组加，不一次合入 4,700 行后才发现基线不合；
  4. **不要**为了 GPU 把整个 `w3` rebase 到 ios-umi 基线（会丢掉 0180–0187 的 Wi-Fi/按键/Apple80211 修复，且与当前 Wi-Fi 验证冲突）。

### 2.2 固件：路径、大小、sha256、用途

全部已在本地，来自 TWRP 拉取的 vendor 固件；路径 `hackios-pdrm00/research/fw-pdrm00/gpu/`（`tools/pull-fw-twrp.ps1`，pull log 95–145 行，2026-12-26 21:16 从 `/tmp/pull-vendor/firmware/` 拷出）：

| 文件 | 字节 | SHA-256 | 用途 / gate |
|---|---:|---|---|
| `a650_gmu.bin` | 41,548 | `df79fa8482fcc7587bb239b9c9e2b24bce4729893b990fe3f82b30da8175b01c` | GMU 固件；G2c 步骤 13/14 装入并启动（0164） |
| `a650_sqe.fw` | 31,488 | `2a6a0a8390434de2f27df2ec9d6fa7a30a31b32aa4e799aa75c809167c228a3f` | CP 的 SQE 微码；G3 步骤 18 只读映射、步骤 20 版本 0x093（0166） |
| `a650_zap.b00` | 148 | `ec9b9d5a67456384809624b14a00d15d36297e5f2e75728504cd872bc95e0947` | zap 镜像分段（mdt 引用；全部入 ADT 最省事） |
| `a650_zap.b01` | 6,712 | `88bad65906fa3d0abdd4b1ec69b60cf0233543ecd98ddc1a9197dd7c1236502c` | zap 镜像分段 |
| `a650_zap.b02` | 1,676 | `a415e5452fa8f597670a6e51010e97bfabca7d20fbce8044caed64d9d5873113` | **zap 运行镜像**；G3 步骤 19 写入 `ZAP_MEMORY`（0166） |
| `a650_zap.elf` | 13,964 | `c2792e4ff1b6b1cc6250980dd2505f51e07dc44f5c50fe132ebb1c1bf756cd9d` | zap 签名的 ELF 头/哈希段；G2c 步骤 12（0163） |
| `a650_zap.mdt` | 6,860 | `839cf41d5c5d3380bbf8bfc965fc8bd06ddf353e3745588ac4a91955f591b2e9` | zap 签名头（MDT）；G2c 步骤 12 |

- **送入方式**：ios-umi 的 `sa_firmware()` 从 **ADT 节点 `/sweet-gpufw`** 读取固件原始属性；`ref-tools/mkadt.py`（ios-umi 版本，约 230–238 行起）把 `research/gpu-fw/<board>/` 下所有 `a650_*` 写成该节点。**不是** `sweet_*` 的 `/fw` 路径，和 apollo 的 `hakios_image_file("fw",…)` 不是一回事。不要把固件放到 root 的 `/fw` 期望生效。
- **7 个文件合计 92,396 B**；ADT payload 增约 90 KB，相对当前 27 MB 的 kernel payload 可忽略；`mkadt.py` 需做对应扩展（当前我们的 `ref-tools/mkadt.py` 没有 `--gmu-fw/--sqe-fw/--zap-*` 选项）。
- 待核实：mkadt 具体需要几个 zap 文件（全部带上最安全）；ADT 长度/对齐由 `mkpayload.py` 支持情况确认。

### 2.3 内核侧需要移植/合并的文件（最终行数按 ios-umi 至 0313 的加减法统计）

| 文件 | 最终规模 | 来源/补丁（行数变化） | 作用 | 许可 | 依赖 / 移植要点 |
|---|---:|---|---|---|---|
| `bsd/dev/sweet_adreno.c` | **4,719 行**（0160–0313 净 5,067−348） | 0160 新建 334 行；0161 251、0162 263、0163 108、0164 514、0165 337、0166 418、0167 21、0168 204、0169 260、0170 21、0171 58、0173 249、0175 172、0176 30、0177 144、0178 26、0179 0、…、0239–0251、0282 515、0311–0313 | A650 KMD/23 步 bring-up、GMU/CP、BO/IB/fence、NativeAdreno 提交、窗口/内存上限、挂机诊断 | XNU 树内补丁 → **APSL 2.0** | 需 `sweet_rpmh`/RPMh BCM、`SweetSurface`/`SweetFramebuffer`、`pe_fiq`/`exception`（0239）、`pmap.c`（0176）；PDRM00 的 `ZAP_MEMORY`、RPMh 电平、板级谓词必须改（见 §2.5） |
| `iokit/Kernel/arm/SweetAdreno.cpp` | **1,204 行**（1,250−46，共 22 补丁） | 0173 新建 352 行；0175 409；0176–0187、0195–0200、0239–0251、0282 等 | IOKit `SweetAdreno` user client：selector/ABI v1/v2、16 IB 提交、BO 导入/映射、等待围栏/时间戳；0175 设 `MetalPluginName=SweetMetal2`/`MetalPluginClassName=SweetMTL2Device`/`IOGLBundleName`/`model` | **APSL 2.0** | 依赖 `SweetGPUABI.h`、`SweetFramebuffer`/`SweetSurface`、`pmap`；与用户态 `NativeAdrenoABI.h` 必须版本匹配 |
| `iokit/Kernel/arm/SweetGPUABI.h` | **167 行** | 0175 新建 | 内核/用户态 NativeAdreno ABI 定义（非 ioctl，IOKit external methods） | **APSL 2.0**（donor 树）；`phone/NativeAdrenoABI.h` 标注 MIT（源 UniXNU） | 用户态 Turnip 要按同一 ABI；与 `phone/NativeAdrenoABI.h` 对拍 |
| `iokit/Kernel/arm/SweetFramebuffer.cpp` | 我方 **776**；donor 0168–0310 增 **+1,753/−53**（25 补丁），另有 0087 +24、0176… | 0087 空 IOAcceleratorES；0168 2D fill +84；0170 GPU hold/workloop +95/−14；0173/0175 属性；0177/0178/0180–0183 呈现/pixel 诊断；0240/0244/0246/0282/0283/0296/0305/0308/0310 VSync/缩放/呈现 | 发布 `IOAcceleratorES`；GPU hold 显示；GPU 画帧/呈现/诊断 | **APSL 2.0** | 我方基线差异最大，不能盲套；按门逐个并 hunk，先 0087，再到 0168/0170 |
| `iokit/Kernel/arm/SweetSurface.cpp` | 我方 **902**；donor 增 **+273/−10**（9 补丁，0177–0305） | 0177 +15；0178 +4/−1；0185 +27/−2；0245 +97；0299 +11/−1；0300 +7；0302 +40/−2；0303 +51/−4；0305 +21 | IOSurface 客户清理/僵尸/平面 bpr/child/使用计数/bounce | **APSL 2.0** | 与 GPU BO 共用的 IOSurface；先并 0185/0245/0305 等必需的 |
| `iokit/Kernel/arm/SweetSurface.h` | 我方 **71**；donor +5/−2 | 0245、0302 | 内部接口 | APSL 2.0 | 随 `SweetSurface.cpp` |
| `bsd/dev/sweet_rpmh.c` | 我方 **428**；donor +6/−2 | 0311 | 允许 `MC0`/`SH0`/`ACV` BCM vote（0311 放宽原仅 QUP0 限制）；`sweet_rpmh_bcm_vote()` | APSL 2.0 | 仅 G5/G6 需要；PDRM00 若走 0311，要核对我们 tree 的实现与板级限制 |
| `bsd/dev/sweet_sample.c` | 我方 **88**；donor 0239 +19/−2、0248 +2 | 0239 fence IRQ 测试/自检；0248 调核数 | 0239 的 GPU fence 测试例 | APSL 2.0 | 不是核心；0248（big cores）可不要 |
| `osfmk/kern/exception.c`、`osfmk/arm64/sleh.c`、`pexpert/arm/pe_fiq.c`、`pexpert/pexpert/arm/protos.h`、`pexpert/pexpert/arm64/SWEET.h` | 0239 +101 exception；最终 exception 约 +160；pe_fiq 62 行新增；sleh +3/−1；protos +2；SWEET.h +4 | 0239-umi-gpu-fence-irq | FIQ/异常路径，供 GPU fence IRQ（0239） | APSL 2.0 | G5/G6 的硬风险点：我们树的 FIQ/Irq 基线与 donor 差异待核；没有它只能轮询 fence，Metal 性能/稳定性差 |
| `osfmk/arm/pmap/pmap.c` | +4/−1 | 0176 | Metal bring-up 的 pmap 修正 | APSL 2.0 | G6 前处理 |
| `bsd/dev/sweet_ufs.c` | +2 | 0160 | 在 `sweet_*_init` 链调用 `sweet_adreno_init()`（我方可接在 663–668 行附近） | APSL 2.0 | G1 起要挂上；`sweetgpu=0` 时立即返回 |
| `bsd/conf/files` | +2 条（0160、0172） | sweet_adreno.c、sweet_files.c | 编译清单 | — | 记得 0173 加 iokit 条目 |
| `iokit/conf/files.arm64` | +1 | 0173 | SweetAdreno.cpp | — | — |
| `bsd/vfs/vfs_syscalls.c`、`bsd/dev/sweet_usb.c`、`iokit/Kernel/arm/SweetFramebuffer.cpp`（2 行） | 0172 +32 等 | 0172/0173 | 仅 SweetFiles 文件服务器用 | — | **不属 GPU 必需**，除非要用它的 `PUT/GET` 向运行中的 root 注入 SweetMetal2 |
| `bsd/dev/sweet_files.c` | **458 行**（350 新建 +37 等） | 0172 新建 350；0298 等 | `SweetFiles` 文件服务器（PUT/GET），供把用户态包送入运行 root | **APSL 2.0**（XNU 树内） | 可选；不是 Metal 必需。若我们的 root 注入走 HFS VM/root 镜像，可完全跳过 |
| `bsd/dev/sweet_ufs.c` 外的 0160 文件等 | — | 0160 +2、0172 +1 | 仅编译/挂接 | — | — |

说明：`SweetFramebuffer.cpp` 的 4 个 gate（0087、0168/0170、0173/0175、0239 之后）拆开并；`sweet_adreno.c` 本身虽 4,719 行，但按 G1–G5 分批合入时每批 200–800 行，且可先只合 0160–0165 的 1,700 行左右跑只读/GMU 阶段，**不要一次搬完**。

### 2.4 用户态侧要构建/安装的东西

ios-umi 仓库**不含** SweetMetal2 的完整源码树/二进制，只含桥接补丁与说明（`phone/metal2/README.md` 等）；需要外部构建（macOS/Xcode + cargo）。清单：

| 项 | 来源/版本 | 说明 |
|---|---|---|
| `SweetMetal2.bundle`（含 `SweetMetal2` 二进制和 `libvulkan_freedreno.dylib` 等） | 由 metal2vulkan + Turnip + ios-apollo bridge 补丁构建 | 安装到 root 的 `/System/Library/Extensions/SweetMetal2.bundle/`；CA 经 `MetalPluginName=SweetMetal2` 加载。具体 bundle 布局以 ios-umi/ios-pipa 构建产物为准（**待核实**：是否有可直接复用的预编译包；ios-umi 不在 git 里的 “compiled artifacts” 是否提供下载）。 |
| metal2vulkan bridge 补丁 | `phone/metal2/`：0001–0016、0100–0102 来自 **aTechGeekDev/ios-apollo**（同 A650+Turnip），0100 与我们逐字节同；应用到 `steelbrain/metal2vulkan @ 720ef1ce`；`bridge-alias-writes.diff` 改 `NativeMetalObjects.rs`（`padded_reads = AliasWrites`, `refuse_rebinds = true`） | 上游 metal2vulkan 许可为 **GPL-2.0-or-later OR LGPL-3.0-or-later**（以仓库为准）；静态链接进 bundle 时注意分发义务；内部验证不传播则问题小。 |
| Turnip（Mesa freedreno Vulkan）补丁 | `phone/turnip/` 4 个补丁（含 `0001-darwin-process-wide-iova-heap.patch` 等） | Mesa 许可 **MIT**；构建目标是 iOS arm64（`aarch64-apple-ios` / arm64e），需交叉编译工具链；与内核 `SweetGPUABI.h` 的 ABI 版本一致。 |
| 构建链 | cargo **1.98** + `--target aarch64-apple-ios`；`xcrun -sdk iphoneos clang++ -target arm64-apple-ios16.0` 链接 SweetMetal2；m2v-bridge 源树；Xcode iOS SDK | **只能在 macOS/GitHub macOS runner 上构建**；WSL 里无法完成。CI 现有 kernel 构建链不够，需要新增/借用用户态 job。若没有 macOS 权限，G6 会卡住——这是止损点。 |
| 用户态测试/诊断工具 | `phone/NativeAdrenoABI.h`（167 行，MIT，源 UniXNU，与内核 `SweetGPUABI.h` 对拍）；`phone/sweet-gpu-test.c`（472 行）；`phone/com.sweet.gputest.plist` | 可先在 root 跑 Vulkan/turnip 自测，再让 CA 上；`NativeAdrenoABI.h` 的 ABI 是 Turnip darwin backend 的 `tu_knl_darwin.cc` 所需。 |
| 部署 | 用户态文件写入 root 镜像（我们的 HFS VM 流程）；内核启动参数 `sweetaccel=1`、`sweetmtl=2`、`sweetgpu=22`、`sweetgpukeep=1` 等 | 与既有 root30/root 镜像流程分开准备，先别覆盖正在用于 Wi-Fi 的镜像。具体放到当前 root 还是新 root，**待用户态包确认后定**。 |

### 2.5 PDRM00 与 umi 的已知差异（移植时必改/必核）

| 项 | ios-umi（参考） | PDRM00（from DT/我方文件；待真机核） | 处理 |
|---|---|---|---|
| SoC/GPU | SM8250，A650 `0x06050002` | SM8250（kona），A650 `0x06050002`（DT `qcom,chipid=0x6050002`） | 寄存器表同源；chip 事实按 A650 复核 |
| GPU/GMU/GPUCC/SMMU 基址 | 0x3d00000 / 0x3d6a000 / 0x3d90000 / 0x3da0000 | DT 同（gmu 0x3d6a000，gpucc 0x3d90000，kgsl-smmu@3da0000） | 可复用；仍有板级分支要改 |
| `pil_gpu_region`（zap 加载地） | 0x8681a000，0x2000 | **0x8e21a000，0x2000**（DT `qcom,pil-gpu-region`） | `ZAP_MEMORY`/0166 的 0x8681a000 必须改（G3） |
| 安全域 `pas-id` | PAS_GPU 13 | DT `qcom,kgsl-hyp` `qcom,pas-id=0x0d` = 13 | 相同；仍以 TZ 支持位（step 11）为准 |
| GMU/核心 IOMMU 对 | GMU 5/0x400；核心 0/0x401（0167 修复） | DT 同时有 **`gmu_kernel` 5/0x400** 与 `gmu_user` 4/0x400；`gfx3d_user` 0/0x401 等 | hypervisor 只认 DT 的原生 (stream,mask) 对：GMU 用 **5/0x400**，不要用 4；核心用 0/0x401；0167 的修复从一开始就要带上 |
| 速度表 | `gpu-opp-table_v2` speed bin 0：305@64、400@128、441.6@144、490@192、525@224、587@256、670@320（0313 的 `speeds[]` 实际漏了 441.6/144，注意） | `qcom,gpu-pwrlevels` speed-bin 0 有 **8 档：905、670、587、525、490、441.6、400、305 MHz**（bin1 顶 670），905 只在 bin0；RPMh 电平号待查（905 可能是 384 之类） | 不要照抄 umi `speeds[]`。G1 读 fuse + RPMh 电平：确认本机 speed bin、905 对应的 `gfx.lvl`/level 是否在 RPMh 表中；未验证前只投 305@64/400@128/490@192/670@320 等已知档，**不要把 905 档当已知写入** |
| fuse 位置 | qfprom 的 speed-bin 单元 | DT `gpu_speed_bin@19b`（`0x78419b`，qfprom@780000 reg 0x784000）；另有 `gpu_lm_efuse@5c8` | donor 若硬编码 0x78419b 则一致；若读 DT/多路 fuse，核对 umi 取值 |
| 板级判定 | `sweet_board_is_umi()` 贯穿初始化/BCM 限制 | 我方没有该谓词（088 行 sample 里无 board fn） | 直接让 `sweet_adreno_init()` 对 PDRM00 无条件（或新增 `sweet_board_is_pdrm00`）；0311 的 `sweet_rpmh_bcm_vote` 限制按我方实现重写 |
| 面板/扫描 | umi 1080×2340 级（其 framebuffer 基线） | **1080×2400**，我方 `SweetFramebuffer.cpp` CPU 拷贝路径；行字节按 4 B/px 推算 4320（真机以打印为准） | 2D fill 的 pitch 需 64 B 倍数：4320 不是，两行并一 band 为 8640（135×64），与 donor 的 `rows_per` 逻辑一致但要实测；不搬 MDP/direct scanout（0091，PDRM00 无 MDP） |
| 呈现 | umi 有 SweetFramebuffer 自己的呈现/VSync | 我方是 CPU 拷贝 60 Hz + SweetFramebuffer 基线 | 0168/0170/0240/0244/0282 等与 Framebuffer 的 hunk 需手工合并；G4 之前不要动呈现路径 |

---

## 3. 最小可验证探针序列（G0–G6）

总原则：每个 gate 单独一次 RAM-boot（`fastboot boot` + TWRP，**不刷写**）；一次只加一组补丁/一个 `sweetgpu` 上限；串口/pstore 每条日志以 `SWEET GPU:`、`SWEET ADRENO:`、`SWEET FB:` 为判据；只读步骤前有 `sa_announce` 和默认 2200 ms 的 `sweetgpupause`（给持久日志落盘）；不做超范围写入。如果挂机，走既有 9008/强制重启救援链并保留日志文件。

| Gate | 目的 | 最小补丁 | 关键 boot 参数 | 通过判据（串口） | 失败/回退 |
|---|---|---|---|---|---|
| **G0** | 空 `IOAcceleratorES` 出现；CA 不再等 30 s；验证我方基线缺口 | 0087 的 24 行移植进 `SweetFramebuffer.cpp`（先不加插件属性） | 正常启动 + `sweetaccel=1`（默认 1 按 donor，但首次显式传；回归则 `sweetaccel=0`） | `SWEET FB: empty IOAcceleratorES published (no 30 s wait in CAMetalContextCreate)`；桌面/触控/声音正常；backboardd 启动时间比基线缩短约 30 s（若本机原本无等待，记录实测，不强求） | 编译错 → 不合并/`sweetaccel=0`；若 CA 异常（空服务不应影响），`sweetaccel=0` 回基线；G0 不是 GPU 门槛，失败可跳过 |
| **G1** | 只读 PDRM00 时钟/电源轨/fuse/GCC 现状 | 0160 + PDRM00 板级适配 + `sweet_adreno_init` 挂接；先不搬 0161+ | `sweetgpu=3`、`sweetgpupause=2200`（可 `sweetgpukeep` 不设） | 串口依次有步骤 1–3：`SWEET GPU: 1: RPMh has "gfx.lvl" at …; levels: …`（同样 `cx.lvl`?/`mx.lvl`；实际名以打印为准）、`SWEET GPU: 2: speed bin <N>`、步骤 3 的 GPUCC 现状；无静默复位/挂机。请抄下：速度档、RPMh 电平表、`gcc_gpu_cfg_ahb` 状态 | 读取即复位/`not a layout` → 检查 GCC/GPUCC 地址与 RPMh 节点来自 PDRM00 DT，不要继续；保持 `sweetgpu=0`；GCC/时钟偏移以 Linux `gcc-sm8250.c`/`gpucc-sm8250.c` 对照。若 `gcc_gpu_cfg_ahb is off`，这不是失败——G2 的步骤 4 才开 |
| **G2a** | CX 上电、GMU/寄存器总线时钟 200 MHz、GMU 首次读 | +0161（+0160） | `sweetgpu=6` | `SWEET GPU: 4: CX is on`；步骤 5 时钟设置日志；步骤 6 的 GMU 寄存器读数；无 `CX does not come on`/`gmu_clk_src does not take` | CX 不开 → 查 PDRM00 的 CX GDSC/`cx.lvl` 与时钟 index；`sweetgpu=3` 回退；GX 未通电，默认会按 `sa_undo` 还原已写；若挂机用 RAM-boot |
| **G2b** | RPMh 通道、SMMU 布局、GMU 内存自检、TZ 支持位 | +0162 | `sweetgpu=11` | 步骤 7–11：`SMMU: … stream match registers, … contexts, … pages …`；`SWEET GPU: 10: the GMU's memory TAKES WHAT IS WRITTEN`；步骤 11 `"supported": … GPU <yes>`（期望 GPU 支持=1） | `SMMU REFUSED …`：只允许 DT 原生对，GMU 用 5/0x400；`GMU memory` 不通过：查 GMU context/SMR 映射；TZ 说 GPU 不支持 → 停，不试核心 |
| **G2c** | zap 签名过 TZ、GMU 固件装入并启动 | +0163、0164（+0160–0162） | `sweetgpu=15`（需 ADT `/sweet-gpufw` 全 7 文件） | 步骤 12：`SWEET GPU: 12: a650_zap.mdt: 6860 bytes from the ADT`（以及 ELF 头/哈希段）且 `TRUSTZONE ACCEPTS THE ZAP SHADER'S SIGNATURE FROM THIS KERNEL`；步骤 13/14：`a650_gmu.bin: 41548 bytes from the ADT`、`THE GMU'S FIRMWARE IS LOADED; versions …`；步骤 15 启动无 wake/错误 | TZ 拒签名 → 检查 ADT 节点/文件名与长度、PAS=13；`TrustZone does not take it` 或固件版本不对 → 停（不可绕过 zap）；GMU 无响应 → 保持 `sweetgpukeep=0` 让其自动还原，重启再试；不进一步碰核心 |
| **G2d** | HFI 消息队列、perf table、3D core 上电 | +0165 | `sweetgpu=17`、`sweetgpukeep=1`（核心上电后不能撤回，需继续后续 gate 或重启） | `SWEET GPU: 16: THE GMU'S MESSAGE QUEUES ARE UP`；`GMU accepts … perf table`（信息名以日志为准）；步骤 17 `the speed wanted: 305 MHz`、`THE 3D CORE HAS POWER AND ANSWERS`；无 `GMU does not grant the 3D core`/`gx_gdscr shows no power` | 不授予 → 检查 perf table/RPMh 电平/speed 档（默认 1=305）；`gx_gdscr` 无电 → GDSC；若挂机，下次 RAM-boot 会重置；**不要**在 G2d 成功前设置 `sweetgpukeep=1` 跑别的步骤（GX 有电时 CX 不能撤） |
| **G3** | 核心 SMMU/SQE/zap 加载、CP 启动、CP_ME_INIT、退出 secure mode、写已知字 | +0166、0167、0171（+0160–0165；0168=22 需先有 framebuffer hold 补丁） | `sweetgpu=21`、`sweetgpukeep=1`（且确已跟 G2d 同 boot） | 步骤 18：`a650_sqe.fw version 0x093`、核心 page table/SMMU ctx0 0/0x401 成功；步骤 19：`TRUSTZONE HAS AUTHENTICATED AND STARTED THE ZAP SHADER`；步骤 20：CP 启动/`CP_ME_INIT` 过后 `command processor: fault 0`；步骤 21：`the scratch page reads 0x600dc0de: …`（期望一致）；无 CP/TLB 错误 | SMMU 拒核心 → 用 0167 的 0/0x401（不是 0/0x400）；zap 加载失败 → `ZAP_MEMORY` 必须是 PDRM00 的 0x8e21a000（不是 0x8681a000）+ `a650_zap.b02` 1676 B；CP fault → 核 0171 的 CP protect 39 项与 SQE 版本，退回 `sweetgpu=17/20` |
| **G4** | 用 A650 2D 引擎把自己的面板画成 RGB；证明“GPU 写我们的 framebuffer” | 0168、0170（+0160–0167/0171 已有） | `sweetgpu=22`、`sweetgpuhold=10000`（默认 10 s）；`sweetgpukeep=1`；串口/pstore 可达 | `framebuffer 1080x2400, rows of 4320 bytes … 2D engine sees 1080x1200, rows of 8640 bytes`（实际数字以打印为准）；`row … pixels … want` 匹配；`A PICTURE DRAWN BY THE GPU IS ON THE PANEL: red, green, blue from the top`；把面板拍下/看 RGB 三色带；hold 后 `SWEET FB: the GPU's picture has been shown; frames again` 恢复 | 行宽/行数不对 → 改 `rows_per`/stride 适配（4320→8640 的组合仅已验证于 donor 逻辑）；显示黑屏/花屏 → 先 `sweetgpu=0`/`sweetgpuhold=0` 回 CPU；若面板 hold 卡住，`sweetgpuhold` 减小或重启；**这是第一个值得当成可用成果停下的点**（单帧/清屏 GPU 已证明） |
| **G5** | BO/IB/fence、2D 填色收尾、fence IRQ、`SweetAdreno` 服务发布 | 0169、0173、0174、0239（及需要时 0240–0243/0282）；可选 0172 SweetFiles | `sweetgpu=23`、`sweetgpukeep=1`；`sweet_mtl=0` 先不动 CA | `submitted … as fence …`；`fence word … SIGNALLED`；`AN INDIRECT BUFFER RAN AND SIGNALLED ITS FENCE: magenta, yellow, cyan from the top`；`SWEET ADRENO: GPU service published (SweetAdreno; opens …)`；0239 后 `interrupts` 计数上升、FIQ/exception 不崩 | 只有轮询 fence 成功、IRQ/FIQ 失败 → 可以不继续 G6（Metal 需要高效 fence）；IRQ 补丁在我们的 FIQ 基线合不上 → 止损在 G4/G5，不要硬改异常入口；user client 打不开 → 看 `boot-arg sweetgpu >= 21` 与 `sweetgpukeep` |
| **G6** | 安装 `SweetMetal2.bundle`；CA/Metal 看见 Turnip A650；桌面改走 Metal | 0175、0176、0177–0200、0244–0251、0282、0311–0313 中所需部分 + 用户态包；`sweetmtl=2` | `sweetgpu=22` 或 `23`、`sweetgpukeep=1`、`sweetmtl=2`、`sweetaccel=1`；speed 先 `sweetgpuspeed=1`（305），稳定后再 4/5/6（525/587/670，PDRM00 905 待验证） | `SWEET FB: the accelerator points Metal at SweetMetal2 (sweetmtl=2)`；`SWEET ADRENO: v2 client (Turnip ABI): window …`；backboardd 的 Metal device `Turnip Adreno (TM) 650`；CA 图形/动效走 Metal（注意旧 `default.metallib` 报错不应再出现于这条路）；桌面、触控、音频正常 ≥10 分钟；连续启动/多 App 无挂机 | 任何 CA 崩/黑屏/挂机 → `sweetmtl=0`（回 CPU）或 `sweetgpu=0`；若用户态构建/预编译包无解 → **停止在 G5**；若 G6 不稳，备选是 aTechGeekDev/ios-apollo 的 GL ES 3.2 + CA bridge（同 A650 已跑），但那也是另一套用户态工作，不自动更省 |

**测试注意**

- 真机窗口：先用 `sweetgpu=3` 这种只读探针熟悉串口/pstore 节奏；每次只加一个 gate；不要 `sweetgpukeep=1` 后中途放弃（GX 已上电时 CX 不能撤回；挂机只能重启）。
- 日志持久化：`sweetgpupause` 的 2200 ms 是给 `ufslogsecs` 写盘的，不要把 `sweetgpupause` 设 0 做早期步骤；若串口噪声大，查 `osfmk/console/serial_console.c` 现有开关，不要在 G1 改 console。
- 不要默认 `sweetgpu=22`：正常启动保持 `sweetgpu` 缺省 0，只有手动探针 boot 才带 GPU 参数；`sweetgpukeep`/`sweetgpuhold` 同理。
- 探针通过判据以**打印出的数字**为准（速度档、levels、STR/contexts、pixel 值、fence 值）；本文中未实测的 PDRM00 数字均标“待核实”，不得在后续笔记里当作既成事实。

---

## 4. 工作量、风险、止损与优先级

### 4.1 粗略工作量（专注工作日；有 ios-umi 参考、无意外挂机）

| 阶段 | 内容 | 估算 |
|---|---|---:|
| G0 | 0087 移植 + 一次 `sweetaccel=1` 启动验证 | 0.5–1 天 |
| G1 | 0160 移植 + PDRM00 板级/DT 适配 + `sweetgpu=3` 只读存档 | 2–4 天 |
| G2 | 0161–0165（约 1,700 行）、ADT/mkadt 固件、GMU 启动 + 3D core 上电 | 5–8 天 |
| G3 | 0166/0167/0171、ZAP_MEMORY/SMR 适配、CP/CP_ME_INIT/secure mode | 3–5 天 |
| G4 | 0168/0170 + 我方 Framebuffer 呈现/workloop 合并、2D 填色 | 2–4 天 |
| G5 | 0169、0173/0174、0239 fence IRQ/FIQ（风险项）、0239–0251 必要修复 | 4–6 天 |
| G6 | 0175–0200、0282、0311–0313 收尾 + SweetMetal2 构建/安装 + CA 联调、稳定性 | 8–15 天（可能被 macOS/用户态构建拖长） |
| **合计** | G0–G5 内核 | **约 2.5–4 周** |
| **合计** | 到 CA Metal 桌面 | **约 6–9 周**（现实预算；不含 Wi-Fi/其他并行） |

若只能利用零碎窗口、手机常被 Wi-Fi 测试占用，或 PDRM00 挂机需要多次恢复/定位，按 **1.5–2 倍** 估。

### 4.2 风险登记（按影响/概率排序）

1. **硬件访问导致静默复位或挂机**（高影响）：donor 明确说“hypervisor 不允许的访问可能无话复位”；我们板的内存/时钟/fuse 与 umi 不同。缓解：G1 只读先行、`sweetgpupause` 落盘、一次一 gate、RAM-boot、保留 9008；**Wi-Fi 测试窗口不要混跑**。
2. **PDRM00 差异（高）**：`ZAP_MEMORY`（0x8e21a000）、905 MHz 档/RPMh level、GMU 的 gmu_kernel vs gmu_user、板级谓词、面板 2D pitch。缓解：§2.5 表逐项改；未实测的 905 档不投；从默认 305 MHz 开始逐步 525/587/670。
3. **基线分叉/补丁合并（中高）**：我方 Framebuffer 776 行 vs donor 基线；0186/0187 撞号；0168/0170 等呈现 hunk 可能要重写；如果为省事 rebase 整个树，会丢 Wi-Fi/按键修复。缓解：只追加 0188+，按门合，先 G0/G1 验证合并方式。
4. **用户态构建（中高，外部依赖）**：SweetMetal2 需 macOS + Xcode + cargo 1.98 + Mesa 交叉编译；仓库无完整包；是否有预编译包/上游构建可行**待核实**。缓解：G5 前就去确认/准备 macOS runner；若不通，项目止损在 G5（2D/fence 自测）而不是硬啃。
5. **fence IRQ/FIQ 基线（中高）**：0239 涉及 `sleh.c`/`exception.c`/`pe_fiq.c`，我们树可能无同等基线；没有 IRQ 时 CA Metal 只能轮询 fence，性能和稳定性受损。缓解：G5 单独验 FIQ；合不上则停在 G4/G5。
6. **许可/分发（中）**：`SweetMetal2` 静态链 metal2vulkan（GPL/LGPL）与 Turnip（MIT）；如果只自用问题小，若要给用户分发需确认 GPL/LGPL 义务与对应源码提供；内核补丁 APSL 2.0；ios-apollo bridge 补丁的许可证未见明文（待核实）。
7. **收益有限（中）**：A650 + iOS16 在 25–55 fps（ios-apollo GL 路径实测）、ios-umi 也有 Safari 地址栏 glitch 等已知瑕疵；Metal 成功不等于 60/120 fps。桌面已经可用，GPU 只是体验提升/让依赖 Metal 的 App 能开。
8. **驱动 ABI 版本漂移（中）**：`SweetGPUABI.h` 必须与 Turnip 的 `NativeAdrenoABI.h` 同版本（0175/0176 后有多次修复）；自行改内核字段时要同步重编用户态。

### 4.3 哪个阶段值得停（止损建议）

- **G0**：永远值得做，0.5–1 天；即使 GPU 项目取消也不亏（去 30 s 等待 + 验证基线）。
- **G1 失败**：如果 `sweetgpu=3` 无法稳定读出 RPMh/fuse（多次复位、错地址），停；不要靠猜 offsets 继续碰 GMU。CPU 桌面是合格回退。
- **G2 停点**：TZ 不支持 GPU 或拒 zap 签名、GMU 固件起不来 → 停（不可绕过安全域）。如果 GMU/3D core 上电（G2d）成功，已证明 PDRM00 的 GPU 电源/时钟/固件链，止损价值高；但仅到此没有用户可见收益。
- **G3 停点**：CP 无法执行或 CP_ME_INIT 一直 fault → 停，不要接着写 2D/用户态；能执行 `CP_MEM_WRITE 0x600dc0de` 是最硬的里程碑。
- **G4 停点（推荐的最低“可用成果”）**：GPU 能在屏幕上画出 RGB 三色带 + 同步恢复桌面；这证明 KMD 2D 通路，即使没有 Metal 也值得记录。如果接下来没有真机/Metal 用户态窗口，就停在这里。
- **G5 停点**：BO/IB/fence 轮询/IRQ 不稳或 `SweetAdreno` user client 未通 → 停，不要跳去做 G6；G6 没有可靠的提交/围栏会直接死机。
- **G6 停点**：如果 2–3 周内 CA Metal 仍崩/黑屏/挂机，或用户态构建不可得，回退 `sweetmtl=0`/CPU；可评估 GL ES 路线（ios-apollo）作为“有 GPU 合成器”的降级，但那是另一项工程，不自动优于等待 Metal。

### 4.4 与当前 Wi-Fi/其它工作的冲突与优先级

- **现状**：`notes/next-session.md`：0187 CI 成功；m7c9 镜像已就绪、等 TWRP 窗口验证 WPA2 join；Wi-Fi join 仍是当前主路径。GPU 尚未开始，无代码冲突。
- **冲突面**：同一台手机窗口、同一 boot image/CI 流水线、同一串口/pstore 缓冲。GPU 早期探针有静默复位/挂机风险；若和 Wi-Fi 试验混在同一 boot/同一日志窗口，会把 Wi-Fi 证据冲掉或误判。**不共用 boot**：GPU gate boot 带 `sweetgpu=…`；Wi-Fi boot 不带 GPU 参数；日志分文件/分时间戳。
- **代码层面**：GPU 补丁从 0188 起追加，编号不与我方 0180–0187 冲突；新文件独立编译；但每次都重打整条补丁链会让 CI 更长，Wi-Fi CI 期间不要把半成品 GPU 补丁合进主链。建议 GPU 工作留在独立分支/独立 worktree，先不合入。
- **优先级建议**：**先完成 Wi-Fi join 验证与稳定化 → 再启动 GPU**。今天/本阶段可做的不碰手机项：写 G0/G1 移植设计、准备 PDRM00 常量/ADT 草案、确认 SweetMetal2 构建可能性；手机空窗只做 G0（无 GPU 硬件访问）或 G1 只读（若用户/主代理明确给窗口）。不要在 Wi-Fi 仍挂着未验证 patch 时先占机做 GPU G2+ 上电探针。
- **与触控/显示维护**：G4 的 `sweetgpuhold` 会临时接管面板显示（10 s hold + 固定画面），不要在有别人做显示/触控实验的 boot 里同时用；改 `SweetFramebuffer.cpp` 的补丁可能影响现有 CPU 呈现，务必回归桌面/触控/关机屏行为。

---

## 5. 结论：如果只做一件事，先做什么

**先做 G0：把 ios-umi 基线的 0087（24 行空 `IOAcceleratorES`）移植进我们的 `SweetFramebuffer.cpp`，显式 `sweetaccel=1` 做一次 RAM-boot 验证。**  
理由：我方树中不存在 `IOAcceleratorES`，CA 的 Metal 探测会白等 30 s；G0 零 GPU 硬件访问、半天可交付、不影响 Wi-Fi，即使后续决定不继续 GPU 也能留下净收益（去等待 + 建立“CA/Metal 会来找加速器”的观测能力）。

但明确边界：**G0 只是去掉等待，不产生 GPU 加速，也不开启 Metal 插件**。如果“只做一件事”指投入一周资源，则不要停在 G0：第一周做 **G1（`sweetgpu=3` 只读存档，再到 `=6` CX/GMU 上电）**，确认 PDRM00 的 RPMh/fuse/时钟/GMU 路径；这是全部 23 步及后续 Metal 的真正 go/no-go，也是投入产出最高的“先验证硬件事实”步骤。之后按 G2 → G3 → G4 → G5 → G6 逐门推进，遇止损点即停。

---

## 6. 待核实清单（下一轮应优先确认）

1. PDRM00 speed-bin 实际值（fuse）与 RPMh `gfx.lvl` 电平表，尤其 **905 MHz 对应 level**；umi 的 `speeds[]` 未含该档；0313 数组还漏了 441.6@144。
2. PDRM00 的 `gmu_kernel`/`gmu_user` DT 细胞与 donor 的 `sweet_board_is_umi()` 分支具体怎样改；`ZAP_MEMORY`（0x8e21a000）和 `pil_gpu_region` 在 0166 中是否只有一处硬编码。
3. 我方 `SweetFramebuffer.cpp` 与 ios-umi 基线差多少（实际合并冲突量）；0168/0170 的 workloop 补丁如何落到我方 60 Hz timer/CPU 拷贝结构；我方现在是否已经实际承受 30 s 等待（G0 前量一次 backboardd 时间戳）。
4. SweetMetal2 是否可获取**预编译包**（ios-umi/ios-pipa 的 release/通知/OEM 构建产物）以及 bundle 确切目录内容；本地能否取得 macOS/Xcode/cargo 1.98 的构建窗口；bridge 补丁的许可证声明。
5. 0239 的 fence IRQ/FIQ 改动能否落在我们树的 `sleh.c`/`exception.c`/`pe_fiq.c` 上（先读我们这三处代码；风险最高）；如果不行，G5 的“轮询 fence”能否让 Turnip 自测通过。
6. 0160 的 `sweet_adreno_init` 挂接点（我方 `sweet_ufs.c:663–668` 一带）与 `sweetgpu` 默认值、与其他 boot-arg 的抢先；当前 `research/fw-pdrm00` 的 7 文件与 donor `mkadt` 所需文件名逐一对齐。
7. 我方 `SweetFramebuffer.cpp` 的 1080×2400 行字节实测是否 4320（按 4 B/px 推算），2D 引擎 pitch 64 B 合并（8640）能否照 donor 逻辑直接工作。
8. 如果 G6 走 GL 备选（ios-apollo），其 CA bridge/GL 用户态构建成本与许可是否可接受；本周不做，仅留作止损备选。

---

## 7. 来源与本地证据

- 本地只读参考（clone 用 ghproxy；`/root/gpu-ref/ios-umi`，depth 1，HEAD `9a040610`，2026-11-19）：`xnu/patches/0087-*.patch`、`0160–0200-*.patch`、`0239–0251`、`0282`、`0311–0313`；`docs/GPU-HANDOFF.md`；`phone/metal2/README.md`；`phone/NativeAdrenoABI.h`；`phone/sweet-gpu-test.c`；`LICENSE`（MIT + Scope：XNU patches APSL 2.0、Turnip/Mesa MIT）。
- 本地：`hackios-pdrm00/notes/M7-gpu-plan.md`、`notes/next-session.md`、`xnu/patches/`（我方到 0187）；`w3/xnu` 中 `SweetFramebuffer.cpp` 776 行与头注释、`SweetSurface.cpp` 902 行、`SweetSurface.h` 71、`sweet_rpmh.c` 428、`sweet_sample.c` 88、`sweet_ufs.c` init 链；`research/fw-pdrm00/gpu/*`（7 文件 sha256 见 §2.2）；`research/apollo-gpu`（HakiOS-apollo 参考固件）；`/root/work/hakios-apollo`（`apollo_adreno.c` 3651、`apollo_gpu.cpp` 1621）；PDRM00 DT（dfsi/dtc 读出的 gpu/gpucc/gmu/smmu/kgsl-hyp/opp 节点，临时提取，未入库）。
- 外部（只作线索，未在 PDRM00 复现）：[qcom-toolbox/ios-umi](https://github.com/qcom-toolbox/ios-umi)；[JNP101/ios-pipa](https://github.com/JNP101/ios-pipa)；[aTechGeekDev/ios-apollo](https://github.com/aTechGeekDev/ios-apollo)；[YurumeeMi/ios-apollo](https://github.com/YurumeeMi/ios-apollo)；[oosexgang/hakios-xnu-kernel](https://github.com/oosexgang/hakios-xnu-kernel)；[UniXNU/UniXNU](https://github.com/UniXNU/UniXNU)；[UniXNU/AdrenoMetal](https://github.com/UniXNU/AdrenoMetal)；UniXNU 设备文档（alioth / j716f / sheng 等）：[unixnu.com/devices/alioth](https://unixnu.com/devices/alioth)、[unixnu.com/zh/devices/alioth-taishang1024](https://unixnu.com/zh/devices/alioth-taishang1024)；[18178786617/UniXNU-nio](https://github.com/18178786617/UniXNU-nio)；[C4i-0825/hakios-xiaomi-psyche](https://github.com/C4i-0825/hakios-xiaomi-psyche)。
- 备注：调研期间在默认工作区 `.tmp/` 写的临时 WSL 脚本不属于项目文件，收尾时删除；本文是唯一写入项目的文件。
