# Build k46 (xnu 0160: PRIV_GLOBAL_PROC_INFO granted to sandbox priv) and boot image m7bo.
# Waits for tools/wait-run-retry.ps1 output in logs\xnu-0160-wait.log to contain a success run
# artifact, then: dl-kernel-parallel -> research\artifacts\k46\x -> WSL mk-touch3.sh m7bo ->
# Windows python make-r3-image.py -> port\pdrm00\shim\m2-m7bo.img. Log: logs\build-m7bo.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = 'logs\build-m7bo.log'
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$wlog = 'logs\xnu-0160-wait.log'
$deadline = (Get-Date).AddMinutes(300)
$ok = $false
while ((Get-Date) -lt $deadline) {
    if (Test-Path $wlog) {
        $t = Get-Content $wlog -Raw
        if ($t -match 'RUN=(\d+) SUCCESS') { $ok = $true; break }
        if ($t -match 'RUN=(\d+) FAILURE' -or $t -match 'TIMEOUT waiting') { Say "CI did not succeed; tail:"; Say ($t -split "`n" | Select-Object -Last 30 | Out-String); exit 2 }
    }
    Start-Sleep 20
}
if (-not $ok) { Say "timeout waiting for CI success in $wlog"; exit 1 }
$t = Get-Content $wlog -Raw
$null = $t -match 'ART=(\d+) NAME=xnu-kernel SIZE=(\d+)'
$art = $Matches[1]; $size = $Matches[2]
Say "artifact=$art size=$size"
$dest = Join-Path $root 'research\artifacts\k46'
New-Item -ItemType Directory -Force $dest | Out-Null
if (Test-Path "$dest\x") { Remove-Item "$dest\x" -Recurse -Force }
& powershell -NoProfile -ExecutionPolicy Bypass -File "$root\tools\dl-kernel-parallel.ps1" -ArtifactId $art -Total $size -Parts 8 -Dest $dest 2>&1 | ForEach-Object { Say $_ }
Say ("zip size: " + (Get-Item "$dest\xnu-kernel.zip").Length)
New-Item -ItemType Directory -Force "$dest\x" | Out-Null
& tar.exe -xf "$dest\xnu-kernel.zip" -C "$dest\x"
if ($LASTEXITCODE -ne 0) { Say "tar extract failed"; exit 3 }
Copy-Item "$dest\x\kernel.development.sweet" "$dest\kernel.development.sweet" -Force
Copy-Item "$dest\x\SHA256SUMS" "$dest\SHA256SUMS" -Force
$k = "$dest\x\kernel.development.sweet"
$h = (Get-FileHash $k -Algorithm SHA256).Hash.ToLower()
$md5 = (Get-FileHash $k -Algorithm MD5).Hash
Say ("kernel: " + (Get-Item $k).Length + " B sha256=" + $h + " md5=" + $md5)
Say ((Get-Content "$dest\x\SHA256SUMS" -Raw).Trim())
Say "building m7bo payload (WSL mk-touch3.sh)..."
& wsl -e bash -c "cd /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00 && KERNEL=research/artifacts/k46/kernel.development.sweet bash tools/wsl/mk-touch3.sh m7bo 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0'" 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\payload-m7bo.bin')) { Say "payload missing"; exit 4 }
Say ("payload: " + (Get-Item 'port\pdrm00\shim\payload-m7bo.bin').Length + " B")
Say "building boot image m2-m7bo.img..."
& python tools\make-r3-image.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-m7bo.bin --out port\pdrm00\shim\m2-m7bo.img --step 6 --delay 25 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\m2-m7bo.img')) { Say "boot image missing"; exit 5 }
Say ("m2-m7bo.img: " + (Get-Item 'port\pdrm00\shim\m2-m7bo.img').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\m2-m7bo.img' -Algorithm MD5).Hash)
Say "DONE"
