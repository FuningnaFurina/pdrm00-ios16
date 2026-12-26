# round26: wait for TWRP adb (user enters TWRP), optionally dump current (post-first-boot)
# sda11 data to D:\hackios-images\post-root25.img, then re-flash a fresh
# ios16-root25.img, verify md5, reboot bootloader, fastboot boot newest m2-m7b*.img
# (m2-m7br.img = k48 + sweetsample=SpringBoard,backboardd,lsd,installd,containermanagerd),
# capture serial to logs\serial-root26.txt. Log: logs\round26.log
$ErrorActionPreference = 'Stop'
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$fb  = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$log = "logs\round26.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$img = 'D:\hackios-images\ios16-root25.img'
$expect = (Get-FileHash $img -Algorithm MD5).Hash.ToLower()
Say ("image " + $img + " md5=" + $expect)
Say "waiting for adb (TWRP)..."
$online = @()
$d = @()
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
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'capture-when-present\.ps1' } | ForEach-Object {
    try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue; Say ("killed old capture pid=" + $_.ProcessId) } catch {}
}
Start-Sleep 2
# try to dump the current post-first-boot partition (17 GB) before reflashing (only if adb exec-out works)
$dump = 'D:\hackios-images\post-root25.img'
$test = 'logs\exectest.bin'
function Run-AdbDump($outFile, $countMb, $timeoutMs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = "/c `"$adb`" exec-out dd if=/dev/block/sda11 bs=1M count=$countMb 2>nul > `"$outFile`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $ok = $p.WaitForExit($timeoutMs)
    if (-not $ok) { try { $p.Kill() } catch {} ; Say ("adb dump timeout after " + $timeoutMs + " ms") }
    return $ok
}
if (-not (Test-Path $dump)) {
    Say "testing adb exec-out with 4 MiB..."
    if (Test-Path $test) { Remove-Item $test -Force }
    $null = Run-AdbDump $test 4 60000
    Start-Sleep 1
    $ts = 0; if (Test-Path $test) { $ts = (Get-Item $test).Length }
    Say ("exec-out test size=" + $ts)
    if ($ts -eq 4194304) {
        Say ("dumping sda11 -> " + $dump + " (16 GiB, may take ~10 min)...")
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Run-AdbDump $dump 16384 2400000
        $sw.Stop()
        $ds = 0; if (Test-Path $dump) { $ds = (Get-Item $dump).Length }
        Say ("dump done size=" + $ds + " in " + [math]::Round($sw.Elapsed.TotalSeconds,0) + " s")
        if ($ds -ne 17179869184) { Say ("dump size unexpected; removing bad dump"); Remove-Item $dump -Force -ErrorAction SilentlyContinue }
    } else {
        Say "exec-out not usable; skipping pre-flash dump"
    }
    if (Test-Path $test) { Remove-Item $test -Force -ErrorAction SilentlyContinue }
}
Say "flashing fresh root25..."
& python tools\flash-resume.py $img 0 logs\flash-root26.log 2>&1 | ForEach-Object { Say $_ }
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
powershell -NoProfile -ExecutionPolicy Bypass -File tools\capture-when-present.ps1 -Name root26 -WaitMin 30 -MaxSecs 2700 2>&1 | ForEach-Object { Say $_ }
Say "DONE"
