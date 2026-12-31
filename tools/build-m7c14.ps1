# Build k69 (xnu + 0188 + 0189 + 0190 + 0191 + 0192 + 0193 + 0194 + 0195 + 0196 + TKIP ath11k object) and boot image m7c14.
# Tests: BT W2 (sweetbt=6 + sweetinject libsweet-bt.dylib), camera C1 read-only (sweetcam=1), GPU G0+G1 read-only (sweetgpu=3), WiFi TKIP join (already joined in m7c13).
# Downloads xnu-kernel artifact 18336641579 (size 71402924) -> research\artifacts\k69\x, Windows python mkpayload.py + make-r3-offline.py.
# Log: logs\build-m7c14.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = 'logs\build-m7c14.log'
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$art = '18336641579'; $size = '71402924'
Say "artifact=$art size=$size"
$dest = Join-Path $root 'research\artifacts\k69'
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
Say "building m7c14 payload (Windows python mkpayload.py)"
$extra = 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a sweetht=3 sweetbt=6 sweetbtlog=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool sweetcam=1 sweetgpu=3'
$cmd = "debug=0xc serial=3 cpus=6 keepsyms=1 -enable_kprintf_spam -noprogress rd=ufsroot0 unentitled_ios_sim_launch=1 ignition_level=1 wdt_test=no_user_checkin ufsrw=1 rootrw=1 launchd_unsecure_cache=1 wdt=-1 sweetfb_noconsole=1 sweetfb_hz=30 sweetlog=1 sweettouchdelay=20 sweetbattery=1 $extra"
& python ref-tools\mkpayload.py "research\artifacts\k69\kernel.development.sweet" port\pdrm00\adt\pdrm00.adt port\pdrm00\shim\payload-m7c14.bin --cmdline $cmd 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\payload-m7c14.bin')) { Say "payload missing"; exit 4 }
Say ("payload: " + (Get-Item 'port\pdrm00\shim\payload-m7c14.bin').Length + " B")
Say "building boot image m2-m7c14.img..."
& python tools\make-r3-offline.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-m7c14.bin --out port\pdrm00\shim\m2-m7c14.img --step 6 --delay 25 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\m2-m7c14.img')) { Say "boot image missing"; exit 5 }
Say ("m2-m7c14.img: " + (Get-Item 'port\pdrm00\shim\m2-m7c14.img').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\m2-m7c14.img' -Algorithm MD5).Hash)
Say "DONE"
