#Requires -Version 5.1
<#
.SYNOPSIS
    HakiOS PDRM00 发布打包脚本（M15 §6 思路；Windows PowerShell 5.1 兼容）。

.DESCRIPTION
    按固定 allowlist 从源镜像（仓库镜像根 -RootDir）收集文档 / 工具 / 补丁文本文件，并复制指定的
    root 镜像与 boot shim 到全新的输出目录 -OutDir，然后生成：
        BUILD-INFO.txt    发布信息（配对、boot-args、镜像大小与哈希、限制骨架、PMIC 例外、许可占位）
        SHA256SUMS        格式 "<sha256> *<相对路径>"，兼容 sha256sum -c
        MD5SUMS           格式 "<md5> *<相对路径>"，兼容 md5sum -c
    清单覆盖所有载荷文件（allowlist 文本 + 2 个镜像），不包含 BUILD-INFO.txt 与两个清单自身。

    安全约束（硬性）：
      * 只读校验源镜像（Get-Item / Get-FileHash），绝不修改源镜像；校验不符即中止（在写输出之前）。
      * 严格 allowlist：不 robocopy 整个仓库，不碰 logs/ notes/ .tmp/ backup-pdrm00/ research/ .git/
        固件 / TWRP / 其它镜像；只按下面 $script:Allowlist 的显式规则复制文本文件。
      * 不删除任何文件；不覆盖已存在的 OutDir（没有 -Force；已存在即报错退出）。
      * 复制后对每个输出文件重新计算 SHA-256 与 MD5，与期望值（源侧只读校验值/台账）比对。
      * 不执行 zip、不调用 fastboot/adb/USB、不访问手机、不联网、不 git commit。

    输出目录布局（-OutDir 即包根目录）：
        <OutDir>/README.md, CHANGELOG.md, ...          （根级文档，若源存在）
        <OutDir>/docs/..., tools/..., licenses/..., ...（allowlist 文本）
        <OutDir>/xnu/patches/0*.patch                   （补丁）
        <OutDir>/github/pdrm00-ios16/xnu/patches/0*.patch（基线补丁，若源存在）
        <OutDir>/images/<RootImage 文件名>               （私有 root 镜像）
        <OutDir>/boot/<BootImage 文件名>                 （boot shim）
        <OutDir>/BUILD-INFO.txt, SHA256SUMS, MD5SUMS

.DEFAULT BOOT-ARGS
    'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a'
    这是 M15 §3.4 记录的 m7c8 / m7c9 boot-args。若最终 shim（例如 m7c11 新增 sweetbt=5）有变化，
    必须显式传 -BootArgs 覆盖；脚本不解析 shim/payload，无法验证内嵌 cmdline。

.PARAMETER RootDir
    源镜像目录（仓库镜像根，含 README.md / docs / tools / xnu/patches 等），或单个文本文件路径。
    - 目录模式：按 $script:Allowlist 的显式规则扫描；不会递归整个仓库。
    - 单文件模式：仅打包该文件（须位于 docs/、tools/、tools/wsl/、xnu/patches/、
      github/pdrm00-ios16/xnu/patches/、ref-tools/、licenses/、rescue/、images/ 之一，或为根级文档
      README.md / README.en.md / CHANGELOG.md / LICENSE* / NOTICE* / THIRD-PARTY-NOTICES.md），
      按所在目录映射为对应相对路径；不扫描其它文件。正式发布请用目录模式。

.PARAMETER OutDir
    输出目录（最终包根目录）。必须尚不存在（DryRun 时允许不存在，或已存在的空目录）。
    没有 -Force：已存在即报错退出，不覆盖、不删除。

.PARAMETER BootImage
    boot shim 文件路径（如 port\pdrm00\shim\m2-m7c10.img）。只读校验后复制到 <OutDir>/boot/<文件名>。
    文件名（basename）必须在哈希台账（内置 $script:KnownImages.Boot 或 -HashManifest）中。

.PARAMETER RootImage
    root 镜像文件路径（如 D:\hackios-images\ios16-root30.img）。只读校验后复制到
    <OutDir>/images/<文件名>。文件名必须在哈希台账（内置 .Root 或 -HashManifest）中。

.PARAMETER VersionTag
    版本标识字符串；只允许 ASCII 字母/数字/._+-，1–64 字符，以字母或数字开头（如 v1.0、v1.0-rc1）。

.PARAMETER KernelVersion
    可选。配对内核说明（如 'k65 + 0187/0188 (CI artifact 18230153885)'），写入 BUILD-INFO。
    省略时使用 boot shim 在台账中的 Kernel 提示；无提示则写“未指定 — 定版时填写”。

.PARAMETER BootArgs
    可选。写入 BUILD-INFO 的 boot-args；默认为 M15 §3.4 的 m7c8/m7c9 值（见 .DEFAULT BOOT-ARGS）。
    最终 shim 若有新增参数必须显式覆盖。

.PARAMETER HashManifest
    可选。额外/覆盖的哈希台账（PowerShell 数据文件 .psd1）：
        @{
          Root = @{ 'ios16-root30.img' = @{ Size = 17179869184; MD5 = '...'; SHA256 = '...' } }
          Boot = @{ 'm2-m7c11.img' = @{ Size = 99789248; MD5 = '...'; SHA256 = '...'; Kernel = 'k66 + 0189' } }
        }
    与内置 $script:KnownImages 合并，同名覆盖。用于登记新镜像（root31 / m7c11 等）而无需改脚本。
    条目的 MD5/SHA256 必须与源文件一致，否则中止；台账外镜像一律拒绝打包（不会“只记录不校验”）。

.PARAMETER DryRun
    只读演练：执行路径/参数检查、台账加载、源镜像只读校验（会计算 SHA256/MD5，大镜像可能耗时）、
    allowlist 解析与哈希预览，打印将复制/写入的内容以及 BUILD-INFO.txt 预览；不创建目录、不写任何文件。
    DryRun 也要求 OutDir 不存在（或为空目录）。

.EXAMPLE
    # 语法检查（0 错误）
    $t=$null; $e=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path (Get-Location) 'tools\package-release.ps1'), [ref]$t, [ref]$e)
    $e.Count

.EXAMPLE
    # DryRun 演练（不会写任何文件；示例用临时假 root 镜像 + 临时 HashManifest）
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package-release.ps1 `
        -RootDir . -OutDir "$env:TEMP\hackios-dryrun-out" `
        -BootImage .\port\pdrm00\shim\m2-m7c10.img `
        -RootImage "$env:TEMP\ios16-root-demo.img" `
        -VersionTag v1.0-demo -HashManifest "$env:TEMP\demo-hashes.psd1" -DryRun

.EXAMPLE
    # 正式打包（示例：最终定为 root30 + m7c10；输出目录必须尚不存在；会复制 16 GiB root，耗时数分钟）
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\package-release.ps1 `
        -RootDir . -OutDir D:\hackios-release\v1.0-private `
        -BootImage .\port\pdrm00\shim\m2-m7c10.img `
        -RootImage D:\hackios-images\ios16-root30.img `
        -VersionTag v1.0 -KernelVersion 'k65 + 0187/0188 (CI artifact 18230153885)'

.NOTES
    设计依据：notes/M15-delivery-plan.md §3（哈希台账/配对/boot-args）、§5.6（PMIC 例外）、§6（打包方案）。
    实现说明与未验证事项：notes/M15-package-tool-notes.md。
    本脚本只创建/写入 -OutDir 内新文件；不删除、不覆盖、不修改源镜像，不打包 zip。
    退出码：0 成功；1 失败（错误信息输出到控制台；已写入的部分输出不会自动删除）。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = '源镜像目录（仓库镜像根），或单个文本文件路径')]
    [string]$RootDir,

    [Parameter(Mandatory = $true, HelpMessage = '输出目录（最终包根目录；必须不存在；DryRun 允许空目录）')]
    [string]$OutDir,

    [Parameter(Mandatory = $true, HelpMessage = 'boot shim 镜像路径（如 port\pdrm00\shim\m2-m7c10.img）')]
    [string]$BootImage,

    [Parameter(Mandatory = $true, HelpMessage = 'root 镜像路径（如 D:\hackios-images\ios16-root30.img）')]
    [string]$RootImage,

    [Parameter(Mandatory = $true, HelpMessage = '版本标识（如 v1.0；仅 ASCII 字母数字 . _ + -）')]
    [string]$VersionTag,

    [Parameter(Mandatory = $false, HelpMessage = '配对内核说明（省略则用台账 Kernel 提示 / TODO）')]
    [string]$KernelVersion = '',

    [Parameter(Mandatory = $false, HelpMessage = 'boot-args（默认 M15 §3.4 的 m7c8/m7c9 值）')]
    [string]$BootArgs = 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a',

    [Parameter(Mandatory = $false, HelpMessage = '可选：额外/覆盖的哈希台账 .psd1（@{ Root = @{...}; Boot = @{...} }）')]
    [string]$HashManifest = '',

    [Parameter(Mandatory = $false, HelpMessage = '只读演练：校验并打印计划与 BUILD-INFO 预览，不创建目录、不写任何文件')]
    [switch]$DryRun
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# ============================================================================
# 0. 内置哈希台账（预期值；来自 M15 §3.3 与后续只读实算，详见 notes/M15-package-tool-notes.md）
#    新镜像（m7c11 / root31 等）用 -HashManifest 登记，或在此追加条目后再打包。
# ============================================================================
$script:KnownImages = @{
    Root = @{
        'ios16-root30.img' = @{
            Size   = [int64]17179869184
            MD5    = 'DC5BE57D14BF99F80C6A5FE4923CD871'
            SHA256 = '1307B6C0A972D90176543D76FED8FADCAC6E60C788B1314091E774A4DCB9FA3C'
            Source = 'M15 §3.3 台账（2026-12-30 17:00–17:04 实算；最终 root 候选）'
        }
        'ios16-root29.img' = @{
            Size   = [int64]17179869184
            MD5    = '6768B01E13D04F995A700EB86B866593'
            SHA256 = '1CA4220530AE048A610855AFCA3FF65935CB06EE651852D53D43C80E990C2289'
            Source = 'M15 §3.3 台账（回退 root）'
        }
    }
    Boot = @{
        'm2-m7c7.img' = @{
            Size   = [int64]99789248
            MD5    = '47AB1515384544C42FCEF27B6B01B191'
            SHA256 = 'D8CB99090BF6E697F304433BFDC10242019362DD9629049EF9E13CBF0ACC7F92'
            Kernel = 'k62 + 0185'
            Source = 'M15 §3.3 台账（k62+0185；root30 配对历史实测）'
        }
        'm2-m7c8.img' = @{
            Size   = [int64]99789248
            MD5    = 'ECF79696858A63CFA4BF3C51140C86D8'
            SHA256 = '90846C7B467AEF8DB6E14626666C4D499F2F25B3561102E4CBDE4F081DEAB6EF'
            Kernel = 'k63 + 0186 (CI artifact 18222715481)'
            Source = 'M15 §3.3 台账（k63+0186；已实测回退）'
        }
        'm2-m7c9.img' = @{
            Size   = [int64]99789248
            MD5    = '973E019F7B2BD9C52698CA203E1801BA'
            SHA256 = 'B947E313E61090F4A6DE7DDB0B7F1EB63B1DE5E067F08F850E101149E5DB8D23'
            Kernel = 'k64 + 0187 (CI artifact 18224889571)'
            Source = 'M15 §3.3 台账（k64+0187；M15 时点待真机 smoke，脚本不判定验收状态）'
        }
        'm2-m7c10.img' = @{
            Size   = [int64]99789248
            MD5    = 'BA0896612E235378EEDFEAF9F2219F9A'
            SHA256 = 'B0305C65493E7DB59B79350AF63E39D4C0999DB2AE729D5F741157A61700BB36'
            Kernel = 'k65 + 0187/0188 (CI artifact 18230153885)'
            Source = 'MD5：next-session 18:16 / 本次只读复核；SHA-256：2026-12-30 18:42 对 port\pdrm00\shim\m2-m7c10.img 只读实算'
        }
    }
}

# ============================================================================
# 1. 严格 allowlist（仅显式规则；文本扩展名；不递归整个仓库）
#    Group / Dir / Pattern / Recurse / Required
#    说明：
#      * tools 顶层只收文本扩展名（*.ps1 *.py *.sh *.cmd *.md *.txt *.c *.h）；tools\i2cget 这类无扩展名
#        二进制不会命中；tools\__pycache__ 不会被非递归规则命中。
#      * tools\wsl 只收顶层文本脚本（不递归，避免 __pycache__、*.patch/*.diff 历史草稿）。
#      * 不包含 notes/、logs/、.tmp/、backup-pdrm00/、research/、ref-shim/、device-report/、hal/、
#        build/、github/.git 等任何目录；xnu-kernel.zip、payload-*.bin、其它镜像不进入。
#      * github\pdrm00-ios16\xnu\patches\0*.patch 为基线补丁（0001–0137）；仅命中 patches 内的补丁文件。
# ============================================================================
$script:Allowlist = @(
    # ---- 根级文档（显式文件名）----
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'README.md';             Recurse = $false; Required = $true  }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'README.en.md';          Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'CHANGELOG.md';          Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'LICENSE';               Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'LICENSE.md';            Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'LICENSE.txt';           Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'NOTICE';                Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'NOTICE.md';             Recurse = $false; Required = $false }
    @{ Group = 'root-docs'; Dir = ''; Pattern = 'THIRD-PARTY-NOTICES.md'; Recurse = $false; Required = $false }
    # ---- docs（含 docs/en、docs/archive 等子目录；仅 .md / .txt 文本）----
    @{ Group = 'docs';       Dir = 'docs';       Pattern = '*.md';  Recurse = $true;  Required = $true  }
    @{ Group = 'docs';       Dir = 'docs';       Pattern = '*.txt'; Recurse = $true;  Required = $false }
    # ---- licenses / rescue / images（仅文本）----
    @{ Group = 'licenses';   Dir = 'licenses';   Pattern = '*.txt'; Recurse = $false; Required = $false }
    @{ Group = 'licenses';   Dir = 'licenses';   Pattern = '*.md';  Recurse = $false; Required = $false }
    @{ Group = 'rescue';     Dir = 'rescue';     Pattern = 'README*.md'; Recurse = $false; Required = $false }
    @{ Group = 'images-readme'; Dir = 'images';  Pattern = 'README.md';  Recurse = $false; Required = $false }
    # ---- tools（顶层文本文件；不递归；*.ps1 为必选锚点）----
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.ps1'; Recurse = $false; Required = $true  }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.py';  Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.sh';  Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.cmd'; Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.md';  Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.txt'; Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.c';   Recurse = $false; Required = $false }
    @{ Group = 'tools';      Dir = 'tools';      Pattern = '*.h';   Recurse = $false; Required = $false }
    # ---- tools/wsl（顶层文本脚本；不递归）----
    @{ Group = 'tools-wsl';  Dir = 'tools/wsl';  Pattern = '*.ps1'; Recurse = $false; Required = $false }
    @{ Group = 'tools-wsl';  Dir = 'tools/wsl';  Pattern = '*.py';  Recurse = $false; Required = $false }
    @{ Group = 'tools-wsl';  Dir = 'tools/wsl';  Pattern = '*.sh';  Recurse = $false; Required = $false }
    @{ Group = 'tools-wsl';  Dir = 'tools/wsl';  Pattern = '*.cmd'; Recurse = $false; Required = $false }
    @{ Group = 'tools-wsl';  Dir = 'tools/wsl';  Pattern = '*.md';  Recurse = $false; Required = $false }
    # ---- ref-tools（仅 M15 点名的两个文本工具）----
    @{ Group = 'ref-tools';  Dir = 'ref-tools';  Pattern = 'sweet-log-pull.sh'; Recurse = $false; Required = $false }
    @{ Group = 'ref-tools';  Dir = 'ref-tools';  Pattern = 'sweet-log.py';      Recurse = $false; Required = $false }
    # ---- 补丁（仅 0*.patch；不碰 .git / README / 其它内容）----
    @{ Group = 'xnu-patches';      Dir = 'xnu/patches';                      Pattern = '0*.patch'; Recurse = $false; Required = $true  }
    @{ Group = 'baseline-patches'; Dir = 'github/pdrm00-ios16/xnu/patches';  Pattern = '0*.patch'; Recurse = $false; Required = $false }
)

$script:RootDocNames = @(
    'README.md', 'README.en.md', 'CHANGELOG.md',
    'LICENSE', 'LICENSE.md', 'LICENSE.txt',
    'NOTICE', 'NOTICE.md', 'THIRD-PARTY-NOTICES.md'
)

$script:GroupOrder = @(
    'root-docs', 'docs', 'licenses', 'rescue', 'images-readme',
    'tools', 'tools-wsl', 'ref-tools', 'xnu-patches', 'baseline-patches', 'single-file'
)
$script:GroupLabels = @{
    'root-docs'        = 'root docs (README*/CHANGELOG*/LICENSE*/NOTICE*/THIRD-PARTY-NOTICES.md)'
    'docs'             = 'docs/**/*.md|txt'
    'licenses'         = 'licenses/*.txt|md'
    'rescue'           = 'rescue/README*.md'
    'images-readme'    = 'images/README.md'
    'tools'            = 'tools/*.{ps1,py,sh,cmd,md,txt,c,h}'
    'tools-wsl'        = 'tools/wsl/*.{ps1,py,sh,cmd,md}'
    'ref-tools'        = 'ref-tools/{sweet-log-pull.sh,sweet-log.py}'
    'xnu-patches'      = 'xnu/patches/0*.patch'
    'baseline-patches' = 'github/pdrm00-ios16/xnu/patches/0*.patch'
    'single-file'      = 'single file (-RootDir points to one text file)'
}

# ============================================================================
# 2. 通用辅助函数
# ============================================================================
function Get-FullPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw "$Label 不能为空"
    }
    try {
        $raw = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    } catch {
        throw "无法解析 $Label 路径 '$Path': $($_.Exception.Message)"
    }
    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw "无法解析 $Label 路径 '$Path'（得到空路径）"
    }
    return [System.IO.Path]::GetFullPath($raw)
}

function Get-FileHashHex {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][ValidateSet('SHA256', 'MD5')][string]$Algorithm
    )
    $h = Get-FileHash -LiteralPath $Path -Algorithm $Algorithm -ErrorAction Stop
    return $h.Hash.ToUpperInvariant()
}

function Get-BytesDigest {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Bytes,
        [Parameter(Mandatory = $true)][ValidateSet('SHA256', 'MD5')][string]$Algorithm
    )
    if ($Algorithm -eq 'SHA256') { $hasher = [System.Security.Cryptography.SHA256]::Create() }
    else { $hasher = [System.Security.Cryptography.MD5]::Create() }
    try {
        $hashBytes = $hasher.ComputeHash($Bytes)
    } finally {
        $hasher.Dispose()
    }
    return ([System.BitConverter]::ToString($hashBytes).Replace('-', '').ToUpperInvariant())
}

function Format-InvariantNumber {
    param([Parameter(Mandatory = $true)][int64]$Value)
    return $Value.ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Format-ByteSize {
    param([Parameter(Mandatory = $true)][int64]$Bytes)
    $n = Format-InvariantNumber -Value $Bytes
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1GB) { return ('{0} bytes ({1} GiB)' -f $n, ($Bytes / 1GB).ToString('0.00', $inv)) }
    if ($Bytes -ge 1MB) { return ('{0} bytes ({1} MiB)' -f $n, ($Bytes / 1MB).ToString('0.00', $inv)) }
    if ($Bytes -ge 1KB) { return ('{0} bytes ({1} KiB)' -f $n, ($Bytes / 1KB).ToString('0.00', $inv)) }
    return ('{0} bytes' -f $n)
}

function Get-RelativePathFromRoot {
    param(
        [Parameter(Mandatory = $true)][string]$RootFull,
        [Parameter(Mandatory = $true)][string]$FileFull
    )
    $base = $RootFull.TrimEnd('\')
    $prefix = $base + '\'
    if (-not $FileFull.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "内部错误：文件 '$FileFull' 不在根目录 '$RootFull' 下"
    }
    return $FileFull.Substring($prefix.Length).Replace('\', '/')
}

function Assert-SafeRelativePath {
    param([Parameter(Mandatory = $true)][string]$Rel)
    if ([string]::IsNullOrWhiteSpace($Rel)) { throw '空的相对路径，拒绝打包' }
    if ($Rel -match '[\x00-\x1F\x7F]') { throw "相对路径包含控制字符，拒绝打包: $Rel" }
    if ($Rel.StartsWith('/') -or $Rel.Contains('\') -or $Rel -match '(^|/)\.\.(/|$)' -or $Rel -match '(^|/)\.(/|$)') {
        throw "相对路径不安全，拒绝打包: $Rel"
    }
}

function Test-AllowedRelativePath {
    param([Parameter(Mandatory = $true)][string]$Rel)
    $allowed = @(
        '^(README\.md|README\.en\.md|CHANGELOG\.md|LICENSE|LICENSE\.md|LICENSE\.txt|NOTICE|NOTICE\.md|THIRD-PARTY-NOTICES\.md)$',
        '^docs/.+\.(md|txt)$',
        '^licenses/[^/]+\.(txt|md)$',
        '^rescue/README[^/]*\.md$',
        '^images/README\.md$',
        '^tools/[^/]+\.(ps1|py|sh|cmd|md|txt|c|h)$',
        '^tools/wsl/[^/]+\.(ps1|py|sh|cmd|md)$',
        '^ref-tools/sweet-log-pull\.sh$',
        '^ref-tools/sweet-log\.py$',
        '^xnu/patches/0[^/]*\.patch$',
        '^github/pdrm00-ios16/xnu/patches/0[^/]*\.patch$'
    )
    foreach ($rx in $allowed) {
        if ($Rel -imatch $rx) { return $true }
    }
    return $false
}

function Sort-EntriesOrdinal {
    param([object[]]$Entries)
    if ($null -eq $Entries -or $Entries.Count -le 1) { return @($Entries) }
    # 注意：PowerShell 5.1 下 [Array]::Sort($keys, $vals, [StringComparer]::Ordinal) 只会排 keys、
    # 不会同步重排 $vals（实测），因此这里用 List[object].Sort(Comparison[object]) 按 Rel 做序数排序。
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($e in $Entries) { $list.Add($e) }
    $cmp = [System.Comparison[object]]{ param($a, $b) [string]::CompareOrdinal([string]$a.Rel, [string]$b.Rel) }
    $list.Sort($cmp)
    return $list.ToArray()
}

# ============================================================================
# 3. allowlist 解析（目录模式 / 单文件模式）
# ============================================================================
function Resolve-SingleFileRelativePath {
    param([Parameter(Mandatory = $true)][string]$FileFull)

    $norm = '/' + ($FileFull -replace '\\', '/').TrimStart('/')
    if ($norm -imatch '/(\.git|__pycache__|logs|\.tmp|backup-pdrm00|research|notes)/') {
        throw "单文件模式拒绝打包位于受保护目录（.git/__pycache__/logs/.tmp/backup-pdrm00/research/notes）的文件: $FileFull"
    }

    # 按所在目录映射（目录前缀越具体越先匹配）
    $patterns = @(
        @{ Regex = '/github/pdrm00-ios16/xnu/patches/([^/]+)$'; Prefix = 'github/pdrm00-ios16/xnu/patches/' },
        @{ Regex = '/xnu/patches/([^/]+)$';                      Prefix = 'xnu/patches/' },
        @{ Regex = '/tools/wsl/([^/]+)$';                        Prefix = 'tools/wsl/' },
        @{ Regex = '/tools/([^/]+)$';                            Prefix = 'tools/' },
        @{ Regex = '/ref-tools/([^/]+)$';                        Prefix = 'ref-tools/' },
        @{ Regex = '/licenses/([^/]+)$';                         Prefix = 'licenses/' },
        @{ Regex = '/rescue/([^/]+)$';                           Prefix = 'rescue/' },
        @{ Regex = '/images/([^/]+)$';                           Prefix = 'images/' },
        @{ Regex = '/docs/(.+)$';                                Prefix = 'docs/' }
    )
    foreach ($p in $patterns) {
        $m = [regex]::Match($norm, $p.Regex, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) {
            $rel = $p.Prefix + $m.Groups[1].Value
            Assert-SafeRelativePath -Rel $rel
            if (-not (Test-AllowedRelativePath -Rel $rel)) {
                throw "单文件 '$FileFull' 不在 allowlist 内（映射为 '$rel'）；拒绝打包。"
            }
            return $rel
        }
    }

    $leaf = [System.IO.Path]::GetFileName($FileFull)
    if ($script:RootDocNames -contains $leaf) { return $leaf }

    throw ("单文件模式无法把 '{0}' 映射到 allowlist。要求文件位于 docs/、tools/、tools/wsl/、xnu/patches/、github/pdrm00-ios16/xnu/patches/、ref-tools/、licenses/、rescue/、images/ 之一，或为根级文档（README.md/README.en.md/CHANGELOG.md/LICENSE*/NOTICE*/THIRD-PARTY-NOTICES.md）。正式发布请使用目录模式。" -f $FileFull)
}

function Get-AllowlistPlan {
    param([Parameter(Mandatory = $true)][string]$RootFull)

    $entries = New-Object System.Collections.ArrayList
    $seen = @{}
    $ruleStats = New-Object System.Collections.ArrayList
    $missingRequired = New-Object System.Collections.ArrayList

    foreach ($rule in $script:Allowlist) {
        if ([string]::IsNullOrEmpty($rule.Dir)) {
            $dirPath = $RootFull
            $ruleDisp = [string]$rule.Pattern
        } else {
            $dirPath = Join-Path $RootFull ($rule.Dir.Replace('/', '\'))
            $ruleDisp = $rule.Dir + '/' + $rule.Pattern
        }

        $items = @()
        if (Test-Path -LiteralPath $dirPath -PathType Container) {
            $gciParams = @{ LiteralPath = $dirPath; File = $true; Filter = $rule.Pattern; ErrorAction = 'Stop' }
            if ($rule.Recurse) { $gciParams['Recurse'] = $true }
            $items = @(Get-ChildItem @gciParams)
        }

        [void]$ruleStats.Add([pscustomobject]@{
            Group    = [string]$rule.Group
            Required = [bool]$rule.Required
            Count    = [int]$items.Count
            Display  = $ruleDisp
        })

        if ($items.Count -eq 0) {
            if ($rule.Required) { [void]$missingRequired.Add($ruleDisp) }
            continue
        }

        foreach ($fi in $items) {
            if ($fi.PSIsContainer) { continue }
            $rel = Get-RelativePathFromRoot -RootFull $RootFull -FileFull $fi.FullName
            Assert-SafeRelativePath -Rel $rel
            if (-not (Test-AllowedRelativePath -Rel $rel)) {
                throw "内部 allowlist 不一致：规则 '$ruleDisp' 匹配到未授权相对路径 '$rel'；拒绝继续。"
            }
            if ($seen.ContainsKey($rel)) {
                throw "allowlist 重复命中同一路径，拒绝继续: $rel"
            }
            $seen[$rel] = $true
            $sha = Get-FileHashHex -Path $fi.FullName -Algorithm 'SHA256'
            $md5 = Get-FileHashHex -Path $fi.FullName -Algorithm 'MD5'
            [void]$entries.Add([pscustomobject]@{
                Rel        = $rel
                Kind       = 'Text'
                SourceFull = $fi.FullName
                Bytes      = [int64]$fi.Length
                SHA256     = $sha
                MD5        = $md5
                Group      = [string]$rule.Group
            })
        }
    }

    if ($missingRequired.Count -gt 0) {
        throw ("必选 allowlist 组未匹配到任何文件: {0}。请确认 -RootDir 指向正确的仓库镜像根（含 README.md / docs / tools / xnu/patches），而不是空目录或不完整副本。" -f ($missingRequired -join ', '))
    }

    $sorted = @(Sort-EntriesOrdinal -Entries @($entries))
    $textBytes = [int64]0
    foreach ($e in $sorted) { $textBytes += [int64]$e.Bytes }

    $missingOptional = @($ruleStats | Where-Object { (-not $_.Required) -and ($_.Count -eq 0) } | ForEach-Object { $_.Display })

    return [pscustomobject]@{
        Mode            = 'directory'
        Entries         = $sorted
        RuleStats       = @($ruleStats)
        MissingOptional = $missingOptional
        TextCount       = [int]$sorted.Count
        TextBytes       = $textBytes
    }
}

function Get-SingleFilePlan {
    param([Parameter(Mandatory = $true)][string]$FileFull)

    $rel = Resolve-SingleFileRelativePath -FileFull $FileFull
    $fi = Get-Item -LiteralPath $FileFull -Force
    $sha = Get-FileHashHex -Path $fi.FullName -Algorithm 'SHA256'
    $md5 = Get-FileHashHex -Path $fi.FullName -Algorithm 'MD5'
    $entry = [pscustomobject]@{
        Rel        = $rel
        Kind       = 'Text'
        SourceFull = $fi.FullName
        Bytes      = [int64]$fi.Length
        SHA256     = $sha
        MD5        = $md5
        Group      = 'single-file'
    }
    $stats = @([pscustomobject]@{ Group = 'single-file'; Required = $true; Count = 1; Display = $rel })
    return [pscustomobject]@{
        Mode            = 'single-file'
        Entries         = @($entry)
        RuleStats       = $stats
        MissingOptional = @()
        TextCount       = 1
        TextBytes       = [int64]$fi.Length
    }
}

# ============================================================================
# 4. 哈希台账（内置 + 可选 -HashManifest 合并）
# ============================================================================
function Get-HashLedger {
    param([string]$ManifestPath)

    $ledger = @{ Root = @{}; Boot = @{} }
    foreach ($kind in @('Root', 'Boot')) {
        $section = $script:KnownImages[$kind]
        foreach ($name in @($section.Keys)) {
            $e = $section[$name]
            $kernel = ''
            if ($e.ContainsKey('Kernel')) { $kernel = [string]$e['Kernel'] }
            $source = 'built-in KnownImages'
            if ($e.ContainsKey('Source')) { $source = [string]$e['Source'] }
            $ledger[$kind][$name] = @{
                Size   = [int64]$e['Size']
                MD5    = ([string]$e['MD5']).ToUpperInvariant()
                SHA256 = ([string]$e['SHA256']).ToUpperInvariant()
                Kernel = $kernel
                Source = $source
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($ManifestPath)) { return $ledger }

    $manifestFull = Get-FullPath -Path $ManifestPath -Label 'HashManifest'
    if (-not (Test-Path -LiteralPath $manifestFull -PathType Leaf)) {
        throw "HashManifest 不存在或不是普通文件: $manifestFull"
    }
    try {
        $data = Import-PowerShellDataFile -LiteralPath $manifestFull -ErrorAction Stop
    } catch {
        throw "无法解析 HashManifest（应为 .psd1 PowerShell 数据文件）: $manifestFull — $($_.Exception.Message)"
    }
    if ($null -eq $data -or -not ($data -is [hashtable])) {
        throw "HashManifest 顶层必须是哈希表 @{ Root = @{...}; Boot = @{...} }: $manifestFull"
    }
    foreach ($topKey in @($data.Keys)) {
        if ($topKey -notin @('Root', 'Boot')) {
            throw "HashManifest 顶层只允许 Root / Boot，发现未知键: $topKey"
        }
    }
    foreach ($kind in @('Root', 'Boot')) {
        if (-not $data.ContainsKey($kind)) { continue }
        $section = $data[$kind]
        if ($null -eq $section -or -not ($section -is [hashtable])) {
            throw "HashManifest.$kind 必须是哈希表（文件名 → @{ Size; MD5; SHA256; [Kernel]; [Source] }）"
        }
        foreach ($name in @($section.Keys)) {
            $nameStr = [string]$name
            if ($nameStr -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
                throw "HashManifest.$kind 文件名非法（仅允许 ASCII 字母数字 . _ + -，不得含路径）: '$nameStr'"
            }
            $e = $section[$name]
            if ($null -eq $e -or -not ($e -is [hashtable])) {
                throw "HashManifest.$kind['$nameStr'] 必须是哈希表 @{ Size; MD5; SHA256; [Kernel]; [Source] }"
            }
            foreach ($field in @($e.Keys)) {
                if ($field -notin @('Size', 'MD5', 'SHA256', 'Kernel', 'Source')) {
                    throw "HashManifest.$kind['$nameStr'] 含未知字段: $field（允许 Size/MD5/SHA256/Kernel/Source）"
                }
            }
            foreach ($req in @('Size', 'MD5', 'SHA256')) {
                if (-not $e.ContainsKey($req)) { throw "HashManifest.$kind['$nameStr'] 缺少字段: $req" }
            }
            $sizeObj = $e['Size']
            if (-not (($sizeObj -is [int]) -or ($sizeObj -is [long]))) {
                throw "HashManifest.$kind['$nameStr'].Size 必须是正整数（字节数，不带引号）"
            }
            $sizeVal = [int64]$sizeObj
            if ($sizeVal -le 0) { throw "HashManifest.$kind['$nameStr'].Size 必须 > 0" }
            $md5Str = ([string]$e['MD5']).ToUpperInvariant()
            if ($md5Str -notmatch '^[0-9A-F]{32}$') { throw "HashManifest.$kind['$nameStr'].MD5 必须是 32 位十六进制" }
            $shaStr = ([string]$e['SHA256']).ToUpperInvariant()
            if ($shaStr -notmatch '^[0-9A-F]{64}$') { throw "HashManifest.$kind['$nameStr'].SHA256 必须是 64 位十六进制" }
            $kernelStr = ''
            if ($e.ContainsKey('Kernel')) {
                $kernelStr = ([string]$e['Kernel']).Trim()
                if ($kernelStr -match '[\r\n]') { throw "HashManifest.$kind['$nameStr'].Kernel 不能包含换行" }
            }
            $sourceStr = 'HashManifest (caller-provided)'
            if ($e.ContainsKey('Source') -and -not [string]::IsNullOrWhiteSpace([string]$e['Source'])) {
                $sourceStr = ([string]$e['Source']).Trim()
            }
            $ledger[$kind][$nameStr] = @{
                Size   = $sizeVal
                MD5    = $md5Str
                SHA256 = $shaStr
                Kernel = $kernelStr
                Source = $sourceStr
            }
        }
    }
    return $ledger
}

function Get-ImageLedgerEntry {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Ledger,
        [Parameter(Mandatory = $true)][ValidateSet('Root', 'Boot')][string]$Kind,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if (-not $Ledger[$Kind].ContainsKey($Name)) {
        throw ("{0} 文件名 '{1}' 未收录在哈希台账中（内置 KnownImages 或 -HashManifest）。拒绝在无期望哈希的情况下打包；请先按 M15 §3 登记 Size/MD5/SHA256，再通过 -HashManifest 或更新脚本台账后重试。" -f $Label, $Name)
    }
    return $Ledger[$Kind][$Name]
}

function Assert-SourceImage {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)][hashtable]$Entry
    )
    $fi = Get-Item -LiteralPath $Path -Force
    $actualSize = [int64]$fi.Length
    $expectedSize = [int64]$Entry['Size']
    if ($actualSize -ne $expectedSize) {
        throw ("{0} 镜像大小校验失败: {1}`n  expected: {2} bytes`n  actual  : {3} bytes`n源镜像未被修改；已中止（未创建输出目录、未写入任何文件）。" -f $Kind, $Path, $expectedSize, $actualSize)
    }

    $sha = Get-FileHashHex -Path $Path -Algorithm 'SHA256'
    $expectedSha = [string]$Entry['SHA256']
    if ($sha -ne $expectedSha) {
        throw ("{0} 镜像 SHA256 校验失败: {1}`n  expected: {2}`n  actual  : {3}`n源镜像未被修改；已中止（未创建输出目录、未写入任何文件）。" -f $Kind, $Path, $expectedSha, $sha)
    }

    $md5 = Get-FileHashHex -Path $Path -Algorithm 'MD5'
    $expectedMd5 = [string]$Entry['MD5']
    if ($md5 -ne $expectedMd5) {
        throw ("{0} 镜像 MD5 校验失败: {1}`n  expected: {2}`n  actual  : {3}`n源镜像未被修改；已中止（未创建输出目录、未写入任何文件）。" -f $Kind, $Path, $expectedMd5, $md5)
    }

    return [pscustomobject]@{
        Path   = $Path
        Name   = [System.IO.Path]::GetFileName($Path)
        Size   = $actualSize
        SHA256 = $sha
        MD5    = $md5
    }
}

function Assert-FreeSpace {
    param(
        [Parameter(Mandatory = $true)][string]$OutFull,
        [Parameter(Mandatory = $true)][int64]$RequiredBytes
    )
    $root = [System.IO.Path]::GetPathRoot($OutFull)
    if ([string]::IsNullOrEmpty($root)) {
        Write-Warning '无法确定输出路径所在卷；跳过可用空间检查。'
        return
    }
    try {
        $drive = New-Object -TypeName System.IO.DriveInfo -ArgumentList $root
    } catch {
        Write-Warning ("无法查询输出卷可用空间（{0}）；跳过检查。" -f $_.Exception.Message)
        return
    }
    if (-not $drive.IsReady) { throw "输出路径所在卷未就绪: $root（未创建输出目录）" }
    $free = [int64]$drive.AvailableFreeSpace
    $requiredDisplay = Format-ByteSize -Bytes $RequiredBytes
    $freeDisplay = Format-ByteSize -Bytes $free
    if ($free -lt $RequiredBytes) {
        throw ("输出卷可用空间不足: 需要至少 {0}，当前可用 {1}（{2}）。未创建输出目录；请清理空间或更换 -OutDir 所在卷。" -f $requiredDisplay, $freeDisplay, $root)
    }
    Write-Host ("[space] 输出卷 {0}: 需要约 {1}；可用 {2}" -f $root, $requiredDisplay, $freeDisplay)
}

# ============================================================================
# 5. 清单与 BUILD-INFO 生成
# ============================================================================
function New-ManifestText {
    param(
        [Parameter(Mandatory = $true)][object[]]$Entries,
        [Parameter(Mandatory = $true)][ValidateSet('SHA256', 'MD5')][string]$Algorithm
    )
    $sb = New-Object System.Text.StringBuilder
    foreach ($e in $Entries) {
        if ($Algorithm -eq 'SHA256') { $hash = ([string]$e.SHA256).ToLowerInvariant() }
        else { $hash = ([string]$e.MD5).ToLowerInvariant() }
        [void]$sb.Append($hash)
        [void]$sb.Append(' *')
        [void]$sb.Append([string]$e.Rel)
        [void]$sb.Append("`n")
    }
    return $sb.ToString()
}

function New-BuildInfoText {
    param([Parameter(Mandatory = $true)][hashtable]$Ctx)

    $versionTag       = [string]$Ctx['VersionTag']
    $generatedLocal   = [string]$Ctx['GeneratedLocal']
    $generatedUtc     = [string]$Ctx['GeneratedUtc']
    $sourceMode       = [string]$Ctx['SourceMode']
    $rootRel          = [string]$Ctx['RootRel']
    $bootRel          = [string]$Ctx['BootRel']
    $rootSizeText     = [string]$Ctx['RootSizeText']
    $rootSha          = [string]$Ctx['RootSha']
    $rootMd5          = [string]$Ctx['RootMd5']
    $rootSource       = [string]$Ctx['RootSource']
    $bootSizeText     = [string]$Ctx['BootSizeText']
    $bootSha          = [string]$Ctx['BootSha']
    $bootMd5          = [string]$Ctx['BootMd5']
    $bootSource       = [string]$Ctx['BootSource']
    $kernelDisplay    = [string]$Ctx['KernelDisplay']
    $kernelSourceNote = [string]$Ctx['KernelSourceNote']
    $bootArgs         = [string]$Ctx['BootArgs']
    $pairNote         = [string]$Ctx['PairNote']
    $textCount        = [int]$Ctx['TextCount']
    $textBytesText    = [string]$Ctx['TextBytesText']
    $payloadCount     = [int]$Ctx['PayloadCount']
    $payloadBytesText = [string]$Ctx['PayloadBytesText']
    $groupSummary     = [string]$Ctx['GroupSummary']
    $missingOptional  = [string]$Ctx['MissingOptional']
    $shaEntries       = [int]$Ctx['ShaEntries']
    $shaManifestSha   = [string]$Ctx['ShaManifestSha']
    $shaManifestMd5   = [string]$Ctx['ShaManifestMd5']
    $md5Entries       = [int]$Ctx['Md5Entries']
    $md5ManifestSha   = [string]$Ctx['Md5ManifestSha']
    $md5ManifestMd5   = [string]$Ctx['Md5ManifestMd5']

    $text = @"
================================================================================
 HakiOS PDRM00 — Release BUILD-INFO
 发布构建信息 / Release build information (M15 delivery plan §6)
================================================================================

Version tag   : ${versionTag}
Package label : hackios-pdrm00-${versionTag}（建议目录名；实际输出目录以 -OutDir 为准）
Generated at  : ${generatedLocal}
                (UTC ${generatedUtc})
Generator     : tools/package-release.ps1 (Windows PowerShell 5.1, M15 §6)
Distribution  : PRIVATE / 私有交付 — 本包含 root 镜像与 boot shim，禁止公开分发。
                公开包须剔除 images/、boot/ 后另行生成清单（本脚本未实现公开包模式）。
Source mode   : ${sourceMode}
                （绝对源路径有意不写入本文件）

--------------------------------------------------------------------------------
 1. 配对 / Pairing
--------------------------------------------------------------------------------
Root image    : ${rootRel}
Boot shim     : ${bootRel}
Kernel        : ${kernelDisplay}
Kernel source : ${kernelSourceNote}
Boot args     : ${bootArgs}
Boot args note: 调用方提供/默认 M15 §3.4（m7c8/m7c9）；脚本不解析 shim/payload，无法验证内嵌 cmdline；
                m7c11 等新 shim 如有新增参数（例如 sweetbt=5），必须用 -BootArgs 显式覆盖。
Pairing note  : ${pairNote}

--------------------------------------------------------------------------------
 2. 镜像大小与哈希 / Image size and hashes
--------------------------------------------------------------------------------
 SHA-256 为权威校验；MD5 仅用于刷机流程与历史台账交叉核对。
 源镜像仅被只读打开（Get-Item / Get-FileHash），未被修改；复制后对每个目标重新计算 SHA-256 与 MD5 并比对。

 Root image / 最终 root:
   File      : ${rootRel}
   Size      : ${rootSizeText}
   SHA-256   : ${rootSha}
   MD5       : ${rootMd5}
   Ledger    : ${rootSource}
   Source verification: PASS — size, SHA-256 and MD5 match the expected ledger (read-only)

 Boot shim / 引导 shim:
   File      : ${bootRel}
   Size      : ${bootSizeText}
   SHA-256   : ${bootSha}
   MD5       : ${bootMd5}
   Ledger    : ${bootSource}
   Source verification: PASS — size, SHA-256 and MD5 match the expected ledger (read-only)

--------------------------------------------------------------------------------
 3. 限制说明（骨架 — 定版时必须按 docs/08、docs/09 与实测证据逐条核对/替换）
--------------------------------------------------------------------------------
 本段是骨架，不是最终结论；[TODO] 项必须在交付前填写、替换或删除。

 [TODO] 设备/固件范围：仅 OnePlus 9 Pro（PDRM00，SM8250 "kona"）；不得用于其它机型或其它固件版本。
 [TODO] 已支持功能：按 docs/08 验收清单与 docs/09 实测记录逐项填写；未取得证据的项目不得写成“已支持”。
 [TODO] 未支持 / 未验证功能：逐项列出（含明确“不支持”与“未测试”两类，不得混写）。
 [TODO] 已知缺陷与测试残留（如 rectest / 调试注入 / 旧 dylib / 清理状态）：逐项列出；参见 M15 §4。
 [TODO] 风险声明：非日常稳定版；无 OTA；不承诺稳定性、数据安全或保修；刷机风险由用户自负。
 [TODO] 公开/私有边界：root 镜像含 Apple iOS 16.7 系统文件、用户数据与 ADSP 固件 /fw，仅限机主自用/私有交付。
 [TODO] 救援：保留 9008 救援链；本包不含 firehose / EDL 工具 / TWRP / 分区备份；不得声称包内可用。
 [TODO] 其它：按定版 docs/08 补充。

--------------------------------------------------------------------------------
 4. PMIC 例外说明 / PMIC exception (owner-authorized; the only exception)
--------------------------------------------------------------------------------
 * 默认：PMIC 只读；一切工具与文档不得暗示可以写 PMIC。
 * 唯一例外：机主于 2026-12-29 21:12 授权；内核补丁 0184/0185 在 boot 时向 PMIC GPIO6 写入
   0x41（VIN），每次启动 1 次，且仅此一个寄存器（仅此一项写操作）。
 * 本版本不新增任何 PMIC 写操作；除上述例外外 PMIC 访问保持只读。
 * 验收范围不包含充电速度 / 充电能力结论。

--------------------------------------------------------------------------------
 5. 许可摘要（占位 — 定版时必须由 licenses/ 与 THIRD-PARTY-NOTICES 核定并替换）
--------------------------------------------------------------------------------
 [占位] 以下仅为草案摘要，不构成最终法律声明；发布前必须补齐 licenses/ 并逐字核对。

 - HakiOS：XNU 补丁/驱动来自或衍生自 Apple XNU 与 HakiOS；APSL 2.0。
   HakiOS 的 package/、scripts、iBoot 相关工具等：MIT；Bluetooth 输入来源 MIT。
 - UniXNU-apollo：自有文件/脚本：BSD-2-Clause-Patent；部分 patches/xnu 0001–0002 来自 HakiOS（APSL 2.0）。
 - Apple XNU / iOS：仅作互操作与研究；本包不公开分发 Apple 专有文件；root 镜像属私有自用。
 - 固件（/fw）：取自 ColorOS 13 全量包 PDRM00domestic_11_13.1.0.199CN01_2025062910090000.zip，
   版权归 OPPO / 高通等原权利人；仅本机自用，不随公开包分发，不再单独分发。
 - 本项目自写脚本/文档：© 2026 项目作者；未附单独许可时保留所有权利（LICENSE 待主代理确认）。
 - 完整条款见 licenses/ 与 THIRD-PARTY-NOTICES.md；若缺失，本包尚未满足发布门禁。

--------------------------------------------------------------------------------
 6. 包内容 / Package contents（allowlist 命中统计）
--------------------------------------------------------------------------------
 Text payload : ${textCount} file(s), ${textBytesText}
   （allowlist 仅复制下列规则命中的文本文件；不递归整个仓库、不复制日志/备份/固件/.git）
${groupSummary}
 Images       : 2 (${rootRel}, ${bootRel})
 Metadata     : BUILD-INFO.txt, SHA256SUMS, MD5SUMS（均不复制自源仓库，由本脚本生成）
 Total payload: ${payloadCount} files, ${payloadBytesText}（不含 3 个元数据文件）
 Not included : notes/, logs/, .tmp/, backup-pdrm00/, research/（含固件）, ref-shim/, ref-docs/,
                TWRP, firehose/EDL, .git, xnu-kernel.zip, payload-*.bin, root29 等其它镜像,
                ColorOS 包、设备日志等（按 M15 §6.4 私有/合规边界）。
 Optional allowlist groups not matched (0 files):
${missingOptional}

--------------------------------------------------------------------------------
 7. 定版门禁（M15 §6.3；脚本不自动判定；交付前逐项确认）
--------------------------------------------------------------------------------
 [ ] 最终配对已定并完成实机 smoke / 验收（docs/08、docs/09 或验收记录）。
 [ ] README.md / README.en.md / CHANGELOG.md / docs/08 已是定稿（不是旧稿/占位）。
 [ ] licenses/ 与 THIRD-PARTY-NOTICES.md 已补齐；公开/私有分发范围复核通过。
 [ ] 本文件的限制说明 [TODO] 与许可摘要 [占位] 已填写/替换，且内容与 docs/08 一致。
 [ ] 镜像哈希与 M15 §3.3 台账 / CI artifact 一致（本脚本已只读校验；m7c11/root31 等新镜像须先登记）。
 [ ] 9008 救援说明与回退流程已据实写入 docs/08；未把未验证事项写成已验证。

--------------------------------------------------------------------------------
 8. 校验清单 / Checksums
--------------------------------------------------------------------------------
 SHA256SUMS : ${shaEntries} entries; SHA-256 ${shaManifestSha}; MD5 ${shaManifestMd5}
 MD5SUMS    : ${md5Entries} entries; SHA-256 ${md5ManifestSha}; MD5 ${md5ManifestMd5}
 Coverage   : all payload files above (allowlist text + 2 images); excludes BUILD-INFO.txt, SHA256SUMS, MD5SUMS.
 Format     : "<hash> *<relative/path>" (lowercase hex; UTF-8 without BOM; LF). Relative to package root.
 Verify     : run from the package root:  sha256sum -c SHA256SUMS && md5sum -c MD5SUMS
 Note       : BUILD-INFO.txt is metadata/skeleton and is intentionally NOT covered by the manifests;
              filling in [TODO]/[占位] sections after packaging does not invalidate the payload manifests.

================================================================================
 End of BUILD-INFO.txt — generated by tools/package-release.ps1
================================================================================
"@
    return $text
}

# ============================================================================
# 6. 主流程
# ============================================================================
function Invoke-PackageRelease {
    # ---------- 步骤 1：参数与路径检查 ----------
    $rootFull = Get-FullPath -Path $RootDir -Label 'RootDir'
    $outFull = Get-FullPath -Path $OutDir -Label 'OutDir'
    $bootFull = Get-FullPath -Path $BootImage -Label 'BootImage'
    $rootImageFull = Get-FullPath -Path $RootImage -Label 'RootImage'

    if ($VersionTag -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$') {
        throw "VersionTag 非法: '$VersionTag'。只允许 ASCII 字母/数字/._+-，1–64 字符，且以字母或数字开头（如 v1.0、v1.0-rc1）。"
    }
    $bootArgsText = ''
    if ($null -ne $BootArgs) { $bootArgsText = $BootArgs.Trim() }
    if ([string]::IsNullOrWhiteSpace($bootArgsText)) {
        throw 'BootArgs 不能为空；请传入最终 shim 的 boot-args，或保留默认 M15 §3.4 值。'
    }
    if ($bootArgsText -match '[\r\n]') { throw 'BootArgs 不能包含换行' }
    if ($bootArgsText.Length -gt 600) { throw 'BootArgs 过长（>600 字符）' }
    $kernelArg = ''
    if ($null -ne $KernelVersion) { $kernelArg = $KernelVersion.Trim() }
    if ($kernelArg -match '[\r\n]') { throw 'KernelVersion 不能包含换行' }
    if ($kernelArg.Length -gt 200) { throw 'KernelVersion 过长（>200 字符）' }

    if (-not (Test-Path -LiteralPath $rootFull)) { throw "RootDir 不存在: $rootFull" }
    $rootIsFile = Test-Path -LiteralPath $rootFull -PathType Leaf
    $rootIsDir = Test-Path -LiteralPath $rootFull -PathType Container
    if (-not $rootIsFile -and -not $rootIsDir) { throw "RootDir 既不是目录也不是普通文件: $rootFull" }
    if (-not (Test-Path -LiteralPath $bootFull -PathType Leaf)) { throw "BootImage 不存在或不是普通文件: $bootFull" }
    if (-not (Test-Path -LiteralPath $rootImageFull -PathType Leaf)) { throw "RootImage 不存在或不是普通文件: $rootImageFull" }
    if ($bootFull -ieq $rootImageFull) { throw "BootImage 与 RootImage 指向同一文件，拒绝继续: $bootFull" }

    if ($rootIsDir) {
        $rootTrim = $rootFull.TrimEnd('\')
        $rootPrefix = $rootTrim + '\'
        if (($outFull -ieq $rootTrim) -or $outFull.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Warning "OutDir 位于 RootDir 内（$outFull）。allowlist 为固定规则、不会递归复制 OutDir，但仍建议把发布目录放在仓库之外。"
        }
    }

    if (Test-Path -LiteralPath $outFull) {
        if ($DryRun -and (Test-Path -LiteralPath $outFull -PathType Container)) {
            $existingCount = @(Get-ChildItem -LiteralPath $outFull -Force | Measure-Object).Count
            if ($existingCount -gt 0) {
                throw "DryRun：OutDir 已存在且非空，拒绝继续（DryRun 只允许不存在的路径或空目录）: $outFull"
            }
            Write-Host "[ok] DryRun 使用已存在的空目录: $outFull（不会写入）"
        } else {
            throw "OutDir 已存在: $outFull。本脚本不覆盖、不删除任何文件；请换一个尚不存在的输出目录（例如 ...\v1.0-new）。"
        }
    }

    $modeText = if ($DryRun) { 'DRY-RUN（只读演练，不写文件）' } else { 'REAL（写入新输出目录）' }
    Write-Host ("[mode] {0} | VersionTag={1}" -f $modeText, $VersionTag)
    Write-Host ("[path] RootDir   = {0}" -f $rootFull)
    Write-Host ("[path] OutDir    = {0}" -f $outFull)
    Write-Host ("[path] BootImage = {0}" -f $bootFull)
    Write-Host ("[path] RootImage = {0}" -f $rootImageFull)

    # ---------- 步骤 2：加载哈希台账 ----------
    $ledger = Get-HashLedger -ManifestPath $HashManifest
    if (-not [string]::IsNullOrWhiteSpace($HashManifest)) {
        Write-Host ("[ledger] 已合并 -HashManifest: {0}" -f (Get-FullPath -Path $HashManifest -Label 'HashManifest'))
    }
    $rootImageName = [System.IO.Path]::GetFileName($rootImageFull)
    $bootImageName = [System.IO.Path]::GetFileName($bootFull)
    foreach ($nm in @(@{ N = $rootImageName; L = 'RootImage' }, @{ N = $bootImageName; L = 'BootImage' })) {
        if ($nm.N -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
            throw ("{0} 文件名含不允许字符: '{1}'。为保证校验清单格式（sha256sum -c）安全，只允许 ASCII 字母/数字/._+- 且以字母数字开头；请重命名源文件后重试。" -f $nm.L, $nm.N)
        }
    }
    $rootEntry = Get-ImageLedgerEntry -Ledger $ledger -Kind 'Root' -Name $rootImageName -Label 'RootImage'
    $bootEntry = Get-ImageLedgerEntry -Ledger $ledger -Kind 'Boot' -Name $bootImageName -Label 'BootImage'
    Write-Host ("[ledger] RootImage '{0}' 已收录（Source: {1}）" -f $rootImageName, $rootEntry['Source'])
    Write-Host ("[ledger] BootImage '{0}' 已收录（Source: {1}）" -f $bootImageName, $bootEntry['Source'])

    # 配对提示（仅警告；最终配对由定版 docs/08 人工确认，脚本不判定验收状态）
    if ($rootImageName -ieq 'ios16-root29.img' -and $bootImageName -notin @('m2-m7c3.img', 'm2-m7c4.img', 'm2-m7c5.img', 'm2-m7c6.img', 'm2-m7c7.img')) {
        Write-Warning "M15 §3.4：root29 只列 m7c3–m7c7 为可配 shim；当前 BootImage=$bootImageName，请确认配对后再定版。"
    }
    if ($rootImageName -ieq 'ios16-root30.img' -and $bootImageName -notin @('m2-m7c3.img', 'm2-m7c7.img', 'm2-m7c8.img', 'm2-m7c9.img')) {
        Write-Warning "M15 §3.4（17:12 快照）的 root30 配对矩阵只列 m7c3/m7c7/m7c8/m7c9；当前 BootImage=$bootImageName（m7c10/m7c11 等为之后新增）。若定版 docs/08 已记录该配对的实测/验收，可忽略本提示；否则请先确认。"
    }
    if ($rootImageName -ieq 'ios16-root30.img' -and $bootImageName -like 'm2-m7b*') {
        Write-Warning "M15 §3.4：m7bt 及更早（≤m7bs/m7bt）会回归慢启动且缺后续修复，禁止配 root30；当前 BootImage=$bootImageName，仅历史、不应用于交付。"
    }
    if ($rootImageName -notin @('ios16-root30.img', 'ios16-root29.img')) {
        Write-Warning "root '$rootImageName' 不在 M15 §3.4 配对表内；请人工确认与 $bootImageName 的配对及验收状态。"
    }

    # ---------- 步骤 3：只读校验源镜像 ----------
    Write-Host '[verify] 只读校验源镜像（Get-Item / Get-FileHash；不修改源文件）...'
    $rootInfo = Assert-SourceImage -Path $rootImageFull -Kind 'RootImage' -Entry $rootEntry
    Write-Host ("[ok] RootImage  {0}: size={1}; SHA-256={2}; MD5={3} — 与台账一致" -f $rootImageName, (Format-InvariantNumber $rootInfo.Size), $rootInfo.SHA256, $rootInfo.MD5)
    $bootInfo = Assert-SourceImage -Path $bootFull -Kind 'BootImage' -Entry $bootEntry
    Write-Host ("[ok] BootImage  {0}: size={1}; SHA-256={2}; MD5={3} — 与台账一致" -f $bootImageName, (Format-InvariantNumber $bootInfo.Size), $bootInfo.SHA256, $bootInfo.MD5)

    # ---------- 步骤 4：解析 allowlist / 单文件 ----------
    if ($rootIsFile) {
        $plan = Get-SingleFilePlan -FileFull $rootFull
        Write-Host ("[plan] 源模式: 单文件（仅打包 {0}；其余文件不扫描）" -f $plan.Entries[0].Rel)
    } else {
        $plan = Get-AllowlistPlan -RootFull $rootFull
        Write-Host ("[plan] 源模式: 目录（显式 allowlist 规则；不递归整个仓库）: {0}" -f $rootFull)
    }
    Write-Host ("[plan] 文本载荷: {0} 个文件, {1}" -f $plan.TextCount, (Format-ByteSize -Bytes $plan.TextBytes))
    foreach ($rs in @($plan.RuleStats)) {
        if ($rs.Count -gt 0) { Write-Host ("         + {0} ({1})" -f $rs.Display, $rs.Count) }
    }
    if ($plan.MissingOptional.Count -gt 0) {
        Write-Host ("[warn] 可选 allowlist 组未命中（不阻断；定版前确认是否需要补齐）: {0}" -f ($plan.MissingOptional -join ', '))
    }

    # 组装最终载荷（文本 + 2 镜像），并做目标路径冲突检查
    $payload = New-Object System.Collections.ArrayList
    $destSeen = @{}
    foreach ($t in @($plan.Entries)) {
        $destSeen[$t.Rel] = $true
        [void]$payload.Add([pscustomobject]@{
            Rel        = $t.Rel
            Kind       = 'Text'
            SourceFull = $t.SourceFull
            Bytes      = [int64]$t.Bytes
            SHA256     = $t.SHA256
            MD5        = $t.MD5
            Group      = $t.Group
        })
    }
    $bootRel = 'boot/' + $bootImageName
    $rootRel = 'images/' + $rootImageName
    foreach ($img in @(
        @{ Rel = $bootRel; Kind = 'Boot'; Src = $bootFull; Info = $bootInfo },
        @{ Rel = $rootRel; Kind = 'Root'; Src = $rootImageFull; Info = $rootInfo }
    )) {
        if ($destSeen.ContainsKey($img.Rel)) {
            throw "目标路径冲突：allowlist 文本已占用 '$($img.Rel)'；拒绝继续（请检查 images/README.md 或镜像文件名）。"
        }
        $destSeen[$img.Rel] = $true
        [void]$payload.Add([pscustomobject]@{
            Rel        = $img.Rel
            Kind       = $img.Kind
            SourceFull = $img.Src
            Bytes      = [int64]$img.Info.Size
            SHA256     = $img.Info.SHA256
            MD5        = $img.Info.MD5
            Group      = 'image'
        })
    }
    $payload = @(Sort-EntriesOrdinal -Entries @($payload))
    $payloadBytes = [int64]0
    foreach ($p in $payload) { $payloadBytes += [int64]$p.Bytes }

    # 配对 / kernel 文本
    if (-not [string]::IsNullOrWhiteSpace($kernelArg)) {
        $kernelDisplay = $kernelArg
        $kernelSourceNote = 'provided via -KernelVersion'
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$bootEntry['Kernel'])) {
        $kernelDisplay = [string]$bootEntry['Kernel']
        $kernelSourceNote = 'built-in ledger hint; confirm at final freeze and/or pass -KernelVersion to override'
    } else {
        $kernelDisplay = '（未指定 — 定版时填写；可传 -KernelVersion）'
        $kernelSourceNote = 'TBD — not provided'
    }
    if ($rootImageName -ieq 'ios16-root30.img') {
        $pairNote = 'root30：最终 root 候选；M15 §3.4 配对矩阵列 m7c3/m7c7/m7c8/m7c9（m7c3 首亮；m7c7 按键/电源/WiFi 扫描；m7c8 启动+19 AP+join 诊断），禁止 ≤m7bs/m7bt。m7c10/m7c11 等 M15 之后新增 shim 不在该快照内，配对与验收状态以定版 docs/08 及实测记录为准。'
    } elseif ($rootImageName -ieq 'ios16-root29.img') {
        $pairNote = 'root29：回退 root（不再作为最终候选）；M15 §3.4 列同谱系 m7c3、m7c4–m7c7；与 m7c7/m7c8 的直接配对须按定版 docs/08 与现场最小验收确认。'
    } else {
        $pairNote = '未内置该 root 的配对规则；请按 docs/08 定版与实测记录核对。'
    }

    # 分组统计（BUILD-INFO 用）
    $groupCounts = @{}
    foreach ($rs in @($plan.RuleStats)) {
        $g = [string]$rs.Group
        if (-not $groupCounts.ContainsKey($g)) { $groupCounts[$g] = 0 }
        $groupCounts[$g] = [int]$groupCounts[$g] + [int]$rs.Count
    }
    $groupSummaryLines = New-Object System.Collections.ArrayList
    foreach ($g in $script:GroupOrder) {
        if ($groupCounts.ContainsKey($g) -and ([int]$groupCounts[$g] -gt 0)) {
            [void]$groupSummaryLines.Add(('  - {0}: {1} file(s)' -f $script:GroupLabels[$g], [int]$groupCounts[$g]))
        }
    }
    $groupSummary = ($groupSummaryLines -join "`n")

    $missingOptionalLines = New-Object System.Collections.ArrayList
    if ($plan.Mode -eq 'single-file') {
        [void]$missingOptionalLines.Add('  （单文件模式：不做 allowlist 扫描，未包含的可选组不适用）')
    } elseif ($plan.MissingOptional.Count -eq 0) {
        [void]$missingOptionalLines.Add('  （无）')
    } else {
        foreach ($m in @($plan.MissingOptional)) { [void]$missingOptionalLines.Add('  - ' + $m) }
    }
    $missingOptional = ($missingOptionalLines -join "`n")

    # 清单文本（DryRun 时用于预览；REAL 时在复制校验后按实际输出重算）
    $manifestEntries = $payload
    $shaText = New-ManifestText -Entries $manifestEntries -Algorithm 'SHA256'
    $md5Text = New-ManifestText -Entries $manifestEntries -Algorithm 'MD5'
    $shaBytes = $script:Utf8NoBom.GetBytes($shaText)
    $md5Bytes = $script:Utf8NoBom.GetBytes($md5Text)
    $shaManifestSha = Get-BytesDigest -Bytes $shaBytes -Algorithm 'SHA256'
    $shaManifestMd5 = Get-BytesDigest -Bytes $shaBytes -Algorithm 'MD5'
    $md5ManifestSha = Get-BytesDigest -Bytes $md5Bytes -Algorithm 'SHA256'
    $md5ManifestMd5 = Get-BytesDigest -Bytes $md5Bytes -Algorithm 'MD5'

    if ($DryRun) {
        $now = Get-Date
        $ctx = @{
            VersionTag       = $VersionTag
            GeneratedLocal   = $now.ToString('yyyy-MM-ddTHH:mm:sszzz')
            GeneratedUtc     = $now.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
            SourceMode       = $(if ($plan.Mode -eq 'single-file') { 'single-file (-RootDir = one text file)' } else { 'directory (-RootDir = mirror root; explicit allowlist scan)' })
            RootRel          = $rootRel
            BootRel          = $bootRel
            RootSizeText     = Format-ByteSize -Bytes $rootInfo.Size
            RootSha          = $rootInfo.SHA256
            RootMd5          = $rootInfo.MD5
            RootSource       = [string]$rootEntry['Source']
            BootSizeText     = Format-ByteSize -Bytes $bootInfo.Size
            BootSha          = $bootInfo.SHA256
            BootMd5          = $bootInfo.MD5
            BootSource       = [string]$bootEntry['Source']
            KernelDisplay    = $kernelDisplay
            KernelSourceNote = $kernelSourceNote
            BootArgs         = $bootArgsText
            PairNote         = $pairNote
            TextCount        = $plan.TextCount
            TextBytesText    = Format-ByteSize -Bytes $plan.TextBytes
            PayloadCount     = $payload.Count
            PayloadBytesText = Format-ByteSize -Bytes $payloadBytes
            GroupSummary     = $groupSummary
            MissingOptional  = $missingOptional
            ShaEntries       = $payload.Count
            ShaManifestSha   = $shaManifestSha
            ShaManifestMd5   = $shaManifestMd5
            Md5Entries       = $payload.Count
            Md5ManifestSha   = $md5ManifestSha
            Md5ManifestMd5   = $md5ManifestMd5
        }
        $buildInfoText = New-BuildInfoText -Ctx $ctx

        Write-Host ''
        Write-Host '[dry-run] 将执行（REAL 模式）:'
        Write-Host ("  - 创建输出目录: {0}" -f $outFull)
        Write-Host ("  - 复制文本 {0} 个 + 镜像 2 个（root -> {1}; boot -> {2}），共 {3}" -f $plan.TextCount, $rootRel, $bootRel, (Format-ByteSize -Bytes $payloadBytes))
        Write-Host '  - 复制后对每个输出文件重算 SHA-256 + MD5，与期望值比对；不符则中止（不回滚、不删除）'
        Write-Host '  - 写入 SHA256SUMS、MD5SUMS（载荷范围；UTF-8 无 BOM、LF），再写 BUILD-INFO.txt'
        Write-Host ("  - 清单条目数: {0}; SHA256SUMS {1}; MD5SUMS {2}" -f $payload.Count, (Format-ByteSize -Bytes $shaBytes.Length), (Format-ByteSize -Bytes $md5Bytes.Length))
        Write-Host ''
        Write-Host '----- BEGIN BUILD-INFO.txt PREVIEW (DryRun; NOT written) -----'
        Write-Host $buildInfoText
        Write-Host '----- END BUILD-INFO.txt PREVIEW -----'
        Write-Host ''
        $previewLines = @($shaText -split "`n" | Where-Object { $_ -ne '' })
        Write-Host ("[dry-run] SHA256SUMS preview (first {0} of {1} entries; SHA-256={2}; MD5={3}):" -f ([Math]::Min(4, $previewLines.Count)), $previewLines.Count, $shaManifestSha, $shaManifestMd5)
        for ($i = 0; $i -lt [Math]::Min(4, $previewLines.Count); $i++) { Write-Host ('    ' + $previewLines[$i]) }
        if ($previewLines.Count -gt 4) {
            Write-Host '    ...'
            for ($i = $previewLines.Count - 2; $i -lt $previewLines.Count; $i++) {
                if ($i -ge 0) { Write-Host ('    ' + $previewLines[$i]) }
            }
        }
        $previewMd5 = @($md5Text -split "`n" | Where-Object { $_ -ne '' })
        Write-Host ("[dry-run] MD5SUMS preview (first 2 of {0} entries; SHA-256={1}; MD5={2}):" -f $previewMd5.Count, $md5ManifestSha, $md5ManifestMd5)
        for ($i = 0; $i -lt [Math]::Min(2, $previewMd5.Count); $i++) { Write-Host ('    ' + $previewMd5[$i]) }
        Write-Host ''
        Write-Host ("[dry-run] OK — 未创建目录、未写入任何文件；源镜像未被修改。若执行 REAL，将写入 1 个新目录 + {0} 个文件。" -f ($payload.Count + 3))
        Write-Host ("[dry-run] 目标输出目录（当前不存在/为空）: {0}" -f $outFull)
        return
    }

    # ---------- 步骤 5：REAL — 空间检查、创建新输出目录、复制 ----------
    $requiredBytes = $payloadBytes + 16MB
    Assert-FreeSpace -OutFull $outFull -RequiredBytes $requiredBytes

    Write-Host '[stage] 创建输出目录并复制载荷（不覆盖任何已存在文件）...'
    $script:OutputStarted = $true
    $script:OutputRoot = $outFull
    [void][System.IO.Directory]::CreateDirectory($outFull)
    if (-not (Test-Path -LiteralPath $outFull -PathType Container)) { throw "无法创建输出目录: $outFull" }

    foreach ($p in $payload) {
        $dst = Join-Path $outFull ($p.Rel.Replace('/', '\'))
        $dstDir = [System.IO.Path]::GetDirectoryName($dst)
        if (-not [string]::IsNullOrEmpty($dstDir)) { [void][System.IO.Directory]::CreateDirectory($dstDir) }
        if (Test-Path -LiteralPath $dst) { throw "目标文件已存在，拒绝覆盖: $dst" }
        Copy-Item -LiteralPath $p.SourceFull -Destination $dst -ErrorAction Stop
        if ($p.Kind -ne 'Text') {
            Write-Host ("[copy] {0} ({1})..." -f $p.Rel, (Format-ByteSize -Bytes $p.Bytes))
        }
    }
    Write-Host ("[copy] 文本 {0} 个文件 + 镜像 2 个 -> {1}" -f $plan.TextCount, $outFull)

    # ---------- 步骤 6：复制后复算（SHA-256 + MD5）并生成清单 ----------
    Write-Host '[verify] 复制后复算每个输出文件的 SHA-256 + MD5，并与期望值比对...'
    $actualEntries = New-Object System.Collections.ArrayList
    foreach ($p in $payload) {
        $dst = Join-Path $outFull ($p.Rel.Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) {
            throw "复制后缺少输出文件: $dst（已写入的部分输出保留在 $outFull；脚本不删除文件）"
        }
        $dstLen = [int64](Get-Item -LiteralPath $dst -Force).Length
        if ($dstLen -ne [int64]$p.Bytes) {
            throw ("复制后大小不一致: {0}`n  expected: {1} bytes`n  actual  : {2} bytes`n已写入的部分输出保留在 {3}（脚本不删除文件）。" -f $p.Rel, $p.Bytes, $dstLen, $outFull)
        }
        $dstSha = Get-FileHashHex -Path $dst -Algorithm 'SHA256'
        if ($dstSha -ne [string]$p.SHA256) {
            throw ("复制后 SHA256 不一致: {0}`n  expected: {1}`n  actual  : {2}`n已写入的部分输出保留在 {3}（脚本不删除文件）。" -f $p.Rel, $p.SHA256, $dstSha, $outFull)
        }
        $dstMd5 = Get-FileHashHex -Path $dst -Algorithm 'MD5'
        if ($dstMd5 -ne [string]$p.MD5) {
            throw ("复制后 MD5 不一致: {0}`n  expected: {1}`n  actual  : {2}`n已写入的部分输出保留在 {3}（脚本不删除文件）。" -f $p.Rel, $p.MD5, $dstMd5, $outFull)
        }
        [void]$actualEntries.Add([pscustomobject]@{
            Rel    = $p.Rel
            Kind   = $p.Kind
            Bytes  = $dstLen
            SHA256 = $dstSha
            MD5    = $dstMd5
            Group  = $p.Group
        })
        if ($p.Kind -ne 'Text') {
            Write-Host ("[verify] {0}: size/SHA-256/MD5 OK（源 == 复制件）" -f $p.Rel)
        }
    }
    Write-Host ("[verify] 全部载荷复制后复算通过: {0} files（文本 {1} + 镜像 2）" -f $actualEntries.Count, $plan.TextCount)

    # 清单从实际输出（已通过复算）生成
    $manifestEntries = @($actualEntries)
    $shaText = New-ManifestText -Entries $manifestEntries -Algorithm 'SHA256'
    $md5Text = New-ManifestText -Entries $manifestEntries -Algorithm 'MD5'
    $shaBytes = $script:Utf8NoBom.GetBytes($shaText)
    $md5Bytes = $script:Utf8NoBom.GetBytes($md5Text)
    $shaManifestSha = Get-BytesDigest -Bytes $shaBytes -Algorithm 'SHA256'
    $shaManifestMd5 = Get-BytesDigest -Bytes $shaBytes -Algorithm 'MD5'
    $md5ManifestSha = Get-BytesDigest -Bytes $md5Bytes -Algorithm 'SHA256'
    $md5ManifestMd5 = Get-BytesDigest -Bytes $md5Bytes -Algorithm 'MD5'

    $shaOut = Join-Path $outFull 'SHA256SUMS'
    $md5Out = Join-Path $outFull 'MD5SUMS'
    if ((Test-Path -LiteralPath $shaOut) -or (Test-Path -LiteralPath $md5Out)) {
        throw "目标清单文件已存在，拒绝覆盖: $shaOut / $md5Out"
    }
    [System.IO.File]::WriteAllBytes($shaOut, $shaBytes)
    [System.IO.File]::WriteAllBytes($md5Out, $md5Bytes)

    # ---------- 步骤 7：BUILD-INFO.txt 与接受记录 ----------
    $now = Get-Date
    $ctx = @{
        VersionTag       = $VersionTag
        GeneratedLocal   = $now.ToString('yyyy-MM-ddTHH:mm:sszzz')
        GeneratedUtc     = $now.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        SourceMode       = $(if ($plan.Mode -eq 'single-file') { 'single-file (-RootDir = one text file)' } else { 'directory (-RootDir = mirror root; explicit allowlist scan)' })
        RootRel          = $rootRel
        BootRel          = $bootRel
        RootSizeText     = Format-ByteSize -Bytes $rootInfo.Size
        RootSha          = $rootInfo.SHA256
        RootMd5          = $rootInfo.MD5
        RootSource       = [string]$rootEntry['Source']
        BootSizeText     = Format-ByteSize -Bytes $bootInfo.Size
        BootSha          = $bootInfo.SHA256
        BootMd5          = $bootInfo.MD5
        BootSource       = [string]$bootEntry['Source']
        KernelDisplay    = $kernelDisplay
        KernelSourceNote = $kernelSourceNote
        BootArgs         = $bootArgsText
        PairNote         = $pairNote
        TextCount        = $plan.TextCount
        TextBytesText    = Format-ByteSize -Bytes $plan.TextBytes
        PayloadCount     = $actualEntries.Count
        PayloadBytesText = Format-ByteSize -Bytes $payloadBytes
        GroupSummary     = $groupSummary
        MissingOptional  = $missingOptional
        ShaEntries       = $actualEntries.Count
        ShaManifestSha   = $shaManifestSha
        ShaManifestMd5   = $shaManifestMd5
        Md5Entries       = $actualEntries.Count
        Md5ManifestSha   = $md5ManifestSha
        Md5ManifestMd5   = $md5ManifestMd5
    }
    $buildInfoText = New-BuildInfoText -Ctx $ctx
    $buildInfoBytes = $script:Utf8NoBom.GetBytes($buildInfoText)
    $buildInfoPath = Join-Path $outFull 'BUILD-INFO.txt'
    if (Test-Path -LiteralPath $buildInfoPath) { throw "目标 BUILD-INFO.txt 已存在，拒绝覆盖: $buildInfoPath" }
    [System.IO.File]::WriteAllBytes($buildInfoPath, $buildInfoBytes)

    Write-Host ''
    Write-Host '================ Acceptance record ================'
    Write-Host ("[OK] RootImage  {0}  size={1}" -f $rootRel, (Format-InvariantNumber $rootInfo.Size))
    Write-Host ("     SHA-256 expected/actual: {0} / {1}" -f $rootEntry['SHA256'], $rootInfo.SHA256)
    Write-Host ("     MD5     expected/actual: {0} / {1}" -f $rootEntry['MD5'], $rootInfo.MD5)
    Write-Host ("[OK] BootImage  {0}  size={1}" -f $bootRel, (Format-InvariantNumber $bootInfo.Size))
    Write-Host ("     SHA-256 expected/actual: {0} / {1}" -f $bootEntry['SHA256'], $bootInfo.SHA256)
    Write-Host ("     MD5     expected/actual: {0} / {1}" -f $bootEntry['MD5'], $bootInfo.MD5)
    Write-Host ("[OK] Text payload: {0} files, {1} — 复制件 SHA-256 + MD5 全部与源侧期望值一致" -f $plan.TextCount, (Format-ByteSize -Bytes $plan.TextBytes))
    Write-Host ("[OK] SHA256SUMS : {0} entries, {1}; SHA-256={2}; MD5={3}" -f $actualEntries.Count, (Format-ByteSize -Bytes $shaBytes.Length), $shaManifestSha, $shaManifestMd5)
    Write-Host ("[OK] MD5SUMS    : {0} entries, {1}; SHA-256={2}; MD5={3}" -f $actualEntries.Count, (Format-ByteSize -Bytes $md5Bytes.Length), $md5ManifestSha, $md5ManifestMd5)
    Write-Host ("[OK] BUILD-INFO.txt : {0}" -f (Format-ByteSize -Bytes $buildInfoBytes.Length))
    Write-Host ''
    Write-Host ("[done] PACKAGE COMPLETE: {0}" -f $outFull)
    Write-Host '[done] 注意: BUILD-INFO.txt 仍含 [TODO]/[占位] 段，交付前必须填写；它不进入 SHA256SUMS/MD5SUMS，填写不会使载荷清单失效。'
    Write-Host '[done] 请按 M15 §6.3 复核门禁；如需公开包，须另行剔除 images/、boot/ 并重新生成清单（本脚本未实现）。'
}

# ============================================================================
# 7. 入口（错误处理：任何异常 -> 打印并 exit 1；不删除已写入内容）
# ============================================================================
$script:OutputStarted = $false
$script:OutputRoot = $null

try {
    Invoke-PackageRelease
} catch {
    Write-Host ''
    Write-Host ("[FAILED] " + $_.Exception.Message) -ForegroundColor Red
    if ($script:OutputStarted) {
        Write-Host ("[note] 已写入的部分输出保留在: {0}（本脚本不删除任何文件；请人工检查后换用新的 OutDir 重试）。" -f $script:OutputRoot) -ForegroundColor Yellow
    } else {
        Write-Host '[note] 未创建输出目录、未写入任何文件；源镜像未被修改。' -ForegroundColor Yellow
    }
    exit 1
}
