# Build m7c4n: same k59 kernel as m7c4 (0181+0182) but WITHOUT the WiFi probe (no sweet_wifi boot arg).
# Test purpose: isolate whether the volume-up GPIO6 latch/hang comes from the WiFi probe (0164/0165)
# or from 0166 (SPMI observer lock / key debounce).
# Reuses research\artifacts\k59\kernel.development.sweet (no download).
# Log: logs\build-m7c4n.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = 'logs\build-m7c4n.log'
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$k = 'research\artifacts\k59\kernel.development.sweet'
if (-not (Test-Path $k)) { Say "kernel missing: $k"; exit 1 }
Say ("kernel: " + (Get-Item $k).Length + " B sha256=" + (Get-FileHash $k -Algorithm SHA256).Hash.ToLower())
Say "building m7c4n payload (WSL mk-touch3.sh, no sweet_wifi)..."
$extra = 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0'
& wsl -e bash -c "cd /mnt/c/Users/Elysia/Documents/deepseek-harness/default-workspace/hackios-pdrm00 && sed -i 's/\r$//' tools/wsl/mk-touch3.sh && KERNEL=research/artifacts/k59/kernel.development.sweet bash tools/wsl/mk-touch3.sh m7c4n '$extra'" 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\payload-m7c4n.bin')) { Say "payload missing"; exit 4 }
Say ("payload: " + (Get-Item 'port\pdrm00\shim\payload-m7c4n.bin').Length + " B")
Say "building boot image m2-m7c4n.img..."
& python tools\make-r3-image.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-m7c4n.bin --out port\pdrm00\shim\m2-m7c4n.img --step 6 --delay 25 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\m2-m7c4n.img')) { Say "boot image missing"; exit 5 }
Say ("m2-m7c4n.img: " + (Get-Item 'port\pdrm00\shim\m2-m7c4n.img').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\m2-m7c4n.img' -Algorithm MD5).Hash)
Say "DONE"
