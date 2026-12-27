# Build k55 (xnu 0170: sweet_wifi W2b BHI first stage) and boot image m7bz.
# Downloads xnu-kernel artifact ART_ID_0170 -> research\artifacts\k55\x, WSL mk-touch3.sh m7bz
# (sweetusb/adsp/sound/mic/mic_path + sweet_wifi=4), Windows python make-r3-image.py -> port\pdrm00\shim\m2-m7bz.img.
# Log: logs\build-m7bz.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = 'logs\build-m7bz.log'
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$art = 'ART_ID_0170'; $size = 'ART_SIZE_0170'
Say "artifact=$art size=$size"
$dest = Join-Path $root 'research\artifacts\k55'
New-Item -ItemType Directory -Force $dest | Out-Null
if (Test-Path "$dest\x") { Remove-Item "$dest\x" -Recurse -Force }
if (Test-Path "$dest\xnu-kernel.zip") { Remove-Item "$dest\xnu-kernel.zip" -Force }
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
Say "building m7bz payload (WSL mk-touch3.sh)..."
$extra = 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=4'
& wsl -e bash -c "cd /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00 && KERNEL=research/artifacts/k55/kernel.development.sweet bash tools/wsl/mk-touch3.sh m7bz '$extra'" 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\payload-m7bz.bin')) { Say "payload missing"; exit 4 }
Say ("payload: " + (Get-Item 'port\pdrm00\shim\payload-m7bz.bin').Length + " B")
Say "building boot image m2-m7bz.img..."
& python tools\make-r3-image.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-m7bz.bin --out port\pdrm00\shim\m2-m7bz.img --step 6 --delay 25 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\m2-m7bz.img')) { Say "boot image missing"; exit 5 }
Say ("m2-m7bz.img: " + (Get-Item 'port\pdrm00\shim\m2-m7bz.img').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\m2-m7bz.img' -Algorithm MD5).Hash)
Say "DONE"
