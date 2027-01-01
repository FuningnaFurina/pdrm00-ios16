# Build boot image m7c16: same k72 kernel as m7c15 (xnu + 0188..0196 + 0199 + TKIP ath11k object),
# but the cmdline injects a second dylib (libsweet-probe.dylib) into Preferences (Settings) and adds
# Preferences to sweetnull so the probe's stderr reaches the serial log.
# Uses the kernel already downloaded at research\artifacts\k72\x\kernel.development.sweet (no download).
# Log: logs\build-m7c16.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = 'logs\build-m7c16.log'
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$k = "$root\research\artifacts\k72\x\kernel.development.sweet"
if (-not (Test-Path $k)) { Say "kernel missing: $k"; exit 2 }
$h = (Get-FileHash $k -Algorithm SHA256).Hash.ToLower()
$md5 = (Get-FileHash $k -Algorithm MD5).Hash
Say ("kernel: " + (Get-Item $k).Length + " B sha256=" + $h + " md5=" + $md5)
Say "building m7c16 payload (Windows python mkpayload.py)"
$extra = 'sweetusb=3 sweetadsp=1 sweet_sound=4 sweet_mic=4 sweet_mic_path=0 sweet_wifi=6 wifi_bdf_phone=1 wifi_station=1 wifi_mac=00:03:7f:12:bb:9a sweetht=3 sweetbt=6 sweetbtlog=1 sweetbtdiag=1 sweetinject=/usr/local/lib/libsweet-bt.dylib:bluetoothd,BlueTool;/usr/local/lib/libsweet-probe.dylib:Preferences sweetnull=backboardd,SpringBoard,bluetoothd,BlueTool,Preferences'
$cmd = "debug=0xc serial=3 cpus=6 keepsyms=1 -enable_kprintf_spam -noprogress rd=ufsroot0 unentitled_ios_sim_launch=1 ignition_level=1 wdt_test=no_user_checkin ufsrw=1 rootrw=1 launchd_unsecure_cache=1 wdt=-1 sweetfb_noconsole=1 sweetfb_hz=30 sweetlog=1 sweettouchdelay=20 sweetbattery=1 $extra"
Say ("cmdline length: " + $cmd.Length)
& python ref-tools\mkpayload.py $k port\pdrm00\adt\pdrm00.adt port\pdrm00\shim\payload-m7c16.bin --cmdline $cmd 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\payload-m7c16.bin')) { Say "payload missing"; exit 4 }
Say ("payload: " + (Get-Item 'port\pdrm00\shim\payload-m7c16.bin').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\payload-m7c16.bin' -Algorithm MD5).Hash)
Say "building boot image m2-m7c16.img..."
& python tools\make-r3-offline.py --template backup-pdrm00\bk\recovery-current-TWRP.img --ramdisk port\pdrm00\shim\payload-m7c16.bin --out port\pdrm00\shim\m2-m7c16.img --step 6 --delay 25 2>&1 | ForEach-Object { Say $_ }
if (-not (Test-Path 'port\pdrm00\shim\m2-m7c16.img')) { Say "boot image missing"; exit 5 }
Say ("m2-m7c16.img: " + (Get-Item 'port\pdrm00\shim\m2-m7c16.img').Length + " B md5 " + (Get-FileHash 'port\pdrm00\shim\m2-m7c16.img' -Algorithm MD5).Hash)
Say "DONE"
