# round21: wait for TWRP adb (user enters TWRP), flash ios16-root21.img (root20 + re-patched VoiceMemos + new libvmhook
# libvmhook injection + Recordings dirs), verify md5, reboot bootloader, fastboot boot m2-m7bj.img,
# capture serial to logs\serial-root21.txt. Log: logs\round21.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round21.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
Say "waiting for adb (TWRP)..."
$online = @()
$deadline = (Get-Date).AddMinutes(180)
while ((Get-Date) -lt $deadline) {
    $d = & $adb devices 2>$null
    $online = @($d | Where-Object { $_ -match '\t(recovery|sideload)\s*$' -or $_ -match '\tdevice\s*$' })
    if ($online.Count -gt 0) { break }
    Start-Sleep 3
}
Say ("adb: " + ($d -join ' | '))
if ($online.Count -eq 0) { Say "TIMEOUT waiting for TWRP adb"; exit 1 }
Say ("adb online: " + ($online -join ' | '))
& python tools\flash-resume.py D:\hackios-images\ios16-root21.img 0 logs\flash-root21.log 2>&1 | ForEach-Object { Say $_ }
if ($LASTEXITCODE -ne 0) { Say ("flash-resume failed exit=$LASTEXITCODE"); exit 1 }
Say "verifying md5..."
$md5 = & $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum" 2>&1
Say ("device md5: " + ($md5 -join ' '))
if (-not (($md5 -join ' ') -match 'd3f97e41732db7e0785b6a57129cc950')) { Say "MD5 MISMATCH - not booting"; exit 2 }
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
& $fb boot port\pdrm00\shim\m2-m7bj.img 2>&1 | ForEach-Object { Say $_ }
$ErrorActionPreference = 'Stop'
Say "starting serial capture"
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root21 -WaitMin 30 -MaxSecs 2700 2>&1 | ForEach-Object { Say $_ }
Say "DONE"



