# round29w5: boot m2-m7by.img (k53: 0168 sweet_wifi W2b chip_prepare; sweet_wifi=3) on the current root29 disk.
# Waits for TWRP adb, reboots to bootloader, boots port\pdrm00\shim\m2-m7by.img, captures serial
# to logs\serial-root29w5.txt (1800 s). No flashing.
# Look for: "SWEET WIFI: W2b prep DONE: the chip is prepared and back in PBL" (or "W2b prep failed"),
# plus W1/W2a regression lines, key events "SWEET KEYS: key=1 down=1" followed by down=0,
# and "SWEET FB: display off" (0166 + W2b in one run, if the user presses keys).
# Log: logs\round29w5.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round29w5.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$bootImg = 'port\pdrm00\shim\m2-m7by.img'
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
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root29w5 -WaitMin 30 -MaxSecs 1800 2>&1 | ForEach-Object { Say $_ }
Say "DONE"
