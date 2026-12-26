# round25: wait for TWRP adb (user enters TWRP), kill any old serial capture, flash
# ios16-root25.img (root24 + hal25: stdURL precreate hook removed; avw probe hint fixed),
# verify md5, reboot bootloader, fastboot boot newest m2-m7b*.img, capture serial to
# logs\serial-root25.txt. Log: logs\round25.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round25.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$img = 'D:\hackios-images\ios16-root25.img'
$expect = (Get-FileHash $img -Algorithm MD5).Hash.ToLower()
Say ("image " + $img + " md5=" + $expect)
Say "waiting for adb (TWRP)..."
$online = @()
$deadline = (Get-Date).AddMinutes(240)
while ((Get-Date) -lt $deadline) {
    $d = & $adb devices 2>$null
    $online = @($d | Where-Object { $_ -match '\trecovery\s*$' -or $_ -match '\tdevice\s*$' })
    if ($online.Count -gt 0) { break }
    Start-Sleep 3
}
Say ("adb: " + ($d -join ' | '))
if ($online.Count -eq 0) { Say "TIMEOUT waiting for TWRP adb"; exit 1 }
Say ("adb online: " + ($online -join ' | '))
# stop old serial captures holding COM13
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'capture-when-present\.ps1' } | ForEach-Object {
    try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue; Say ("killed old capture pid=" + $_.ProcessId) } catch {}
}
Start-Sleep 2
& python tools\flash-resume.py $img 0 logs\flash-root25.log 2>&1 | ForEach-Object { Say $_ }
if ($LASTEXITCODE -ne 0) { Say ("flash-resume failed exit=$LASTEXITCODE"); exit 1 }
Say "verifying md5..."
$md5 = & $adb shell "dd if=/dev/block/sda11 bs=1M count=16384 2>/dev/null | md5sum" 2>&1
Say ("device md5: " + ($md5 -join ' '))
if (-not (($md5 -join ' ') -match $expect)) { Say "MD5 MISMATCH - not booting"; exit 2 }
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
# prefer newest kernel: m7bz ... m7bn
$bootImg = $null
foreach ($s in @('m7bz','m7by','m7bx','m7bw','m7bv','m7bu','m7bt','m7bs','m7br','m7bq','m7bp','m7bo','m7bn')) {
    $p = "port\pdrm00\shim\m2-$s.img"
    if (Test-Path $p) { $bootImg = $p; break }
}
if (-not $bootImg) { $bootImg = 'port\pdrm00\shim\m2-m7bq.img' }
Say ("boot image: " + $bootImg)
$ErrorActionPreference = 'Continue'
& $fb boot $bootImg 2>&1 | ForEach-Object { Say $_ }
$ErrorActionPreference = 'Stop'
Say "starting serial capture"
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root25 -WaitMin 30 -MaxSecs 2700 2>&1 | ForEach-Object { Say $_ }
Say "DONE"
