# round31: flash ios16-root31.img (= root30 + /usr/local/lib/libsweet-bt.dylib + /fw/aw8697_haptic.bin) via TWRP adb,
# verify md5, boot m2-m7c14.img (k69: + 0192 camera C1, 0193/0194 GPU G0/G1, 0195/0196 BT W2), capture serial to logs\serial-root31.txt.
# Look for: "SWEET BT: ... step 6", "sweet-bt:" / "SweetBluetooth", "SWEET CAM:", "SWEET GPU:", "SWEET ADRENO:", "mid:", "Handshake".
# Log: logs\round31.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round31.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$img = 'D:\hackios-images\ios16-root31.img'
$expect = (Get-FileHash $img -Algorithm MD5).Hash.ToLower()
Say ("image " + $img + " md5=" + $expect + " (want 79e9b008952127f7946e57c2bf753142)")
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
Say "flashing root31..."
& python tools\flash-resume.py $img 0 logs\flash-root31.log 2>&1 | ForEach-Object { Say $_ }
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
$bootImg = 'port\pdrm00\shim\m2-m7c14.img'
Say ("boot image: " + $bootImg + " md5=" + (Get-FileHash $bootImg -Algorithm MD5).Hash + " (want BFD0B106D0B400EB8F3010B72D476430)")
$ErrorActionPreference = 'Continue'
& $fb boot $bootImg 2>&1 | ForEach-Object { Say $_ }
$ErrorActionPreference = 'Stop'
Say "starting serial capture"
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root31 -WaitMin 30 -MaxSecs 1800 2>&1 | ForEach-Object { Say $_ }
Say "DONE"
