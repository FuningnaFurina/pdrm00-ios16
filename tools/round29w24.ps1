# round29w24: boot m2-m7c14.img (k69: + 0192 camera C1, 0193/0194 GPU G0/G1, 0195/0196 BT W2) on root31 disk (root30 + libsweet-bt.dylib + aw8697_haptic.bin).
# Waits for TWRP adb, reboots to bootloader, boots port\pdrm00\shim\m2-m7c14.img, captures serial
# to logs\serial-root29w24.txt (1800 s). No flashing.
# Look for: "SWEET BT:", "sweet-bt:", "SweetBluetooth", "SWEET CAM:", "SWEET GPU:", "SWEET ADRENO:", "sweet-bt:" (injected), "mid:"
# Log: logs\round29w24.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round29w24.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$bootImg = 'port\pdrm00\shim\m2-m7c14.img'
if (-not (Test-Path $bootImg)) { Say "boot image missing: $bootImg"; exit 1 }
Say ("boot image: " + $bootImg + " md5=" + (Get-FileHash $bootImg -Algorithm MD5).Hash)
Say "waiting for adb (TWRP)..."
$online = @()
$d = @()
$deadline = (Get-Date).AddMinutes(480)
while ((Get-Date) -lt $deadline) {
    $d = & $adb devices 2>$null
    $online = @($d | Where-Object { $_ -match '\trecovery\s*$' -or $_ -match '\tdevice\s*$' })
    if ($online.Count -gt 0) { break }
    Start-Sleep 3
}
Say ("adb: " + ($d -join ' | '))
if ($online.Count -eq 0) { Say "TIMEOUT waiting for TWRP adb"; exit 1 }
Say ("adb online: " + ($online -join ' | '))
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'capture-when-present\.ps1' } | ForEach-Object {
    try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue; Say ("killed old capture pid=" + $_.ProcessId) } catch {}
}
Start-Sleep 2
Say "rebooting to bootloader..."
& $adb reboot bootloader 2>&1 | Out-Null
$f = @()
$deadline = (Get-Date).AddMinutes(5)
while ((Get-Date) -lt $deadline) {
    $f = & $fb devices 2>$null
    if ($f -match 'fastboot') { break }
    Start-Sleep 2
}
Say ("fastboot: " + ($f -join ' | '))
$ErrorActionPreference = 'Continue'
& $fb boot $bootImg 2>&1 | ForEach-Object { Say $_ }
$ErrorActionPreference = 'Stop'
Say "starting serial capture"
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root29w24 -WaitMin 30 -MaxSecs 1800 2>&1 | ForEach-Object { Say $_ }
Say "DONE"
