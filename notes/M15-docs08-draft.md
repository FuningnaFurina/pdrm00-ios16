# 08 交付清单与刷机流程

> 文档版本：**v0.9 草稿（数据截至 2026-12-30 19:10）** —— 待最终实测后定稿；定版前请先看 §12 的替换清单。
> 适用设备：OPPO Reno5 Pro+ 5G（PDRM00，SM8250 / kona），已解锁 bootloader、recovery 分区已为 TWRP 的测试机。
> 当前候选组合：root 镜像 `ios16-root30.img` + 内核镜像 `m2-m7c10.img`（**当前候选，待实测**）。
> 已验证回退：`m2-m7c8.img`（root30 上实测）；root 回退：`ios16-root29.img`。
> 先读：§1.2 当前状态、§7 关于 9008 的真实状态、§10 绝对不要做的事。
>
> **红线**：只用 `fastboot boot` 临时引导内核；**绝不 `fastboot flash` 任何分区**；不写 boot / system / super；root 镜像只经 TWRP 下的 `tools\flash-resume.py` 写入 `/dev/block/sda11`（userdata）；PMIC 默认只读（唯一例外见 §10）。本文所有“待实测 / 未验证”均不得在定版时被悄悄改成“已验证”。

## 1. 概述与当前状态

### 1.1 这是什么

本交付把一套可启动的 iOS 16.7 根文件系统（HakiOS / XNU 移植，HFS+ 根 + 补丁后的系统 + 已注入的 App / 容器 / HAL）写入 PDRM00 的 userdata（`/dev/block/sda11`），再用一个**内存加载的内核 shim**（`m2-*.img`）引导。它是一台可触控、可放音、可录音的实验性设备，**不是完整 iPhone，也不能当日常主力机**。

使用方式的两条基本事实：

- **root 镜像是“盘”**：写入一次后长期使用；重刷 root 会把 userdata 恢复为镜像的初始状态（现有数据丢失）；日常换内核不需要、也不应该重刷 root。
- **每次重启都要重新引导内核**：`fastboot boot` 只把 shim 载入内存，重启即失效；开机后不会自动回到 iOS，需要按 §5 从 TWRP / fastboot 重新 `fastboot boot`。默认启动链、recovery（TWRP）和其余分区不被本流程修改。

本流程**不负责**解锁 bootloader、安装或更新 TWRP。开始前请确认设备已经解锁且 recovery 当前就是 TWRP（见 §3.1）；不满足就先停下。

### 1.2 当前状态一览（截至 2026-12-30 19:10）

| 项目 | 当前状态 |
|---|---|
| root 镜像 `ios16-root30.img` | ✅ 已刷入并核对设备 md5（12-29 16:52:57）；root30 上 m7c3–m7c8 多轮启动与操作已实测。**root30 上 VoiceMemos 连续录音 ≥2 分钟尚待复测**。 |
| 最终内核候选 `m2-m7c10.img`（k65，含 0187 + 0188） | ⚠️ **当前候选，待实测**。尚未在真机上运行；其 WiFi 连接修复是否生效未知。 |
| 已验证回退内核 `m2-m7c8.img`（k63，0186） | ✅ 12-30 15:56 起在 root30 上实测：启动、触控、音频、按键、WiFi 扫描可用；WiFi 连接未成功。 |
| WiFi 扫描 / 列表 | ✅ m7c7 / m7c8 已实测（可见约 19 个 AP）。 |
| WiFi 连接（WPA2-PSK） | ⚠️ **未验证**：m7c8 点击带密码网络并输入密码后未观察到 JOIN；0187/0188 是 m7c10 中的候选修复，**待实测**。开放网络已知不支持。 |
| 蓝牙 | ❌ 未支持；`m2-m7c11.img` 是 0189 的 W1 实验（`sweetbt=5`，未实测），默认不启用、不做验收。 |
| 9008 救援 | ⚠️ **未复测、未验证**：仅在 2026-12-04 有历史成功握手/写入记录，12-05 失败后未再测；端到端整包恢复从未演练。详见 §7。 |
| 发布包 / 许可 | ⚠️ 尚未对真实镜像执行打包；许可文件、`THIRD-PARTY-NOTICES.md`、项目 LICENSE 待补（§11、§12）。 |

### 1.3 定版规则（与“待实测”的含义）

- **状态用词**：✅ 已验证 = 有实测记录且对象写明；⚠️ 待实测 / 未验证 = 候选或未测，不得当成可用功能宣传；🧪 实验 = 仅开发者尝试，默认不启用、不验收；❌ = 未实现或不支持。
- **m7c10 的门槛**：须在 root30 上通过 §9.2 的最小 smoke（冷启动、触控、亮度、扬声器、按键/电源、录音 ≥2 分钟、WiFi 扫描无回归）。**WiFi 连接结果只如实记录，不阻塞定版**：连上就写成功（附实测网络/日志），没连上就写“未成功/未验证”。若 m7c10 未通过或未实测，最终 shim 退回已验证的 `m2-m7c8.img`。
- 任何状态从“待实测 / 未验证”改为“已验证”，都必须有实际测试记录；只改文字不算。定版时要替换的字段集中在 §12。
- 本稿以 `m7c10` 为候选来写；若最终改用 `m7c8`（或以后新的 shim），须同步替换 §1、§2.2、§4、§5、§9 中的文件名与哈希。

## 2. 交付物清单与哈希

### 2.1 交付边界

| 类别 | 内容 | 公开包 | 私有交付 | 说明 |
|---|---|---|---|---|
| 文档与工具 | `docs/08`（本文）、更新后的 `README.md`、`docs/01–07`（阶段 0 历史归档）、`tools/`、`xnu` 补丁 | ✅（补齐许可后） | ✅ | **只含文档、工具、补丁、许可**；`docs/01–07` 不作为当前操作依据 |
| 最终镜像 | `ios16-root30.img`、`m2-m7c10.img`（候选） | ❌ | ✅ | 私有自用；含 Apple iOS 文件、固件与开发期数据，**不进公开包** |
| 回退 / 实验镜像 | `ios16-root29.img`、`m2-m7c8.img`、`m2-m7c7.img`、`m2-m7c3.img`；实验 `m2-m7c9.img`、`m2-m7c11.img`；`payload-*.bin` | ❌ | ✅ | 回退用；payload 是构建中间产物，刷机只需要 `m2-*.img` |
| 分区备份 | `backup-pdrm00\bk\`（18 个分区镜像，476,663,808 B） | ❌ | ✅ | 私有留档；**不是原厂整机备份，也不是 9008 救援包**（§7.3） |
| 内部记录 | `notes/`、`logs/`、`research/`、`.tmp/` | ❌ | 内部 | 含序列号、WiFi MAC、SSID、账号痕迹、录音等；脱敏前不公开 |
| 外部材料 | ColorOS 199CN01 全量包、`firehose_865_2`、OplusEdlTool、驱动 | ❌ | ❌（用户自备） | 不随包；位置线索见 §7.4 |

- 公开包是“文档 + 工具 + 补丁 + 许可”，**不含任何可刷镜像**；“下载公开包即可刷机”不成立。root / shim 镜像仅机主自用或私有交付。
- 当前仓库根**没有** `LICENSE`、`NOTICE`、`THIRD-PARTY-NOTICES.md`、`CHANGELOG`，`licenses/` 目录亦未建立；公开包在补齐许可前不能算合规发布（§11）。
- 仓库中的 `tools\round*.ps1`、`round29w*.ps1`、`round30.ps1`、`build-m7c*.ps1` 是**开发 / 历史脚本**（硬编码旧镜像与旧 md5，有的会改写工作区或启动采集），**不是用户流程**；公开包收工具 ≠ 推荐照跑。用户只使用 `tools\flash-resume.py` + `fastboot boot`（§4、§5）。

### 2.2 镜像与哈希台账（2026-12-30 19:30 只读复核）

root 镜像位于 `D:\hackios-images\`，shim 位于 `port\pdrm00\shim\`。**文件名必须精确**：只有 `ios16-root30.img`（位于 `D:\hackios-images\`），不存在 `root30.img` 之类的短名别名；不要改名后使用。MD5 十六进制比较不区分大小写；下表 root 镜像用记录中的小写、shim 用大写，均为完整 32 / 64 位。

| 角色 | 文件 | 大小（字节） | MD5 | SHA-256 | 内核 / 补丁 / 构建 | 状态 |
|---|---|---|---|---|---|---|
| **最终 root（候选默认）** | `D:\hackios-images\ios16-root30.img` | 17,179,869,184 | `dc5be57d14bf99f80c6a5fe4923cd871` | `1307b6c0a972d90176543d76fed8fadcac6e60c788b1314091e774a4dcb9fa3c` | root29 + wifid launchd 两处 plist 改动 | ✅ 已刷入并核对；root30 长录音待复测 |
| **回退 root** | `D:\hackios-images\ios16-root29.img` | 17,179,869,184 | `6768b01e13d04f995a700eb86b866593` | `1ca4220530ae048a610855afca3ff65935cb06ee651852d53d43c80e990c2289` | root25 去测试注入（clean） | ✅ 历史实测（12-27 录 2min12s）；回退用 |
| **最终 shim（当前候选，待实测）** | `port\pdrm00\shim\m2-m7c10.img` | 99,789,248 | `BA0896612E235378EEDFEAF9F2219F9A` | `B0305C65493E7DB59B79350AF63E39D4C0999DB2AE729D5F741157A61700BB36` | k65 = 0187 + 0188；CI run 52724888259 / artifact 18230153885 | ⚠️ **当前候选，待实测** |
| **已验证回退 shim** | `port\pdrm00\shim\m2-m7c8.img` | 99,789,248 | `ECF79696858A63CFA4BF3C51140C86D8` | `90846C7B467AEF8DB6E14626666C4D499F2F25B3561102E4CBDE4F081DEAB6EF` | k63 = 0186；artifact 18222715481 | ✅ 已实测（root30，12-30 15:56 起） |
| 二级回退 shim | `port\pdrm00\shim\m2-m7c7.img` | 99,789,248 | `47AB1515384544C42FCEF27B6B01B191` | `D8CB99090BF6E697F304433BFDC10242019362DD9629049EF9E13CBF0ACC7F92` | k62 = 0185；artifact 18218839873 | ✅ 历史实测（root30；音量上键、WiFi 列表） |
| 历史回退 shim（root29） | `port\pdrm00\shim\m2-m7c3.img` | 99,756,480 | `4EC3CEA5A0FDAF15539CA68F06B6BE82` | `224876874AC6C022D3F3FCBAA8FC12C777F2DFEDF7FF72263F9F1D49B406D6AD` | k58；12-29 曾在 root29 上实际启动 | ✅ 历史（仅作 root29 末选回退） |
| 实验 shim（蓝牙 W1） | `port\pdrm00\shim\m2-m7c11.img` | 100,022,720 | `1B6DE6A61DC184132F3D7A8749F691F9` | `F12EF1FB514685EFA5B999B9CE47BDDB0EFC740A41AD908B0C13CF3D53F4AA8D` | k66 = 0187 + 0188 + 0189；artifact 18234087893；cmdline 末尾多 `sweetbt=5` | 🧪 实验，未实测；不用于首次刷入 / 交付验收 |
| 历史诊断 shim | `port\pdrm00\shim\m2-m7c9.img` | 99,789,248 | `973E019F7B2BD9C52698CA203E1801BA` | `B947E313E61090F4A6DE7DDB0B7F1EB63B1DE5E067F08F850E101149E5DB8D23` | k64 = 0187（仅 JOIN 诊断日志）；artifact 18224889571 | ⚠️ 未实测；已被 m7c10 取代 |

- 对应 payload（构建中间产物，不用于刷机）：`payload-m7c10.bin` 27,065,984 B；`payload-m7c11.bin` 27,296,640 B。其余 payload 同目录可见。
- 上述大小 / MD5 / SHA-256 于 2026-12-30 19:30 前对源文件直接只读计算或核对（非发布包清单）。**发布包生成后，以 `SHA256SUMS` / `MD5SUMS` 为准**；定版时必须重新核对（§12）。
- 配对规则：root30 可配 m7c3 / m7c7 / m7c8 / m7c9 / m7c10（候选）/ m7c11（实验）；**root30 不得配 m7bt、m7bs 或更早**（m7bt 虽有 ADT 慢启动修复，但缺后续 WiFi / 按键 / 音频修复；m7bs 及更早还会回到 10–15 分钟慢启动）。root29 的配对见 §6.2。
- 任何 hash / 大小与上表不一致的文件都**不要**用于引导或写入。

### 2.3 boot-args（内嵌在 shim 里，用户无需也不能在启动时修改）

最终候选 `m2-m7c10.img` 的 boot-args（`m7c8` / `m7c9` 相同）：

```text
sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a
```

- `m2-m7c11.img` 在同一串末尾追加 `sweetbt=5`（仅此实验 shim）。
- 这些参数在构建时写入 payload；**不能通过 fastboot 或 TWRP 追加/修改**，也不要在用户侧重打 shim。需要改参数只能由维护者重新构建（不在本流程内）。
- 串口控制台靠 `sweetusb=3` 暴露为 CDC-ACM；`wifi_mac=00:03:7f:12:bb:9a` 是本机固定测试 MAC（也会出现在日志中，注意 §11.3）。

### 2.4 版本与内容边界

- **root30 = root29 + 两个 launchd / wifid plist 的改动**（去掉 `_LimitLoadToDeviceTree`，使 wifid 可加载；`/System/Library/xpc/launchd.plist` 用 launchd-wifi 版，`/System/Library/LaunchDaemons/com.apple.wifid.plist` 用去限制版）。**没有修改 wifid 二进制**；不要写成“root30 打了 wifid 二进制补丁”。
- **root29 = root25 去掉测试注入**（删 `/usr/bin/rectest`、`/usr/bin/rectest_ent` 和 `com.hakios.rectest` launchd 作业；该作业会在每次启动约 150 秒后周期性抢占 AVAudioSession，导致录音自动停止）。保留了 libvmhook、VoiceMemos、TCC.db 麦克风预授权、`/fw`（ADSP 固件）等功能依赖。
- root30 是开发 / 测试过程中形成的镜像，**不是全新干净的用户镜像**：可能保留旧录音、WiFi 偏好、应用容器、日志、TCC.db 授权记录等（未逐项清理 / 核对）。首次使用前可在 VoiceMemos 中删除旧录音；**不要**把 root30 交给第三方（§11.3）。
- **m7c10 = k65 = XNU + 0187 + 0188**：0187 在 800 条日志上限之后继续打印 set 与非常见 get（用于判断 wifid 是否发出带密码 JOIN）；0188 在 `apple80211` 的卡片能力位中补 TKIP(1) / Michael(12)，并修正 RSN elements 的前缀填充。两者针对 WPA2‑PSK 网络加入失败，**未实测**。
- **m7c11 = k66 = m7c10 + 0189**：0189 是蓝牙 W1 探针（RPMH 供电、下载 ROM、loopback、扫描广播等实验；由 `sweetbt=5` 才启用，不传即零副作用）。它不代表蓝牙可用，没有配对 / 音频功能。

### 2.5 打包与校验文件（现状）

- 维护者工具 `tools\package-release.ps1` 用于生成交付目录（含 `docs`、`tools`、`licenses`、`rescue`、`images`、`boot`、`BUILD-INFO.txt`、`SHA256SUMS`、`MD5SUMS` 等）。它只做过 DryRun / 夹具验证，**尚未对真实 16 GiB 镜像执行**；`D:\hackios-release` 目前不存在，也尚未生成最终 `SHA256SUMS` / `MD5SUMS` / `BUILD-INFO.txt`。本稿状态来自源文件直接计算，定版时必须以实际打包结果复核（§12）。
- 公开发布时，只把 `docs` / `tools` / 补丁 / `licenses` 放进公开包（目标 < 50 MB）；`images`、`boot`、`rescue`、备份、日志一律不进公开包。打包细节与待补项见 §12。
- 当前 `README.md` 仍是阶段 0 的总览，`docs/01–07` 是阶段 0 的历史归档；其中“候选 root29 + m7bt”“WiFi 未开始”“9008 曾验证 / 早期演练过 / 见 docs/02 checklist”等表述已经过时，**与本文冲突时以本文为准**（尤其 §7）。README 与历史文档的同步标注见 §12。

## 3. 环境准备

### 3.1 设备与前提

- **型号必须是 PDRM00（OPPO Reno5 Pro+ 5G，骁龙 865 / SM8250 kona）**；同系列其他型号（如天玑版）不通用。
- bootloader 已解锁，**recovery 分区当前已经是 TWRP**。本流程不安装或更新 TWRP；如果 `adb devices` 看不到 `recovery`，或你手里没有可用的 TWRP，请先停下（解锁 / 装 TWRP 不在本文范围）。
- 建议电量 ≥ 50%，刷写期间保持供电；使用可靠的数据线，优先直插电脑主板 USB 口，避免 USB Hub。
- **root 重刷会覆盖整个 userdata**，现有 iOS 里产生的数据（录音、文件、设置）会丢失；要保留就先自行导出（TWRP 下 `adb pull`，或启动后通过可用的导出方式）。`backup-pdrm00` 不包含 userdata。
- 这是一台实验性测试机：可能死机、数据可能全丢；不要在这台设备上保留唯一一份重要数据。

### 3.2 软件与路径

- Windows 10 / 11；Windows PowerShell 5.1+（本文命令在 PowerShell 5.1 语法下可用；PowerShell 7 亦可）。
- Python 3（仅标准库；`python --version` 能输出版本即可；若命令不在 PATH，可用 `py -3` 代替）。
- Android SDK Platform-Tools（`adb.exe`、`fastboot.exe`）。**`tools\flash-resume.py` 固定读取 `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe`**；请确保它们在该目录（没有就到 Google 官方 platform-tools 下载解压到该路径，或放到同一路径）。首次在新电脑上使用可能需要安装 OPPO / Google USB 驱动；9008 驱动只在 §7 场景才需要。
- 逐项确认工具存在：

```powershell
$adb  = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$fb   = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\fastboot.exe'
Test-Path -LiteralPath $adb
Test-Path -LiteralPath $fb
python --version
```

### 3.3 文件放置与初始化

以下命令以本机路径为例。仓库或镜像换位置时，请同步修改 `$Repo` / `$RootImgDir`（以及下面的 `$root` / `$shim`）；其余命令均可直接复制执行。**每开一个新的 PowerShell 窗口，先执行一遍本初始化块**。

```powershell
$Repo       = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
$RootImgDir = 'D:\hackios-images'
$adb  = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$fb   = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\fastboot.exe'
$root = Join-Path $RootImgDir 'ios16-root30.img'
$shim = Join-Path $Repo 'port\pdrm00\shim\m2-m7c10.img'
Set-Location -LiteralPath $Repo
New-Item -ItemType Directory -Force -Path logs | Out-Null
```

确认文件在位且大小正确：

```powershell
Get-Item -LiteralPath $root, $shim | Select-Object FullName, Length
```

期望：`ios16-root30.img` = `17179869184`；`m2-m7c10.img` = `99789248`。文件名或大小不符就不要继续。

### 3.4 本地只读自检（计算 MD5）

刷写前先核对本地文件（16 GiB 的 MD5 需要一些时间；这不是写入，只读）：

```powershell
$expect = @(
  @{ Label = 'root30'; Path = $root; Size = 17179869184; MD5 = 'dc5be57d14bf99f80c6a5fe4923cd871' },
  @{ Label = 'm7c10';  Path = $shim; Size = 99789248;    MD5 = 'BA0896612E235378EEDFEAF9F2219F9A' }
)
foreach ($e in $expect) {
  if (-not (Test-Path -LiteralPath $e.Path)) { throw "文件不存在: $($e.Path)" }
  $f  = Get-Item -LiteralPath $e.Path
  $m  = (Get-FileHash -LiteralPath $e.Path -Algorithm MD5).Hash
  $ok = ($f.Length -eq $e.Size) -and ($m -ieq $e.MD5)
  '{0}: size={1} md5={2} {3}' -f $e.Label, $f.Length, $m, $(if ($ok) { 'OK' } else { 'MISMATCH' })
  if (-not $ok) { throw "本地镜像校验失败：$($e.Path)" }
}
```

- 看到两行 `OK` 才继续；任何 `MISMATCH` / 文件不存在都停止，重新复制文件或向交付方核实。若最终 shim 不是 m7c10，把第二行换成 §2.2 表中对应文件的 SHA / MD5 与大小。
- 如需完整比对，可另算 SHA-256 并对照 §2.2：

```powershell
Get-FileHash -LiteralPath $root -Algorithm SHA256
Get-FileHash -LiteralPath $shim -Algorithm SHA256
```

### 3.5 占用与连接检查

- 关闭串口采集脚本、手机助手、其他 adb / fastboot 窗口、所有 `round*.ps1` 与旧的 `flash-root*.cmd`；**同一时间只允许一个工具占用 adb**。`round29w*.ps1` 等脚本会自己 boot 别的镜像 / 启动采集，绝不能与 §4 / §5 同时执行。
- 串口（CDC-ACM）的 COM 号**不固定**，以 Windows 设备管理器中实际显示为准；TWRP 的 adb 与串口互不影响；引导 shim 后 COM 口会重新枚举，**刷写期间不要跑采集**。首开串口出现 `SetCommState` err 31 或 COM 探测失败，不代表内核挂了。
- 首次使用若 `adb devices` 显示 `unauthorized` / `offline` / 空：先 `& $adb kill-server; & $adb start-server`，换线或换 USB 口重试；TWRP 下正常应显示 `<序列号> recovery`（等待 3–5 秒）。

## 4. 首次刷入：写入 root30 并引导 m7c10

适用：第一次使用本交付，或要把手机恢复到 root30 的初始状态。**如果 root30 已经刷好、只想换内核（包括试 m7c10 / 回退 m7c8），不要做本节，直接看 §5**；只换 shim 不写任何分区、数据保留。

整个过程只写一个块设备：`/dev/block/sda11`（userdata）。顺序：进 TWRP → 写 root30（约 8.5–10 分钟）→ 核对设备 md5（约 1.5–2 分钟）→ 进 fastboot → `fastboot boot m7c10` → 等 90–120 秒亮屏 → 按 §9 验收。

### 4.1 进入 TWRP 并确认 adb

1. 先执行 §3.3 的初始化块（新窗口必须）。
2. 让手机进入 TWRP：
   - 从 iOS：长按电源键呼出关机滑块并关机（若关机无响应，长按电源 10–15 秒强制重启）；黑屏后立即按住 **电源 + 音量下**，直到 TWRP 出现。
   - 当前已在 fastboot：若 `& $fb devices` 能看到设备，用 `& $fb reboot recovery` 回 TWRP（已验证）。
   - 当前已在 TWRP：直接下一步。
3. 确认 TWRP 的 adb 在线：

```powershell
& $adb devices
```

期望一行 `<序列号>  recovery`。刚进 TWRP 时 adb 可能晚几秒出现，等 3–5 秒重试一次；若为空 / `sideload`，不要继续，按 §3.5 排查（重新插线、重启 adb server、换 USB 口）。

### 4.2 写入 root 镜像（约 8.5–10 分钟，只写 sda11）

```powershell
python tools\flash-resume.py $root 0 logs\flash-root30.log
```

- 脚本会先读 `blockdev --getsize64 /dev/block/sda11` 确认分区不小于镜像，然后通过 `adb exec-in dd of=/dev/block/sda11 bs=1M seek=<n> conv=notrunc` 分块写入；**只写 `/dev/block/sda11`**，不会碰 boot / recovery / 其他分区。每 4 GiB 打一行进度；120 秒无进展会自己重置 adb、从设备已写入的 1 MiB 边界续写。
- 实测速度约 26–32 MB/s，16 GiB 约 **8.5–10 分钟**；若降到 20 MB/s，约 14 分钟。期间**不要拔线、不要关窗口、不要开串口采集或其他 adb / fastboot / round 脚本**。
- 正常结束会看到：

```text
[HH:MM:SS] DONE: 17179869184 bytes written to /dev/block/sda11
```

  没有 `DONE:` 或退出码非 0，不要继续引导。
- **脚本仍在运行时的中断**：出现 `STALL:` 或 `adb/dd ended early` 时脚本会自行重置 adb 并从设备实际位置续写，你不需要操作，只需保证 USB 没掉；耐心等它继续。
- **整个窗口被关 / 脚本退出后的续写**：先 `& $adb devices` 确认仍是 `<序列号>  recovery`。
  - 重跑同一条命令（第二个参数 `0`）会**从 0 重写**——安全但慢。
  - 若日志最后一条进度是 `device written ~X`，且你确定脚本退出后设备上没有别的写入，可以把 `X` 原样作为第二个参数续写：
    `python tools\flash-resume.py $root <X> logs\flash-root30.log`
    （脚本会向下取整到 1 MiB；**只可用日志里给出的最后那个数字**。不确定就一律用 `0`；绝不要传比日志更大的值，否则会跳过中间数据，md5 必然对不上。）
  - 脚本启动时若发现设备上已有旧 `dd`，会提示 `WARNING: a dd is already running on the device; killing it first` 并先杀掉它——这是补救行为；正常流程不应出现（先关掉其他脚本）。

### 4.3 校验设备侧 md5（约 1.5–2 分钟，只读）

```powershell
& $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"
```

期望输出（前 32 位为 MD5）：

```text
dc5be57d14bf99f80c6a5fe4923cd871  -
```

- `count=16384` 即 16384 MiB = 17,179,869,184 B，正好是 root30 的大小；该命令**只读** sda11，约 1.5–2 分钟没有输出是正常的。
- 若与本地 `dc5be57d14bf99f80c6a5fe4923cd871`（大小写无关）不一致：**不要引导**。用 `0` 从头重跑 §4.2，再重验；连续两次不一致就换 USB 线/口、核对本地文件哈希，并保留日志后停下。
- **重要**：设备 md5 只在你**刚刷完、尚未启动 iOS** 时等于表值。iOS 第一次启动后会正常向 userdata 写缓存、偏好与日志，之后设备 md5 会变化——这是正常现象，不代表镜像损坏；不要因此反复重刷，也不要用设备 md5 当作日常状态检查。

### 4.4 进入 fastboot 并临时引导 m7c10

再确认一次要引导的 shim 没有被改动：

```powershell
(Get-FileHash -LiteralPath $shim -Algorithm MD5).Hash -ieq 'BA0896612E235378EEDFEAF9F2219F9A'
```

期望 `True`。然后：

```powershell
& $adb reboot bootloader
Start-Sleep -Seconds 5
& $fb devices
& $fb boot $shim
```

- `fastboot devices` 必须出现 `<序列号>  fastboot` 才执行 `fastboot boot`。若为空：等 5–10 秒或重新插线再查；仍为空不要反复敲命令，按 §3.5 查驱动/线/口。
- 正常输出包含 `Sending 'boot.img' ... OKAY`（部分版本显示 `OK`）、`Booting OKAY` 和 `Finished. Total time: ...`。
- **`fastboot boot` 只是把 `m2-m7c10.img` 加载进内存后启动，不写 boot 分区**；绝对不要改成 `fastboot flash boot ...`。此刻不要运行 `fastboot flash` 任何子命令。
- 如果 `fastboot boot` 报错 / 设备掉线：记录错误，确认 `$shim` 路径与哈希、`fastboot devices` 仍可见，可重试一次；仍失败就长按电源 10–15 秒 → 电源+音量下进 TWRP，改走 §5 用已验证的 `m2-m7c8.img`（同样无需写盘）。

### 4.5 等待亮屏与首次操作

- 发出 `fastboot boot` 后，屏幕会先黑约 **90–120 秒**（root30 + m7c3 实测 `SWEET FB: display on` 在 boot 后约 90–100 秒；m7c8 在 12-30 15:56:16 起即可操作）。黑屏期间没有进度条是正常的，不要反复按键，最多等 3 分钟。
- 可选判断依据：接串口时看 `SWEET ...` 日志 / ring 是否有增长；没有串口就只看时间。COM 口打不开、`SetCommState` err 31 **不等于**内核死。
- 亮屏后：上滑解锁（如设了密码就输入）→ 看到桌面 → 轻点、滑动确认触控；首次启动到桌面可能比 90 秒略久，以 ≤3 分钟为准。
- **超过 3 分钟仍黑屏 / 无显示**：长按电源 10–15 秒重启；重启时按住电源+音量下进 TWRP → `adb reboot bootloader` → `fastboot boot` 回退 shim（`m2-m7c8.img`，见 §5 / §6）。**不要先重刷 root**。若回退 shim 能启动，说明 root 写入大概率没问题，问题在 m7c10，记录后按 §9 / §12 处理。
- 启动成功后，按 §9 做验收（至少完成 §9.2 的 m7c10 smoke；特别不要漏掉 **VoiceMemos 连续录音 ≥2 分钟**），并把结果记进交付记录。本次引导成功后若要重启，按 §5 重新引导。

## 5. 日常换内核（只换 shim，不写盘）

### 5.1 原理与适用

`fastboot boot` 是 RAM 临时引导：**不修改 boot 分区、不改 userdata 数据**，重启即失效；每次重启后要重新引导目标 shim。适合：试用 m7c10、回退 m7c8 / m7c7、实验 m7c11，以及回退 root 之后的引导。若 root30 尚未刷入或你主动重刷了 root，则先完成 §4 的写入部分。

### 5.2 操作步骤

1. 执行 §3.3 初始化（新窗口）。
2. 进入 TWRP：从 iOS 长按电源关机（失败则长按 10–15 秒强制重启），黑屏后按住 **电源 + 音量下** 直到 TWRP；若当前已在 TWRP，直接下一步；若已在 fastboot 且 `& $fb devices` 可见，可 `& $fb reboot recovery` 回 TWRP。
3. 确认 adb 后进 fastboot：

```powershell
& $adb devices        # 期望 <序列号>  recovery
& $adb reboot bootloader
Start-Sleep -Seconds 5
& $fb devices         # 期望 <序列号>  fastboot
```

4. 选择目标 shim（默认 m7c10；换别的就改这一行的文件名），核对哈希后引导：

```powershell
$shim = Join-Path $Repo 'port\pdrm00\shim\m2-m7c10.img'    # 回退改 m2-m7c8.img；实验改 m2-m7c11.img
(Get-FileHash -LiteralPath $shim -Algorithm MD5).Hash      # 对照下表
& $fb boot $shim
```

| 目标 | MD5 | 说明 |
|---|---|---|
| `m2-m7c10.img` | `BA0896612E235378EEDFEAF9F2219F9A` | **当前候选，待实测**；0187 + 0188，目标：WiFi 连接 |
| `m2-m7c8.img` | `ECF79696858A63CFA4BF3C51140C86D8` | 已验证回退；WiFi 扫描 / 列表可用 |
| `m2-m7c7.img` | `47AB1515384544C42FCEF27B6B01B191` | 二级回退 |
| `m2-m7c11.img` | `1B6DE6A61DC184132F3D7A8749F691F9` | 🧪 实验；cmdline 多 `sweetbt=5`（蓝牙 W1 探针），不要用于交付验收 |
| `m2-m7c9.img` | `973E019F7B2BD9C52698CA203E1801BA` | 历史诊断版，未实测，已被 m7c10 取代 |
| `m2-m7c3.img` | `4EC3CEA5A0FDAF15539CA68F06B6BE82` | root29 回退末选（**仅 root29**；不要配 root30 交付） |

5. 等待 90–120 秒亮屏，解锁后按 §9 做对应范围的最小验收（候选 m7c10 要完成 §9.2；只是回退 m7c8 时至少确认启动、触控、声音、录音 ≥2 分钟）。
6. 若还要换另一个 shim：长按电源重启 → 进 TWRP → 重复步骤 2–5。**不需要也不应该重刷 userdata。**

### 5.3 异常与回退

- 新 shim 黑屏 >3 分钟，或启动后触控 / 声音 / 录音异常：先回退到旧 shim（`m7c8`，必要时 `m7c7`；§6.1），**不必先重刷 root**。引导失败不会改动任何分区，重启即回原启动链。
- `m7c10` 若启动正常但 WiFi 连接仍失败：属于候选修复未生效，按 §9 如实记录；可以继续使用 `m7c8`（同样只能扫描）。不要把“能扫描”写成“已能连接”。
- `m7c11` 只是实验：如果出现异常或卡住，直接重启改 boot m7c8 / m7c10；不要把它作为交付候选来验收。
- 不要为了“让 iOS 一次开机后自动进入”去做 `fastboot flash boot`；那会写 boot 分区，违反红线。

## 6. 回退

### 6.1 只回退 shim（首选，不写盘）

先按 §3.3 初始化（新窗口必须）。这是绝大多数异常的第一选择：不动 root、不动数据。进入 TWRP / fastboot（从 iOS：长按电源关机或 10–15 秒强制重启，黑屏后按住电源+音量下进 TWRP），执行：

```powershell
& $adb devices                      # 期望 recovery
& $adb reboot bootloader
Start-Sleep -Seconds 5
& $fb devices                       # 期望 fastboot
$shim = Join-Path $Repo 'port\pdrm00\shim\m2-m7c8.img'
(Get-FileHash -LiteralPath $shim -Algorithm MD5).Hash -ieq 'ECF79696858A63CFA4BF3C51140C86D8'
& $fb boot $shim
```

等 90–120 秒亮屏；按 §9 的启动 / 触控 / 声音 / 录音 ≥2 分钟 / 按键 / WiFi 扫描做最小验收。`m7c8` 是 12-30 在 root30 上实测过的回退版本；如果它也有问题，改 boot `m2-m7c7.img`（MD5 `47AB1515384544C42FCEF27B6B01B191`）。仍然无需写盘。

### 6.2 回退 root 到 root29（恢复 12-27 的初始状态）

先按 §3.3 初始化（新窗口必须）。仅当换 shim 无效、确认或高度怀疑 root30 本身有问题，或你确实需要回到 root29 初始状态时使用。**重刷 root 会把 userdata 恢复为 root29 的初始内容，当前 iOS 数据丢失**；请先导出要保留的数据。一般情况只做 §6.1。

在 TWRP 下：

```powershell
& $adb devices                      # 期望 recovery
python tools\flash-resume.py D:\hackios-images\ios16-root29.img 0 logs\flash-root29.log
& $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum"
# 期望：6768b01e13d04f995a700eb86b866593  -
& $adb reboot bootloader
Start-Sleep -Seconds 5
& $fb devices
& $fb boot port\pdrm00\shim\m2-m7c8.img
```

- 写入时长、设备 md5、断点规则与 §4.2–4.3 相同（root29 的 md5 是 `6768b01e13d04f995a700eb86b866593`；只在刚刷完、未启动时匹配）。等 90–120 秒亮屏。
- 配对提示：root29 的配对表为 m7c3 / m7c4 / m7c5 / m7c6 / m7c7；**`root29 + m7c8` 没有单独实测记录**（root29 在 12-27 的 2min12s 录音实测配的是 `m7bt`；12-29 曾用 `m7c3` 在 root29 上启动）。本流程沿用“root29 + m7c8”作为最简回退，但回退后必须现场做最小验收（启动、触控、录音 ≥2 分钟、音量键、WiFi 扫描）；若 m7c8 在 root29 上异常，改 boot `m7c7` 或 `m7c3`（同谱系；m7c3 有 root29 实际启动记录）。
- **不要**回退到 root25 或更早：带 `rectest` 测试注入（会周期性抢录音）且更旧；不要用 root27 的 overlay / 旧 launchd 覆盖 root30；不要删除 root30 的 TCC.db、vmhook、`/fw`。
- 回退后记录：日期、原因、root 版本 / 设备 md5 核对结果、shim 版本、最小验收结果；并同步 §12 的最终配对信息。

### 6.3 回到 Android / ColorOS（不在本流程）

本项目不提供“一键回 ColorOS”，也没有验证整包恢复；不要为了回 Android 去 `fastboot flash` boot / system / super。`docs/02` 的路线 B 是阶段 0 的历史记录，其 9008 / 整包部分以 §7 为准。官方风格的全量包（199CN01）**不是 QFIL 单包**，缺 `super.img` 且 GPT 与设备不同，不能直接当 9008 整包刷（§7.4）。如确有回退 Android 的需要，请机主自行评估后走官方售后或专业渠道；可能清空全部数据、失去当前 TWRP / iOS 状态，本项目不为此承诺可回退。

## 7. 9008 救援（据实说明）

### 7.1 先分级：绝大多数情况不需要 9008

| 现实状态 | 处理 |
|---|---|
| 能进 TWRP（电源+音量下；或 fastboot 下 `fastboot reboot recovery`） | 用 TWRP：重刷 root（§4 / §6.2）、回退 shim（§5 / §6.1）、导出数据；**不需要 9008**。 |
| 能进 fastboot（`fastboot devices` 可见） | `fastboot boot` 回退旧 shim；或 `fastboot reboot recovery` 回 TWRP。仍不需要 9008。 |
| 以上都不行：按键无反应、电脑只出现 `Qualcomm HS-USB QDLoader 9008` | 才属于 9008 场景；但**本项目当前不能承诺 9008 可救援**（见 §7.2）。 |

- `adb reboot edl` 只在 adb 可用（例如 TWRP 下）时才能发出，它本身不是“已可进 9008”的证据；旧文档里“曾验证可进”的说法在仓库中没有执行日志支撑，本稿**不把它列为已验证入口**。

### 7.2 当前事实（截至 2026-12-30，未复测）

- **历史成功（2026-12-04）**：这台 PDRM00 曾在 9008（COM10）下用 `firehose_865_2` 完成 Sahara 握手，读取 GPT 主表 0–4，并成功写入 `boot` 与 TWRP `recovery` 两个分区；当天有两次成功会话（17:12:46、19:02:41）。这是历史记录，不是当前保证。
- **之后的失败（2026-12-05）**：3 份日志共 5 次尝试均未握手成功，原因未定位；此后没有再次进入 9008 的记录。
- **当前不可承诺**：2026-12-30 的核查没有动手机；9008 现在是否可达、当时那套电脑 / 线 / 驱动 / firehose 组合是否还能复现，均**未复测、未验证**。
- **端到端从未演练**：没有“从无法进 TWRP / fastboot 的状态恢复到可启动 iOS”的记录；没有整包恢复记录；只有一个历史单分区写入记录（boot、TWRP recovery）。
- **仓库 / 公开包没有救援包**：不包含 firehose、OplusEdlTool、驱动、rawprogram / patch XML，也没有可配成 9008 整包的完整组合；`backup-pdrm00` 只是 18 个分区镜像（§7.3）。
- **统一口径**：9008 目前是**尚未验证的最后手段**，不是“已具备的救援链”，更不是“已验证可救砖”。

### 7.3 `backup-pdrm00` 是什么、不是什么

`backup-pdrm00\bk\` 共有 18 个分区镜像，合计 476,663,808 B：`abl`、`boot`、`devinfo`、`dtbo`、`fsc`、`fsg`、`modemst1`、`modemst2`、`ocdt`、`persist`、`recovery`、`recovery-current-TWRP`、`splash`、`vbmeta`、`vbmeta_system`、`vbmeta_vendor`、`xbl`、`xbl_config`。

- 它是设备上若干分区的私有备份，**不是原厂整机备份，也不是 9008 救援包**：
  - 其中的 `boot` 是之前用于 Android 的 patched boot（`folk_patched_114254` 类），不是原厂 stock boot；
  - `recovery` 是 TWRP（与当前 recovery 中的 TWRP 相同），不是原厂 recovery；
  - 缺少 `super` / `system` / `vendor` / `product` / `odm` / `userdata` / `cache` / `metadata` / `modem` 等分区；也没有 firehose、GPT / rawprogram / patch 文件。
- 所以：不能用它“整包恢复原厂”，不能把它当 stock 刷回送修，也不能公开分发。它的合理用途只是私有留档 / 分区级恢复的参考；本项目**不提供**写回这些分区的流程，§10 的“不写 boot / system / super”红线仍然适用（即使 TWRP 能写，也不在本流程授权范围内）。

### 7.4 外部材料现在在哪里（仅位置线索；不随包，未验证能直接救砖）

| 材料 | 本机位置（2026-12-30 只读核对） | 说明 |
|---|---|---|
| `firehose_865_2`（697,280 B；SHA-256 `0d6961d07c03b07413738ba5330ab10aed678661f5fe79969867264571338f23`） | `D:\刷机\高通工具箱\bin\tool\qctool\oppo\firehose_865_2`（桌面另有一份同哈希） | 12-04 成功日志实际使用的 firehose；当前在位 |
| OplusEdlTool | `C:\Users\Elysia\Downloads\OplusEDLTool_release_v3.2026.025\OplusEdlTool.exe` | 图形 EDL 工具；未证明能在当前环境完成救援 |
| ColorOS 13 全量包 | `D:\刷机\PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`（9,795,287,180 B；SHA-256 `0405fe7b99b8a03d9e295cd3176f9642958347f7216f9088d24a6fa9564111cb`） | 含 5 个 firehose ELF、`rawprogram0–5` / `patch0–5` / GPT / 分区镜像；**缺 `super.img`**（super 被拆成分区组件），GPT 与设备不同；**不是 QFIL 单包**，不可直接把 zip 当 9008 整包刷 |
| 其他 | `D:\刷机\高通工具箱`、`D:\刷机\欧加秒解资料包` 存在；旧 `Desktop\搞机\...\extract\` 已不存在 | 材料零散，未形成可执行整包恢复流程 |

以上只是 2026-12-30 本机只读核对的位置线索，**不是交付物**，不保证未来仍在或适用于本机；公开包不包含这些文件。整包若被写入，可能清空数据、把 TWRP 换掉、改变 GPT 或丢失校准 / 解锁相关分区；本项目没有验证过“刷完整包后还能回来”。

### 7.5 如果确实要动用 9008（仅最后手段）

- 必须由**机主本人在场并明确同意**；这是最后手段，不应在“想试试”或“怕以后变砖”的心态下操作。
- 先确认真的进了 9008：Windows 设备管理器出现 `Qualcomm HS-USB QDLoader 9008 (COMx)`（COM 号会变）；TWRP 的 `adb recovery` 不是 9008。先确认电脑能完成握手、可只读识别存储 / GPT；**连只读握手都做不到时，不做任何写入**。
- 项目红线在任何情况下都适用：**不写 boot、system、super；不写 userdata；不手动写 GPT；不用带 WIPE 的 rawprogram；不盲刷 199CN01 整包；不覆盖当前可用的 TWRP。** 任何超出只读核验的操作，必须先有额外验证过的恢复方案与机主明确同意。
- 由于 12-05 的失败与之后未复测，**本文不提供可执行的 9008 刷写步骤**，也不建议用户自行照旧教程 / 旧脚本操作。如果设备已无法进入 TWRP / fastboot：先联系 OPPO 售后或专业维修；或由具备 EDL 经验的维护者按 §7.2–7.4 单独评估——可能需要清空数据，且不能保证保住数据或保住 iOS。
- 如果未来完成了只读握手复测：把日期、COM、工具 / firehose 哈希、可读范围和结果补进本节；在整包恢复真正演练之前，仍然不能写“可救砖 / 可整包恢复”。

### 7.6 对外表述红线（避免把未验证写成已验证）

| 可以说（有据） | 不能说（无据 / 夸大） |
|---|---|
| “2026-12-04 曾在 9008 用 firehose_865_2 成功握手，并写过 boot 与 TWRP recovery。” | “9008 救援已验证 / 可靠 / 可救砖。” |
| “2026-12-05 起握手失败，此后未复测；当前 9008 是否可达未知，端到端恢复从未演练。” | “包里有 9008 救援链 / 一键救砖 / 救援包。” |
| “`backup-pdrm00` 是 18 个分区的私有备份，不是原厂整包，不是 9008 救援包。” | “`backup-pdrm00` 是原厂完整备份，可以恢复原厂 / 刷回 stock。” |
| “199CN01 全量包有 firehose 和分区镜像，但缺 super.img、GPT 与设备不同，未验证整包恢复。” | “官方 199CN01 zip 可以直接 QFIL 一键刷回 / 救砖。” |
| “`adb reboot edl` 仅在 adb 可用时可发；仓库没有其执行证据。” | “`adb reboot edl` 已验证可进 9008。” |

## 8. 已知限制与未完成项

### 8.1 未实现 / 不支持（不在本次验收与承诺范围）

- **GPU 加速**：未实现，只有研究计划，无驱动。
- **相机**：未实现，只有研究计划，无驱动。
- **传感器**（旋转、自动亮度依赖的传感器等）：未实现，只有研究计划。
- **振动 / 触感**：未实现。
- **蓝牙**：未支持；没有配对、文件传输或音频（A2DP）。`m2-m7c11.img` 只做 0189 的 W1 探针实验（`sweetbt=5`，未实测、默认不启用），不代表蓝牙可用。
- **WiFi 开放网络**：不支持（当前 lx 仅 WPA2‑PSK；m7c8 日志 L6194–6197 显示开放网络 JOIN 返回 EOPNOTSUPP / ENOTSUP）。
- **WiFi 热点 / AP 模式**：未实现。
- **蜂窝 / 通话 / 短信、App Store / Apple ID 登录、iCloud 等**：未实现 / 未验证，不在本交付范围；不要将其作为可用功能。
- **充电速度 / 快充**：未验证（只验证了充电显示）；不要为此去写 PMIC。
- **9008 整包救援**：未验证（§7）。
- **重启后自动进入 iOS**：设计上不支持（`fastboot boot` 是临时引导）；每次重启需按 §5 重新引导，不要用 `fastboot flash boot` 违背红线。

### 8.2 已知限制与观察项

- `m7c10` 尚未实测（**当前候选**）；WiFi 连接（WPA2‑PSK）尚未成功过。若 m7c10 仍失败，后续可能的方向（如 TKIP 组密钥、PMF / SAE 等）尚未实现，不属于本次交付。
- `root30` 上的 VoiceMemos ≥2 分钟长录音**待复测**；已验证的是 root29（2min12s）。
- `root30` 不是全新干净镜像，可能保留旧录音 / 偏好 / 容器 / TCC 授权记录；`/fw` 来自 ColorOS 固件，仅本机自用。
- **截图（电源 + 音量上）未验证**：此前用户按的是电源 + 音量下（HID 0xea 成对送达，但不产生截图）。
- **息屏偶发失效**：历史上出现过，m7c7 之后未复现；仍需继续观察（多次息屏 / 亮屏）。
- 串口 COM 号不固定；首开 `SetCommState` err 31 可能是正常现象；串口不是启动成功的必要条件。
- iOS 内的性能、续航、发热、长时间稳定性没有系统测试，不提供承诺。
- 每次重启都要重新 `fastboot boot`，这是使用方式而非缺陷。

### 8.3 未完成 / 待实测（按优先级）

1. **m7c10 真机 smoke + WiFi 连接实测**（§9.2）——当前第一优先；通过后更新 §1 / §2.2 / §9，未通过或未测则最终 shim 回退 m7c8。
2. **root30 上 VoiceMemos 连续录音 ≥2 分钟复测**（最终组合上做）。
3. **9008 现状复测（可选、需机主在场且同意，只读优先）**——不做则保持“未复测 / 未验证”。
4. **m7c11 蓝牙 W1 实测（可选、实验）**——不影响交付；不要因此把蓝牙写成可用。
5. root30 干净性核对 / 可选 clean root31（未做；若做须全套重测 / 换哈希）。
6. 截图、充电速度、长时间稳定性（未验证；不阻塞，但不得写成已验证）。
7. 发布打包、`SHA256SUMS` / `MD5SUMS` / `BUILD-INFO.txt`、README 与历史文档同步、许可文件（§11、§12）。

## 9. 验收测试清单

### 9.1 状态表（截至 2026-12-30 19:10）

说明：✅ 只代表**已发生过的实测**并注明对象；**不代表 m7c10 上已通过**。表中“证据”引用的内部日志 / 记录不随公开包分发，公开验收记录需脱敏（§11.3）。未实现项合并列出，不逐项测试。

| 验收项 | 当前状态 | 证据 / 说明 | 最终组合复测方法（root30 + m7c10 候选） |
|---|---|---|---|
| 冷启动 → 锁屏 → 解锁 → 桌面 | ✅ 历史（root30 + m7c3–m7c8） | m7c3 首亮在 `logs/serial-root30.txt` L2886；m7c8 12-30 15:56:16 启动后用户操作 | `fastboot boot` 后计时：≤120 秒亮屏；等桌面可操作，滑动解锁 |
| 触控（点按 / 滑动 / 解锁） | ✅ | root30 上 m7c7 / m7c8 用户实测 | 滑动解锁、点开设置、滑动列表 |
| 显示 / 亮度调节 | ✅ | 0142 / 0145（亮度 / 背光补丁）；root30 上 m7c3–m7c8 会话正常显示 | 设置中拖动亮度条，观察屏幕亮度变化 |
| 串口控制台 | ✅ | `sweetusb=3`；CDC‑ACM；COM 号不固定；首开 err 31 可能 | 接串口看 `SWEET ...` 日志（非必需，不计入失败） |
| 扬声器 / 音频播放 | ✅ | 0149–0157；HakiosAudio HAL；用户实测播放正常 | 播放音乐或提示音，调音量 |
| 麦克风 + VoiceMemos 连续录音 ≥2 分钟 | ⚠️ root29 ✅ 2min12s；**root30 待复测** | 0158 内核；0159+0160+hal25；root29 用户 12-27 实测 2min12s 未停；root30 仅多 wifid plists，无单独复测 | 打开 VoiceMemos → 录音 ≥2 分钟 → 停止 → 保存 → 回放；中途不能自动停 |
| 音量上 / 下键 | ✅ | 0184 / 0185 修音量上卡键；m7c7 用户实测音量上 4 次按下/松手干净；音量下 HID 0xea 成对（L4567–4582） | 上、下各按 3–4 次，看音量 HUD，确认无卡键 |
| 电源键 / 息屏 / 亮屏 | ✅（观察中） | m7c7 用户实测电源键正常；m7c8 正常；历史偶发失效在 m7c7 后未复现 | 短按息屏再按亮屏；长按出关机滑块（不必真关机） |
| 电池百分比 | ✅ | 0140 / 0141，PM8150B fg-gen4 只读 | 状态栏 / 设置查看电量百分比 |
| 充电显示 | ✅ | 0162 / 0163；用户实测“有点延迟，电量也正常” | 插充电器等 10–60 秒，看充电标志 / 百分比变化 |
| 充电速度 / 快充 | ⚠️ 未验证 | 只验证了显示；不在承诺范围；勿写 PMIC | 不测；不要为测试写 PMIC |
| WiFi 扫描 / 列表 | ✅ | m7c7 用户看到列表；`lx: THE SCAN HEARD 19 NETWORKS`（919 ms，12 open）；m7c8 仍可扫描；wifid 11 SCAN_RESULT answered | 设置 → Wi‑Fi，出现可用网络列表；记录 AP 数量 |
| WiFi 连接（WPA2‑PSK 密码网络） | ⚠️ **当前候选，待实测** | m7c8：点带密码网络 → 输密码 → 加入，未观察到 JOIN（只抓到开放网络的 JOIN 尝试，L6194–6197）；m7c10（0187 + 0188）为候选修复，**未上机** | 点带密码网络 → 输密码 → 加入；记录是否出现 `sets 20 (JOIN)`、后续握手 / 是否获 IP；成功或失败均记录日志 |
| WiFi 开放网络 | ❌ 不支持 | lx 仅支持 WPA2‑PSK；开放网络 JOIN 被拒 EOPNOTSUPP（m7c8 L6194–6197） | 不测、不承诺 |
| WiFi 热点 / AP | ❌ 未实现 | — | 不测 |
| 蓝牙 / A2DP / 热点 / 相机 / GPU / 传感器 / 振动 / 蜂窝等 | ❌ 未实现 / 未支持 | 见 §8.1；m7c11 仅 W1 实验，未实测 | 不纳入验收 |
| 截图（电源 + 音量上） | ⚠️ 未验证 | 此前用户按的是电源 + 音量下（HID 送达但不截图） | 可选：同时按电源 + 音量上，看是否截图 |
| 回退 shim（m7c8） | ✅ m7c8 在 root30 上实测过 | 12-30 15:56 起；回退仅 `fastboot boot`，不写盘 | 若 m7c10 异常，按 §6.1 回退并做最小验收 |
| 9008 救援 | ⚠️ 未复测、未验证 | 见 §7；不以 9008 作为常规验收 | 不纳入常规验收；只读握手另计 |

### 9.2 定版前必测：m7c10 最小 smoke（root30 盘，按顺序）

在 root30 已刷好、刚通过 `fastboot boot m2-m7c10.img` 启动后执行（约 10 分钟）：

- [ ] 1. **冷启动**：`fastboot boot` 后计到亮屏 ≤120 秒；滑动解锁进入桌面。
- [ ] 2. **触控**：点按、滑动、打开设置。
- [ ] 3. **亮度**：拖动亮度条，亮度变化。
- [ ] 4. **扬声器**：播放音频正常；音量上、下各按 3–4 次，无卡键。
- [ ] 5. **电源键**：短按息屏 / 亮屏；长按出现关机滑块（不必关机）。
- [ ] 6. **录音**：VoiceMemos 连续录 ≥2 分钟 → 停止 → 保存 → 回放；中途未自动停。
- [ ] 7. **WiFi 扫描**：设置 → Wi‑Fi，出现可用网络列表（记录 AP 数）。
- [ ] 8. **WiFi 连接（只记录、不阻塞）**：点一个 WPA2‑PSK 密码网络 → 输入密码 → 加入；记录日志中是否出现 `sets 20 (JOIN)`、随后是否有握手 / 成功 / 失败及现象。**结果如实写，不得先写成成功。**
- [ ] 9. 可选：截图（电源 + 音量上）；连续息屏 / 亮屏 3 次。

判定：**1–7 无回归（相对 m7c8）且 #6 通过**，m7c10 smoke 即通过；#8 成功则按实测记录提升为“WiFi 连接已实测成功（网络、时间、证据）”，失败则写“未成功 / 未验证”，均不阻塞定版（但 #8 是 m7c10 的主要目的，需如实说明）。若 m7c10 未通过或未测，最终 shim 改为 `m2-m7c8.img`，并同步更新 §12。

记录：日期 / 时间、操作者、镜像与 MD5、串口日志文件名及关键行、每一项结果（通过 / 失败 / 未测）。这些是定版时改写 §1.2 / §9 / §12 的唯一依据。

### 9.3 回退后的最小验收

回退 root29（或只回退 shim）后至少确认：能启动到锁屏 / 桌面、触控可用、扬声器有声、VoiceMemos ≥2 分钟、音量键与电源键正常、WiFi 可扫描。若 root29 + m7c8 异常，改 boot m7c7 / m7c3 后重做同样验收。

## 10. 绝对不要做的事

1. **不要 `fastboot flash` 任何分区。** boot、recovery、system、super、vbmeta、dtbo、vendor、userdata、modem……全都不行；本流程唯一允许的 fastboot 写动作是 `fastboot boot <shim>`（仅载入内存）。也不要执行 `fastboot -w`、`fastboot erase`、`fastboot format`。
2. **不要 `fastboot boot` TWRP 镜像，也不要 `fastboot flash recovery`。** TWRP 已在 recovery 分区；回 TWRP 用 `fastboot reboot recovery`（fastboot 可见且已验证）或按键；把 TWRP 镜像交给 `fastboot boot` 不是本流程用法（历史经验会失联，只能物理重启）。
3. **不要引导配对表之外的旧 shim。** 只使用 §2.2 表里的文件：root30 可配 m7c3 / m7c7 / m7c8 / m7c9 / m7c10（候选）/ m7c11（实验）；不要 boot `m7bt`、`m7bs` 或更早（`m7bs` 及更早是 10–15 分钟慢启动；`m7bt` 虽有 ADT 修复但缺后续 WiFi / 按键 / 音频修复）。不要用 `m2-m7c9.img` 作为已验收版本；不要用 `m7c11` 做首次刷入或验收。
4. **不要用 `dd`、TWRP 刷 zip 或其他工具写 `/dev/block/sda11` 以外的块设备，也不要把 root 镜像写到别的分区。** root 只通过 TWRP 下的 `tools\flash-resume.py` 写 userdata；不要手工输入 `dd` 写盘，不要用 `fastboot flash userdata`。
5. **刷写 / `fastboot boot` 期间不要并行跑 `round*.ps1`、串口采集、手机助手或其他 adb / fastboot 程序。** 不要拔线、不要随意关窗口（脚本自己处理 STALL）。只允许一个 adb 客户端；先关掉旧脚本。
6. **不要把 `tools\round*.ps1`、`round29w*.ps1`、`round30.ps1`、`build-m7c*.ps1`、旧 `flash-root*.cmd` / `flash-root*.ps1` 当作用户流程运行。** 它们内嵌旧镜像 / 旧 md5，可能引导错误 shim、启动采集或改写工作区；用户流程只有本文的 `flash-resume.py` + `fastboot boot`。
7. **不要回退到 root25 或更早 root**（含 `rectest` 录音测试注入，会周期性抢 AVAudioSession 导致录音自动停）；不要用 root27 的 overlay / 旧 launchd 覆盖 root30；不要删除 root30 的 TCC.db、vmhook、`/fw` 等功能依赖。
8. **不要为验证充电 / 电流去写 PMIC。** PMIC 默认只读；唯一例外：经机主 2026-12-29 21:12 明确授权，0184 / 0185 及之后内核在**每次启动时对 GPIO6 的 `0x41` 寄存器（VIN）置 1，仅 1 次 / 启动、仅此寄存器**。不得新增任何 PMIC 写入，不要从用户态重复触发，也不要用 PMIC 工具做写操作。
9. **不要把 9008 / EDL 当日常工具。** 不手动写 GPT、不用带 WIPE 的 rawprogram、不盲刷 199CN01 官方 zip、不把 `backup-pdrm00` 当原厂整包刷回；没有机主在场、没有只读验证和明确同意，不做任何 9008 写操作（§7）。
10. **不要把任何镜像、固件、备份、原始日志放进公开包或交给第三方。** 包括 root30 / root29、`m2-*.img` / `payload-*.bin`、`backup-pdrm00`、`/fw`、ColorOS 包、firehose / EDL 工具、TWRP 镜像、`logs\` 原始串口 / 验收日志、`notes\`。公开包只含文档 / 工具 / 补丁 / 许可；公开验收记录必须脱敏（§11.3）。
11. **不要把未验证写成已验证。** 不写“WiFi 已能连接”“蓝牙可用”“9008 已验证 / 可救砖”“快充支持”“GPU / 相机已可用”；m7c10 实测前只能写“当前候选，待实测”；m7c11 只能写“实验，未实测”。任何“已验证”都必须有测试记录和日志证据。
12. **不要私自修改 shim 的 boot-args 或重打包镜像来“试参数”。** boot-args 是构建时写入的（§2.3），用户侧不可改；要改只能由维护者重新构建并更新哈希 / 台账，再按新候选重新验收。

## 11. 来源、许可与分发说明（占位）

> 本节为占位；最终以仓库内 `licenses/` 与 `THIRD-PARTY-NOTICES.md` 为准。**截至本稿，仓库根尚无 `LICENSE` / `NOTICE` / `THIRD-PARTY-NOTICES.md` / `CHANGELOG`，`licenses/` 目录未建立**；许可文件待补（§12）。

### 11.1 公开包 / 私有交付边界

| 内容 | 公开包（repo / 发布 zip） | 私有交付 | 备注 |
|---|---|---|---|
| `docs/08`（本文）、更新后的 `README.md`、`docs/01–07`（历史归档） | ✅（定稿后） | ✅ | `docs/01–07` 须标注“阶段 0 历史，部分被 08 / notes 取代” |
| `tools/`（支持脚本 + 归档构建 / 实验脚本） | ✅ | ✅ | `round*` / `build-m7c*` 等是开发归档，不构成用户流程 |
| XNU 补丁：`github/pdrm00-ios16/xnu/patches/`、`xnu/patches/` | ✅（附第三方声明与许可） | ✅ | 补丁许可与署名要求见 §11.2 |
| `licenses/`（APSL 2.0 / MIT / BSD‑2‑Clause‑Patent 等）与 `THIRD-PARTY-NOTICES.md` | ⏳ 待补 | ⏳ 待补 | 见 §11.2 的待补清单 |
| `ios16-root30.img`、`ios16-root29.img`、`m2-*.img`、`payload-*.bin` | ❌ | ✅ | 含 Apple iOS / XNU 衍生物、HakiOS 组件、固件与数据；保守私有 |
| `backup-pdrm00/`（18 个分区镜像、TWRP recovery） | ❌ | ✅ | 非原厂整包、非救援包；含设备唯一分区数据 |
| `logs/`、`notes/`、`research/`、`.tmp/` | ❌ | 内部 | 含序列号 / WiFi MAC / SSID / 账号痕迹 / 录音等，脱敏前不公开 |
| ColorOS 199CN01 包、`firehose_865_2`、OplusEdlTool、驱动 | ❌ | 用户自备 | 不随包；位置线索见 §7.4 |

- 公开包只含文档、工具、补丁、许可（目标大小 < 50 MB；不含任何镜像、固件、备份、TWRP、firehose、日志、`.git`、`ref-*` 大二进制）；**公开包不可用于刷机**，镜像仅自用 / 私有交付。
- 给第三方 root 镜像之前必须清理用户数据（旧录音、WiFi 偏好、TCC.db 授权记录、容器、日志）并重新验证；本稿默认**只自用 / 私有**。

### 11.2 第三方组件与来源（占位，待逐字核对上游 LICENSE / NOTICE）

1. **HakiOS（hackios-xnu-kernel）**：XNU 补丁（本仓库 `github/pdrm00-ios16/xnu/patches/*`）来自 / 衍生自 Apple XNU 与 HakiOS 驱动；APSL 2.0。`package/`（除 prelink）、scripts、iBoot 相关工具等：MIT License，Copyright (c) 2025–2026 the HakiOS authors；Bluetooth 输入源自 aTechGeekDev/ios-apollo（MIT；Leo Malik、dipa-studio，经作者许可）。
2. **UniXNU-apollo**：自有文件（board.toml、porting.toml、dts/、configs/、os-profiles/、scripts/install-os-profile.sh、package/prelink/、documentation 等）为 BSD‑2‑Clause‑Patent（Pistachio-Project contributors, 2026）；`scripts/package.sh` 与 `.github/workflows/` 来自 UniXNU（BSD‑2‑Clause‑Patent）；`patches/xnu` 0001–0002 来自 HakiOS（APSL 2.0）。
3. **Apple XNU / iOS**：仅作互操作与研究用途；公开包不包含、不再分发任何 Apple iOS 专有文件；本交付的 root 镜像是私有自用，不随公开包分发。
4. **固件 `/fw`（ADSP 等，如 adsp.mdt / b00..b18）**：取自机主自有 ColorOS 13 全量包 `PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip`；版权归 OPPO / 高通等原权利人所有；仅本机自用，不随公开包分发，不再单独分发。
5. **参考但不含代码**：UniXNU / HakiOS-apollo / sweet 等（仅在内部 notes 引用）；若后续实际复制代码或补丁，须在此逐项补充来源与许可。
6. **本项目自写脚本 / 文档**：© 2026 项目作者；未附单独许可时保留所有权利（LICENSE 待项目作者确认后补）。

**待补文件（占位清单）**：`licenses/LICENSE-APSL-2.0.txt`、`licenses/LICENSE-MIT-HakiOS.txt`、`licenses/LICENSE-BSD-2-Clause-Patent.txt`、`THIRD-PARTY-NOTICES.md`、项目自身 `LICENSE`，以及 `README` 的许可 / 不分发说明。上游许可具体条目以 `research/ref-apollo/UniXNU-apollo-main/NOTICE` 及各 LICENSE 原文逐字核对为准；当前条目来自 2026-12-30 对上游 NOTICE / LICENSE 头部的初步阅读，属于占位，不能当作已完成的合规声明。不要误把 UniXNU-apollo 的 LICENSE 当成本项目许可。

### 11.3 数据与隐私

- `root30` 可能包含：WiFi 偏好 / SSID、旧录音、应用容器、日志、TCC.db 授权记录、Apple 账号痕迹等。默认只自用 / 私有；交付前如需给第三方，先清理并重验（§8.2、§12）。
- `logs/serial-*.txt` 等原始日志含设备序列号、WiFi MAC、SSID、可能账号痕迹；公开验收记录必须脱敏，不贴原始日志。`backup-pdrm00` 含 `persist` / `ocdt` / `modemst` 等设备唯一分区数据，泄露可能影响设备身份 / 保修，不要公开上传。
- 本文件的 boot-args 含测试用 `wifi_mac=00:03:7f:12:bb:9a`；它是 shim 内嵌值的一部分，公开文档是否保留由维护者确认（§12）。

## 12. 定版前待替换项

> **本节是草稿工作区，正式发布前删除或移入内部 notes**；对外正文不应保留“草稿 / 待替换 / §12”字样，并同步删除正文中所有对 §12 的引用（文首，§1.2、§1.3、§2.2、§2.5、§4.5、§6.2、§8.3、§9.2、§11.3）。以下字段在实测 / 打包完成后必须更新；没有完成的，保留“待实测 / 未验证”的如实表述，不能默默转成“已验证”。

| # | 位置 | 当前草稿值 | 定版要改成什么 / 依据 |
|---|---|---|---|
| 1 | 文首版本 / 状态；§1.2、§8、§9 的“截至 2026-12-30 19:10” | v0.9 草稿（数据截至 2026-12-30 19:10） | 改为定稿 v1.0 + 发布日期；全文“截至”日期同步为定版日 |
| 2 | §1、§2.2、§4、§5、§9 的最终 shim | `m2-m7c10.img`（当前候选，待实测） | m7c10 通过 §9.2 smoke 后 → 改为“最终 shim，已实测（日期 / 结果）”；未通过或未实测 → 最终改 `m2-m7c8.img`，同步替换 §1.2、§2.2、§4.4 的 `$shim` / MD5、§5.2 示例与判定、§9、§12；m7c10 改标“未实测 / 诊断版” |
| 3 | §1.2、§8、§9 录音行 | root29 ✅ 2min12s；root30 **待复测** | 在 root30 + 最终 shim 上复测 ≥2 分钟后，填“已实测（时间、日志、结果）”；未复测则保留“root30 待复测、root29 已验证”，不得改写成 root30 已验证 |
| 4 | §1.2、§9 WiFi 连接行 | “当前候选，待实测”；m7c8 未发 JOIN | m7c10 实测后填：成功 → “✅ 已连接 WPA2‑PSK（SSID 脱敏、时间、JOIN / 握手 / IP、日志证据）”；失败 → “❌ 未成功（现象、日志行；0187 / 0188 未解决）”；未测 → 保留“待验证”。开放网络仍为不支持；若做后续修复（TKIP 组密钥 / PMF / SAE 等）另记 |
| 5 | §1.2、§2.2、§9 蓝牙 / m7c11 行 | 蓝牙未支持；m7c11 仅 W1 实验，未实测 | 若测了 m7c11：如实写 W1 结果与范围；**没有配对 / 音频前不得写“蓝牙可用”**。若最终 shim 不是 m7c11，保留其为实验 / 不交付；若真选 m7c11，须全量 §9 复测并更新 boot-args、哈希；不默认推荐 |
| 6 | §2.2 哈希表 | 本表数值（m7c10 MD5 `BA08…` / SHA‑256 `B030…`、root30 等） | 定版文件逐个重新 `Get-FileHash` 复核；若重建 / 换文件，大小、MD5、SHA‑256、CI run / artifact / 内核号全部同步；与发布包 `SHA256SUMS` / `MD5SUMS` 核对一致。**m7c11 未在 `package-release.ps1` 内置台账中**；若用它需加台账或 `-HashManifest`；打包 m7c11 必须显式 `-BootArgs` 带 `sweetbt=5`（默认 boot-args 不含） |
| 7 | §2.5 打包 / 校验文件状态 | 未对真实镜像打包；无 `D:\hackios-release`；无 `SHA256SUMS` / `MD5SUMS` / `BUILD-INFO.txt` | 运行 `tools\package-release.ps1` 后写实际输出目录、时间、`-VersionTag` / `-KernelVersion`；核对两个校验清单；把“未打包”改为“已打包并复核”；确认公开包确实不含镜像 / 固件 / 备份 / 日志 |
| 8 | §7.2 9008 当前事实 | 12-04 历史成功；12-05 失败；当前未复测、未验证 | 若机主在场并完成只读握手 / 回读：补日期、COM、工具与 firehose 哈希、可读范围、结果；**仅只读握手不得写成“可救砖 / 整包可恢复”**。若未做：保留现文，并确保全文无“已验证 / 演练过 / checklist”等旧表述 |
| 9 | §7.4 材料路径 / 哈希 | firehose、OplusEdlTool、199CN01 zip 的本机路径与哈希 | 定版前确认仍在位；变动则更新；继续标明“外部材料、不随包、未验证整包救援 / 未形成流程” |
| 10 | §9.1 状态与证据 | 2026-12-30 19:10 的状态表 | 按 m7c10 / root30 实测逐项改为“✅ 最终组合实测（日期）”或保留“⚠️ 未验证 / 未测”；补日志文件与关键行。未测项不得自动转 ✅ |
| 11 | §2.4、§8 root30 干净性与 root31 | root30 可能含旧数据；root31 未做 | 若做 clean root31 / 清理 root30：更新谱系、root 哈希、回退表、§12 相关并重测；未做则保留如实说明，不能称“全新干净镜像” |
| 12 | §11 许可与清单 | 占位；仓库无 LICENSE / NOTICE / licenses | 生成 `licenses/` 三份许可原文 + `THIRD-PARTY-NOTICES.md`；确定项目 `LICENSE`；核对公开 zip 不含镜像 / 固件 / 备份 / 日志；删除“待补 / 占位”字样并以逐字核对的上游许可为准 |
| 13 | 配套文档 | README 仍是阶段 0 文案；docs/01–07 未标注历史；暂无 docs/09、README.en | 更新 README 当前状态与链接；把 docs/01–07 标注为阶段 0 历史归档（9008 / 候选 / WiFi 等以本文为准）；如另建 docs/09 则同步链接；英文版为可选项。完成前不要宣称“文档全部定稿” |
| 14 | §9.2 可选项 | 截图、连续息屏 / 亮屏、WiFi 重连等 | 测了补结果；未测继续标“未验证（可选）”，不阻塞 |
| 15 | §2.3、§11.3 boot-args 里的 `wifi_mac` | `00:03:7f:12:bb:9a` 完整写入本文 | 确认公开文档是否保留测试 MAC；若脱敏，须注明“以 shim 内嵌实际值为准”，并同步检查日志脱敏 |
| 16 | 本节 §12 | 草稿工作清单 | 发布前删除本节或移入内部 notes；检查定稿正文（含文首与 §1–§11）不再出现“草稿 / 待替换 / §12” |

**定版操作顺序建议**：① 完成 m7c10 smoke / root30 长录音 → 定最终组合 → ② 更新 §1 / §2 / §9 与所有镜像名 / 哈希 → ③ 跑打包并复核 `SHA256SUMS` / `MD5SUMS` / `BUILD-INFO.txt` → ④ 补许可与 README / 历史文档标注 → ⑤ 删除本节 → ⑥ 用本文替换 `docs/08-交付清单与刷机流程.md`，并同步 `notes/next-session.md` 顶部。
