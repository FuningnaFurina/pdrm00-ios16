# M15 发布打包工具说明（tools/package-release.ps1）

> 记录时间：2026-12-30 18:55（Asia/Shanghai）。
> 状态：脚本已实现；Windows PowerShell 5.1 语法解析 0 错误；DryRun 与临时夹具端到端测试通过。
> **尚未用真实镜像执行 REAL 打包**；未触碰 `D:\hackios-images`；未 git commit。最终 root / boot shim / 内核 / boot-args / 许可文本均未冻结，见 §5–§6。

## 1. 交付物

| 文件 | 规模 | 说明 |
|---|---|---|
| `tools/package-release.ps1` | 1,316 行 / 73,585 bytes；UTF-8 **带 BOM**、LF | 发布打包脚本，PowerShell 5.1 兼容 |
| `notes/M15-package-tool-notes.md` | 本文 | 实现要点、用法、示例、待定项、定版填哈希步骤 |

**范围**：只创建了上述两个文件。没有修改 M15、docs/08、next-session、补丁或任何镜像；没有访问手机/USB/adb/fastboot；没有联网、没有 git 操作。演练产物全部在 `%TEMP%\hackios-m15-pkgtest-e790618149\`（仓库外，未删除）。

## 2. 参数

| 参数 | 必填 | 说明 |
|---|---|---|
| `-RootDir` | 是 | 源镜像目录（仓库镜像根），或**单个文本文件**路径。目录模式只按显式 allowlist 扫描；单文件模式只打包该文件（映射规则见 §3）。 |
| `-OutDir` | 是 | 最终包根目录。**必须尚不存在**；已存在即报错退出，没有 `-Force`。`-DryRun` 时允许不存在或已存在空目录。 |
| `-BootImage` | 是 | boot shim 文件路径，校验后复制到 `<OutDir>\boot\<文件名>`；文件名须在哈希台账中。 |
| `-RootImage` | 是 | root 镜像文件路径，校验后复制到 `<OutDir>\images\<文件名>`；文件名须在哈希台账中。 |
| `-VersionTag` | 是 | 版本标识，只允许 ASCII 字母/数字/`._+-`，1–64 字符，以字母或数字开头。用于 BUILD-INFO 与建议包名；不用于路径。 |
| `-KernelVersion` | 否 | 配对内核说明，写入 BUILD-INFO；省略时取台账里的 Kernel 提示（m7c10 → `k65 + 0187/0188 (CI artifact 18230153885)`）。 |
| `-BootArgs` | 否 | 写入 BUILD-INFO 的 boot-args；默认是 M15 §3.4 的 m7c8/m7c9 字符串（见下）。**不解析 shim，无法验证实际内嵌 cmdline**。 |
| `-HashManifest` | 否 | 额外/覆盖用的 `.psd1` 哈希台账（结构见 §3.3），用于登记 m7c11、root31 等新镜像而无需改脚本。 |
| `-DryRun` | 否（switch） | 只读演练：校验、扫描、哈希、打印计划 + BUILD-INFO 预览；不创建目录、不写任何文件。仍会读大镜像算哈希，可能耗时。 |

默认 `-BootArgs`：

```text
sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a
```

> 这是 **M15（17:12 快照）§3.4 的 m7c8/m7c9 值**。m7c10/m7c11 若新增参数（例如 BT 开关 `sweetbt=...`，具体值以定版 docs/08 与构建脚本为准），必须显式传 `-BootArgs`，不能依赖默认值。

## 3. 实现要点

### 3.1 严格 allowlist（不 robocopy 整个仓库）

`$script:Allowlist` 逐组列出目录、通配符与是否必选：

| 组 | 规则 | 必选 |
|---|---|---|
| 根级文档 | `README.md`、`README.en.md`、`CHANGELOG.md`、`LICENSE`、`LICENSE.md`、`LICENSE.txt`、`NOTICE`、`NOTICE.md`、`THIRD-PARTY-NOTICES.md`（仅 `-RootDir` 顶层，不递归） | 仅 `README.md` |
| 文档 | `docs/*.md`（递归）、`docs/*.txt`（递归） | `docs/*.md` |
| 许可 | `licenses/*.txt`、`licenses/*.md`（不递归） | 否 |
| 救援 | `rescue/README*.md`（不递归） | 否 |
| 镜像说明 | `images/README.md`（不递归） | 否 |
| 工具 | `tools/*.{ps1,py,sh,cmd,md,txt,c,h}`（仅顶层，不递归） | `tools/*.ps1` |
| WSL 工具 | `tools/wsl/*.{ps1,py,sh,cmd,md}`（仅顶层，不递归） | 否 |
| 参考工具 | `ref-tools/sweet-log-pull.sh`、`ref-tools/sweet-log.py` | 否 |
| 新补丁 | `xnu/patches/0*.patch`（不递归） | 是 |
| 基线补丁 | `github/pdrm00-ios16/xnu/patches/0*.patch`（不递归） | 否 |

- 任意**必选组** 0 命中即失败（防 `-RootDir` 指错/空目录）；可选组 0 命中只 `Write-Warning` 并写入 BUILD-INFO 的 “Optional allowlist groups not matched”。
- 明确**不复制**：`notes/`、`logs/`、`.tmp/`、`backup-pdrm00/`、`research/`（含 ADSP 等固件）、`ref-shim/`、`ref-docs/`、`device-report/`、`hal/`、`build/`、`.git/`、`tools/__pycache__/`、`xnu-kernel.zip`、`payload-*.bin`、`root29` 等其它镜像、TWRP/EDL/firehose、ColorOS 包、设备日志。日志默认且始终不打包；脚本不自己写日志文件（需要留档时由调用方在 OutDir 之外重定向控制台输出）。
- 当前 `github/pdrm00-ios16/xnu/patches/` 有 131 项，其中 126 个匹配 `0*.patch`；**不匹配而未收入**的 5 项：`.keep`、`0019-stage-libpthread.sh`、`0020-stage-bearssl.sh`、`0026-stage-hfs.sh`、`0109-touch-diag.diff`。如定版要求收入，需扩 allowlist（本任务未改）。
- 单文件模式：仅打包给定文件，按前缀映射相对路径（`github/pdrm00-ios16/xnu/patches/`、`xnu/patches/`、`tools/wsl/`、`tools/`、`ref-tools/`、`licenses/`、`rescue/`、`images/`、`docs/`、根级文档）；拒绝 `.git`/`__pycache__`/`logs`/`.tmp`/`backup-pdrm00`/`research`/`notes` 路径段。正式发布请用目录模式。
- 注意：allowlist 只看路径与扩展名，不审查内容。`tools/` 顶层现有大量开发/探针脚本（*.ps1/*.py 均会入选），`docs/*.txt` 若放入敏感文本也会被收；REAL 前请复核 `DryRun` 的规则计数并在打包后检查 `SHA256SUMS` 的逐文件列表（DryRun 只打印每组命中数量，不逐文件列出）。

### 3.2 哈希台账与只读校验

内置 `$script:KnownImages` 当前收录：

| 类别 | 文件名 | Size (bytes) | MD5 | SHA-256 |
|---|---|---|---|---|
| Root | `ios16-root30.img` | 17,179,869,184 (16 GiB) | `DC5BE57D14BF99F80C6A5FE4923CD871` | `1307B6C0A972D90176543D76FED8FADCAC6E60C788B1314091E774A4DCB9FA3C` |
| Root | `ios16-root29.img` | 17,179,869,184 (16 GiB) | `6768B01E13D04F995A700EB86B866593` | `1CA4220530AE048A610855AFCA3FF65935CB06EE651852D53D43C80E990C2289` |
| Boot | `m2-m7c7.img` | 99,789,248 | `47AB1515384544C42FCEF27B6B01B191` | `D8CB99090BF6E697F304433BFDC10242019362DD9629049EF9E13CBF0ACC7F92` |
| Boot | `m2-m7c8.img` | 99,789,248 | `ECF79696858A63CFA4BF3C51140C86D8` | `90846C7B467AEF8DB6E14626666C4D499F2F25B3561102E4CBDE4F081DEAB6EF` |
| Boot | `m2-m7c9.img` | 99,789,248 | `973E019F7B2BD9C52698CA203E1801BA` | `B947E313E61090F4A6DE7DDB0B7F1EB63B1DE5E067F08F850E101149E5DB8D23` |
| Boot | `m2-m7c10.img` | 99,789,248 | `BA0896612E235378EEDFEAF9F2219F9A` | `B0305C65493E7DB59B79350AF63E39D4C0999DB2AE729D5F741157A61700BB36` |

- 来源：M15 §3.3/§3.4 与 `notes/next-session.md` 的 18:16 记录；m7c10 的 SHA-256 为 2026-12-30 18:42 对 `port/pdrm00/shim/m2-m7c10.img` 只读实算，并在 18:52 DryRun 中与内置台账复核一致；MD5 亦复核一致。
- `m2-m7c11.img` **当前未构建、不在内置台账**；`m2-m7c3.img` 等其它 shim、root25/root27/其它 root 也不在内置台账。最终若使用它们，必须通过 `-HashManifest` 提供 Size/MD5/SHA256（或冻结前把实测值补进脚本内置台账）；**台账外镜像一律拒绝**，不会“只记录不校验”。
- `-HashManifest` 结构（与内置合并，同名覆盖；仅允许 `Root`/`Boot` 键，每项仅 `Size`/`MD5`/`SHA256`/`Kernel`/`Source`；Size 必须为整数，MD5 32 位 hex，SHA256 64 位 hex）：

```powershell
@{
    Root = @{
        'ios16-root30.img' = @{ Size = 17179869184; MD5 = '<32hex>'; SHA256 = '<64hex>'; Source = 'M15 §3.3 定版值' }
    }
    Boot = @{
        'm2-m7c11.img' = @{ Size = 99789248; MD5 = '<32hex>'; SHA256 = '<64hex>'; Kernel = 'k66 + 0189'; Source = 'M15 §3.4 定版值' }
    }
}
```

校验链（全只读 / 复制后复算）：

1. 写任何输出之前：`Get-Item` 取 Size → `Get-FileHash -Algorithm SHA256` → `Get-FileHash -Algorithm MD5`，三者与台账一致才继续；任何不符立即 `[FAILED]` 退出，源镜像未被修改，输出目录未创建。
2. REAL 复制：用 `Copy-Item` 逐文件复制（目标已存在会报错，不覆盖），不对源做任何写操作。
3. 复制后：对每个输出文件重算 Size/SHA-256/MD5，与期望（文本为源侧只读哈希，镜像为台账值）比对；全部通过才生成清单。
4. 清单生成后：用实际输出内容重建 SHA256SUMS/MD5SUMS，并把两个清单自身的 SHA-256/MD5 写入 BUILD-INFO 的 “8. 校验清单”。

### 3.3 输出布局与清单语义

```text
<OutDir>\
  README.md, CHANGELOG.md, LICENSE, NOTICE, ...     （根级文档，若源存在）
  docs\...  tools\...  tools\wsl\...  licenses\...  rescue\...  ref-tools\...  images\README.md
  xnu\patches\0*.patch
  github\pdrm00-ios16\xnu\patches\0*.patch
  images\<RootImage 文件名>
  boot\<BootImage 文件名>
  BUILD-INFO.txt
  SHA256SUMS
  MD5SUMS
```

- 清单格式：`<小写hex> *<相对路径>`，每行一个，LF 换行、UTF-8 无 BOM，路径用 `/`，按相对路径 ordinal 排序；兼容 `sha256sum -c` / `md5sum -c`（`*` 表示二进制模式）。
- **清单覆盖全部载荷**：allowlist 文本 + `images/<root>` + `boot/<shim>`；**不包含** `BUILD-INFO.txt`、`SHA256SUMS`、`MD5SUMS` 自身。
- BUILD-INFO 记录两个清单自身的大小/SHA-256/MD5 与条目数。BUILD-INFO 是有意留 `[TODO]`/`[占位]` 的待填元数据，因此不入清单——**定版时填写 TODO 不会使载荷清单失效，也无需重算 SHA256SUMS/MD5SUMS**；但应把填好后的 BUILD-INFO 哈希记入 M15 §3.3。
- 目录名与 M15 §6.1 的 `_staging`/zip 方案不同：本脚本直接写到全新的 `-OutDir`（见 §4）。

### 3.4 失败语义与安全

- `$ErrorActionPreference = 'Stop'`、`Set-StrictMode -Version 2.0`；入口 try/catch 统一打印 `[FAILED] ...` 并 `exit 1`。
- 所有校验（参数、VersionTag、台账、镜像只读校验、allowlist 计划、目标路径冲突）在创建 OutDir 之前完成；`-DryRun` 在打印后直接返回，不写任何文件。
- `-OutDir` 已存在（任何内容）→ REAL 报错退出，不覆盖、不删除；没有 `-Force`。`-OutDir` 位于 `-RootDir` 内只告警不阻断（建议放仓库外）。
- 不删除任何文件（脚本无 `Remove-Item`）；REAL 中途失败会保留已写入的部分输出并提示人工检查，重跑请换新目录。
- REAL 前检查 `DriveInfo.AvailableFreeSpace` ≥ 载荷大小 + 16 MiB；载荷文本逐文件读入内存（当前 ~30 MiB，单文件均小；xnu-kernel.zip/大固件不在 allowlist）。
- 不调用 fastboot/adb/USB/网络/git；不 zip；不写源目录。

## 4. 与 M15 §6.2 伪代码的差异（有意/未实现）

| M15 §6.2 草案 | 本脚本 | 说明 |
|---|---|---|
| 清单叫 `SHA256SUMS.txt` / `MD5SUMS.txt` | `SHA256SUMS` / `MD5SUMS`（无 `.txt`） | 按本次任务明确要求命名。若定版 docs/08 坚持 `.txt`，只需重命名（内容不变），或改脚本 3 处字符串后重跑。 |
| `_staging` 暂存目录再改名 | 直接写全新 `-OutDir`，已存在即失败 | 不覆盖、不删除；无需回滚改名。失败时保留部分输出供检查。 |
| zip 公开包/私有包；日志/rollback/payload 路径 | 不 zip、不分公开/私有包、不写/不收日志、无 payload/rollback 目录 | 本脚本只做“私有交付目录”（含 root/shim，BUILD-INFO 明示 PRIVATE、禁止公开分发）。公开包须剔除 `images/`、`boot/` 后另行生成清单，脚本未实现。 |
| 干净性检查 | 输出目录为新建空目录，理论上只有计划内文件与 3 个元数据；未做额外恶意文件扫描 | 输入/输出审查、许可与合规门禁仍需人工按 M15 §6.3 逐项勾选。 |
| 日志留档 | 不生成日志文件；可外部重定向控制台输出到 OutDir 之外 | 日志默认不打包；不要把日志放进 OutDir。 |

## 5. 用法

前置：Windows PowerShell 5.1（本机 5.1.26100.9818；本环境无 `pwsh`，请用 `powershell.exe`）。

```powershell
Set-Location 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
```

### 5.1 语法检查（PowerShell 5.1）

```powershell
$t = $null; $e = $null
[void][System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Get-Location) 'tools\package-release.ps1'), [ref]$t, [ref]$e)
'PS=' + $PSVersionTable.PSVersion.ToString()
'ParseErrors=' + $e.Count
$e | ForEach-Object { 'L{0}: {1}' -f $_.Extent.StartLineNumber, $_.Message }
```

注意：脚本以 **UTF-8 带 BOM** 保存，PS 5.1 才能正确读中文。本环境的 `edit`/部分工具会去掉 BOM；任何改动后请确认前三字节是 `EF BB BF`，必要时用 `[IO.File]::WriteAllBytes` 重新加回，再跑上面的解析器检查。

### 5.2 DryRun（推荐先做，不写文件）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package-release.ps1 `
    -RootDir . -OutDir "$env:TEMP\hackios-dryrun-out" `
    -BootImage .\port\pdrm00\shim\m2-m7c10.img `
    -RootImage "$env:TEMP\ios16-root-demo.img" `
    -VersionTag v1.0-demo -HashManifest "$env:TEMP\demo-hashes.psd1" -DryRun
```

- 演练用假 root（随机字节）+ demo `-HashManifest` 时，**必须让 manifest 的 Size/MD5/SHA256 匹配假文件**，否则按校验失败中止（这本身是预期行为）。
- 输出包括：模式/路径、台账来源、源镜像只读校验结果、allowlist 每组计数、缺失可选组警告、执行计划、BUILD-INFO 全文预览、SHA256SUMS/MD5SUMS 前几行预览。`OutDir` 必须不存在或为空目录。

### 5.3 REAL 打包（定版后执行；本次未执行真实镜像）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package-release.ps1 `
    -RootDir . -OutDir 'D:\hackios-release\v1.0-private' `
    -BootImage .\port\pdrm00\shim\m2-m7c11.img `
    -RootImage 'D:\hackios-images\ios16-root30.img' `
    -VersionTag v1.0 -KernelVersion 'k66 + 0189' `
    -BootArgs '<以定版 docs/08 为准的完整 boot-args>' `
    -HashManifest 'D:\hackios-release\final-hashes.psd1'
```

（上面 m7c11/root30 仅为**参数示例**，非已定版配对；最终配对见 §6 与定版 docs/08。）

- 16 GiB root 的 SHA-256+MD5 读取与复制需要数分钟；确保目标盘 ≥ 17 GiB 可用空间。要保留原始控制台输出可外部重定向，例如 `*> D:\hackios-release\logs\v1.0-package.log`（logs 目录在 OutDir 外，不打包）。
- 成功后建议在 WSL/Linux 里做清单校验（本次未实际运行 `sha256sum -c`，仅验证了格式）：

```bash
cd /mnt/d/hackios-release/v1.0-private
sha256sum -c SHA256SUMS
md5sum -c MD5SUMS
```

Windows 下也可用 `Get-FileHash` 逐行对照，或 `certutil -hashfile <file> SHA256`。

## 6. BUILD-INFO 示例

以下为演练 DryRun 的真实输出节选（`-VersionTag v1.0-dryrun`，**root 是 1 MiB 临时假镜像，哈希非真实 root30**；boot 为真实 `m2-m7c10.img` 只读值）。真实定版时 root30 为 16 GiB，见 §3.2 表格；`[TODO]`/`[占位]` 必须由主代理按定版 docs/08、docs/09 与实测证据填写/替换。演练时完整 BUILD-INFO 约 180 行，REAL 夹具中文件约 10.2 KB。

```text
================================================================================
 HakiOS PDRM00 — Release BUILD-INFO
 发布构建信息 / Release build information (M15 delivery plan §6)
================================================================================

Version tag   : v1.0-dryrun
Package label : hackios-pdrm00-v1.0-dryrun（建议目录名；实际输出目录以 -OutDir 为准）
Generated at  : 2026-12-30T18:52:36+08:00
                (UTC 2026-12-30T10:52:36Z)
Generator     : tools/package-release.ps1 (Windows PowerShell 5.1, M15 §6)
Distribution  : PRIVATE / 私有交付 — 本包含 root 镜像与 boot shim，禁止公开分发。
                公开包须剔除 images/、boot/ 后另行生成清单（本脚本未实现公开包模式）。
Source mode   : directory (-RootDir = mirror root; explicit allowlist scan)
                （绝对源路径有意不写入本文件）

--------------------------------------------------------------------------------
 1. 配对 / Pairing
--------------------------------------------------------------------------------
Root image    : images/ios16-root30.img
Boot shim     : boot/m2-m7c10.img
Kernel        : k65 + 0187/0188 (CI artifact 18230153885)
Kernel source : built-in ledger hint; confirm at final freeze and/or pass -KernelVersion to override
Boot args     : sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a
Boot args note: 调用方提供/默认 M15 §3.4（m7c8/m7c9）；脚本不解析 shim/payload，无法验证内嵌 cmdline；
                m7c11 等新 shim 如有新增参数（例如 sweetbt=5），必须用 -BootArgs 显式覆盖。
Pairing note  : root30：最终 root 候选；M15 §3.4 配对矩阵列 m7c3/m7c7/m7c8/m7c9（m7c3 首亮；m7c7 按键/电源/WiFi 扫描；m7c8 启动+19 AP+join 诊断），禁止 ≤m7bs/m7bt。m7c10/m7c11 等 M15 之后新增 shim 不在该快照内，配对与验收状态以定版 docs/08 及实测记录为准。

--------------------------------------------------------------------------------
 2. 镜像大小与哈希 / Image size and hashes
--------------------------------------------------------------------------------
 Root image / 最终 root:
   File      : images/ios16-root30.img
   Size      : 1,048,576 bytes (1.00 MiB)          # ← 演练夹具；真实 root30 为 17,179,869,184 bytes
   SHA-256   : 95C66F7B5D4F8A27200B435974C8AEFC32D34BFA357C10E3AA36FDC595C5B795   # ← 假 root 值
   MD5       : E97F1CDF054AD03B54006F5AE717A573
   Ledger    : DryRun fixture (random temp bytes; NOT the real root image)
   Source verification: PASS — size, SHA-256 and MD5 match the expected ledger (read-only)

 Boot shim / 引导 shim:
   File      : boot/m2-m7c10.img
   Size      : 99,789,248 bytes (95.17 MiB)
   SHA-256   : B0305C65493E7DB59B79350AF63E39D4C0999DB2AE729D5F741157A61700BB36
   MD5       : BA0896612E235378EEDFEAF9F2219F9A
   Ledger    : MD5：next-session 18:16 / 本次只读复核；SHA-256：2026-12-30 18:42 对 port\pdrm00\shim\m2-m7c10.img 只读实算
   Source verification: PASS — size, SHA-256 and MD5 match the expected ledger (read-only)

 3. 限制说明（骨架）    → [TODO] 设备范围 / 已支持 / 未支持未验证 / 已知缺陷残留 / 风险 / 公开私有边界 / 救援
 4. PMIC 例外说明       → 仅机主 2026-12-29 21:12 授权的 0184/0185 boot 时 GPIO6 写 0x41 一次；本版本不新增；不含充电结论
 5. 许可摘要（占位）    → APSL 2.0 / MIT / BSD-2-Clause-Patent / Apple 专有 / ColorOS 固件仅自用 / 自写部分保留权利；[占位] 待核定
 6. 包内容              → 各组命中数量、缺失可选组清单、总载荷 811 files / 132,324,934 bytes (126.19 MiB)
 7. 定版门禁            → [ ] 复选骨架（按 M15 §6.3 / docs/08 勾选）
 8. 校验清单            → SHA256SUMS / MD5SUMS 条目数与自身 SHA-256/MD5；BUILD-INFO 不在清单内
================================================================================
```

（§3–§8 上面是压缩示意，实际文件为完整逐条文本；REAL 夹具里已确认 §1–§8 全部渲染、无变量泄漏。）

## 7. 已做的验证（2026-12-30）

| 检查 | 结果 |
|---|---|
| 语法 | `powershell.exe` 5.1.26100.9818，`Parser::ParseFile` → **ParseErrors=0**（BOM 补齐后；后续每次 edit 均复验） |
| DryRun（真实仓库根 + 真实 m7c10 只读 + 1 MiB 假 root + demo manifest） | **EXIT 0**；未创建 `out-dryrun3`、未写任何文件；809 文本 / 31,487,110 B；811 载荷；SHA256SUMS/MD5SUMS 预览正常、中文文件名正常；WARNING 提示 m7c10 不在 M15 17:12 矩阵；m7c10 大小/SHA-256/MD5 与内置台账一致；退出前打印 BUILD-INFO 全文 |
| REAL 夹具（mini-root 30 文件 + 2 MiB 假 boot + 1 MiB 假 root，`mini-hashes.psd1` 覆盖台账） | **EXIT 0**；仅 17 文本 + 2 镜像进入输出，19 条清单；逐文件复制后复算通过；BUILD-INFO 10,231 B；日志/密钥/固件/zip/`.keep`/非 `0*.patch` 文件/`__pycache__` 等确认排除；路径排序为 ordinal（`CHANGELOG, LICENSE, README, boot/, docs/, github/, images/, licenses/, ref-tools/, rescue/, tools/, xnu/`） |
| 负向：root SHA256 不符 | **EXIT 1**；打印 expected/actual；明确“源镜像未被修改；已中止（未创建输出目录、未写入任何文件）”；输出目录未创建 |
| 负向：OutDir 已存在 | **EXIT 1**；前后 files 22→22、bytes 3,158,832→3,158,832 未变；提示不覆盖、不删除、请换新目录 |
| 负向：未登记镜像 `ios16-root99.img` | **EXIT 1**；提示未收录台账、拒绝无期望哈希打包 |
| 负向：空 RootDir | **EXIT 1**；列出未命中的必选组 |
| 负向：`VersionTag 'v1.0/../evil'` | **EXIT 1**；提示非法字符/格式 |
| 单文件模式 DryRun（`docs\01-可行性结论.md`，假 root） | **EXIT 0**；1 文本（5,086 B）+ 2 镜像；输出 `docs/01-可行性结论.md` 正确；未创建输出目录 |
| `sha256sum -c` / `md5sum -c` 实跑 | **未执行**（本任务未用 WSL/手机；只核对了 GNU 兼容格式） |
| 真实 16 GiB 镜像 REAL 打包 | **未执行**（按约束不打包真实镜像、不动 `D:\hackios-images`） |

测试夹具/日志都在 `%TEMP%\hackios-m15-pkgtest-e790618149\`，不属于仓库交付物；仓库内只有上述两个文件被创建/修改。

## 8. 未验证 / 待定事项与风险

1. **定版输入未冻结**：最终 root（root30 仍是候选）、boot shim（m7c11 尚未构建；m7c10 已构建）、内核（k65/k66…）、boot-args 均以定版 docs/08 与最终实测为准。脚本只是把调用方给的值如实写入 BUILD-INFO，**不判断配对是否真的通过验收**。
2. **M15 §3.4 是 17:12 快照**：只列 root30↔m7c3/m7c7/m7c8/m7c9，禁止 root30 配 ≤m7bs/m7bt；m7c10/m7c11 之后新增。脚本对 root30 + m7c10/m7c11 仅 `Write-Warning`（不阻断），对 root30 + m7b* 额外警告；对 root29/未知 root 也提示。**警告不是验收证据**——交付前必须按定版 docs/08 记录的最小平配/实测确认最终配对，并在 BUILD-INFO Pairing note 与 M15 §3.4 中留痕。如主代理希望“新 shim 未验收即硬阻断”，需再改脚本或由调用方门禁控制。
3. **默认 boot-args 可能过期**：默认值来自 m7c8/m7c9；m7c10/m7c11 若有新参数（如 `sweetbt`）必须显式 `-BootArgs`，否则 BUILD-INFO 会写错。脚本不解析 shim cmdline，无法自动发现。
4. **许可/合规材料缺失**：当前仓库根只有 `README.md`，没有 `LICENSE`、`CHANGELOG.md`、`NOTICE`、`THIRD-PARTY-NOTICES.md`、`licenses/` 目录、`README.en.md`、`rescue/`、`images/README.md`；本次未创建任何许可文件（任务范围外）。因此 BUILD-INFO §5 仍是 `[占位]` 草案，BUILD-INFO 头也写着“若缺失，本包尚未满足发布门禁”。主代理需在定版前补齐并核定，再替换 §5 与 §3 的 `[TODO]`。
5. **BUILD-INFO 是有意骨架**：含 `[TODO]`/`[占位]`；不填就交付不合规。填好后不需重算载荷清单（BUILD-INFO 不在清单内），但要把最终 BUILD-INFO 哈希记入 M15 §3.3。
6. **allowlist 只按路径/扩展名**：`tools/` 顶层大量实验脚本会随包；`docs/*.txt` 若存在会全部收入；基线补丁目录 5 个非 `0*.patch` 文件未收。DryRun 只打印每组计数不逐文件列出，REAL 后请审阅 `SHA256SUMS` 列表。
7. **真实规模未演练**：16 GiB root 的耗时/磁盘/跨盘复制、目标盘文件系统（NTFS/exFAT）、长路径、断电/写满等只有通用错误处理与空间预检（+16 MiB 余量），未实测；如目标盘剩余空间紧张请先确认。复制过程中若失败不会自动清理部分输出。
8. **哈希台账需随定版更新**：若 m7c11 等最终 shim 编好，须把实测 Size/SHA256/MD5 写入 `-HashManifest` 或脚本内置台账；同名文件若被重编，旧哈希会导致中止（这是期望行为，勿绕过）。m7c10 内置 SHA-256 只对应 12-30 18:16 的构建（18:42 实算），若之后重建须更新。M15 §3.3 中“发布包行”的哈希与镜像哈希是两层，不要混填。
9. **未在 PowerShell 7 / Linux 测试**：仅保证 PS 5.1；`#Requires -Version 5.1`。编辑脚本务必保留 UTF-8 BOM（见 §5.1），否则 PS 5.1 中文乱码并可能解析失败。
10. **清单不签名**：SHA256SUMS/MD5SUMS 只防传输损坏，不防篡改；交付渠道可信性由发布流程负责。M15 §6.1/§6.2 草案的 `.txt` 命名、staging、zip/公开包、日志/rollback 未实现（见 §4）；如需严格逐字符合定版 M15，请主代理决定是否调整脚本。

## 9. 按 M15 §3 填入最终哈希（定版操作清单）

目标：把**镜像哈希**（§3.3 root 行 / §3.4 shim 行）与**发布物哈希**（§3.3 发布包行：SHA256SUMS、MD5SUMS、BUILD-INFO.txt 等）都落到 M15 台账，且与包内 BUILD-INFO 一致。建议顺序：

1. **冻结产物**：确认最终 root、最终 boot shim、内核版本（kernel/tag）、完整 boot-args；确认 docs/08 与实测记录（m7c10/m7c11 等）已写明配对与验收状态。
2. **只读计算镜像真实值**（不改镜像；不要用假文件）：

   ```powershell
   $root = 'D:\hackios-images\ios16-root30.img'   # 以实际定版为准
   $boot = '.\port\pdrm00\shim\m2-m7c11.img'     # 以实际定版为准
   foreach ($f in @($root, $boot)) {
       $i = Get-Item -LiteralPath $f
       $s = Get-FileHash -LiteralPath $f -Algorithm SHA256
       $m = Get-FileHash -LiteralPath $f -Algorithm MD5
       '{0} | {1} | {2} | {3}' -f $i.Name, $i.Length, $m.Hash, $s.Hash
   }
   ```

3. **登记最终镜像台账**：把上面实测 Size/MD5/SHA256 写入独立 `-HashManifest`（推荐，便于留档；如用内置台账则更新 `tools/package-release.ps1` 的 `$script:KnownImages` 并重跑语法检查）。只有与台账完全一致才会打包；m7c11/其它 root 必须登记。
4. **更新配对与 boot-args**：`-KernelVersion` 写实际内核；`-BootArgs` 写定版 docs/08 的完整字符串（m7c11 若有新参数必须覆盖）。同步更新 M15 §3.4 配对矩阵/boot-args（注明定版时间与依据），并核对 `tools/package-release.ps1` 中的 `pairNote`/警告是否已反映定版（当前是按 17:12 快照写的提示性文案）。
5. **先 DryRun 再 REAL**：DryRun 到一个不存在/空的临时 OutDir，检查台账核对 PASS、WARNING 是否可接受、allowlist 计数与缺失可选组警告、BUILD-INFO 预览中的 Pairing/Boot args 是否正确。REAL 到**全新的**最终输出目录（如 `D:\hackios-release\v1.0-private`），保留控制台日志在 Output 目录之外。勿在已存在目录上重跑（脚本会拒绝；需换新目录）。
6. **校验包**：在 WSL 执行 `sha256sum -c SHA256SUMS`、`md5sum -c MD5SUMS`（均应全 OK）；核对每个镜像/载荷哈希与台账一致；确认 OutDir 内没有 allowlist 之外的文件（应只有载荷 + BUILD-INFO + 两清单）。
7. **填 BUILD-INFO**：用定版 docs/08、docs/09 与实测证据替换 §3 的 `[TODO]`、§5 的 `[占位]`，勾选 §7 门禁；保存为 UTF-8。**不要**修改任何载荷文件；增删载荷会改变清单与哈希。填完 BUILD-INFO 后再算其 SHA-256/MD5。
8. **回填 M15 §3.3（最终哈希台账）**：建议在“发布包”行/表项中记录（示例字段，按 M15 实际表头填写）：
   - 版本/日期、OutDir 包名；
   - root 镜像文件名 + Size + SHA-256 + MD5（与 BUILD-INFO §2 一致）；
   - boot shim 文件名 + Size + SHA-256 + MD5（与 BUILD-INFO §2 一致）；
   - 内核版本 + boot-args 来源；
   - `SHA256SUMS`：条目数、字节数、SHA-256、MD5（从 `Get-FileHash` 或打包结尾的 Acceptance record 抄录；build 时已写入 BUILD-INFO §8）；
   - `MD5SUMS`：同上；
   - `BUILD-INFO.txt`：字节数、填好后的 SHA-256、MD5；
   - 文本载荷文件数/字节数、镜像数、总大小；
   - 配对验收依据（docs/08 链接、实测记录/日期）、PMIC 例外依据（M15 §5.6）、许可材料状态。
   并在 §3.4 对应 shim 行补上 SHA-256/MD5，注明定版时间与“只读实算”。
9. **更新配套文档**：在 docs/08（交付清单与刷机流程）中同步最终包名/清单文件名/哈希获取位置；如需 `.txt` 清单名，先与主代理确认后统一重命名或改脚本再重跑。把 M15 中旧的“最终 root/shim 待定/17:12 快照”描述更新为定版状态。
10. **不要 commit**（本轮约束）；定版提交由主代理统一处理。本次未改动 M15/docs/08/next-session，以上步骤留给定版执行人。

> 一句话：**镜像哈希进 §3.3/§3.4 的镜像行（并作为脚本输入台账）；清单与 BUILD-INFO 的哈希进 §3.3 的发布包行（来自打包结尾 Acceptance record / `Get-FileHash`）；两层分别核对、日期留痕。**
