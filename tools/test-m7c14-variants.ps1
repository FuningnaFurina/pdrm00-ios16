# test-m7c14-variants.ps1 -- when the phone enters TWRP, boot the k69 variant images one by one
# (m7c14 reproduce, then va/vb/vc/vd), pre-arming fast-serial-capture before each fastboot boot.
# A crashing variant returns to TWRP automatically, so the next one can run unattended.
# Stops at the first variant that reaches W3 DONE (kernel boot works) -- then the phone sits in iOS.
# Log: logs\variants-run.log
param(
    [int]$WaitTwrpMin = 720,
    [int]$CaptureWaitSecs = 40,
    [int]$CaptureMaxSecs = 75,
    [string[]]$Skip = @(),
    [string]$SkipCsv = ''
)
$ErrorActionPreference = 'Continue'
if ($SkipCsv) { $Skip = @($SkipCsv -split ',') }
$Skip = @($Skip | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$fb  = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\fastboot.exe'
$log = Join-Path $root 'logs\variants-run.log'
function Say($m) { $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*fast-serial-capture.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
function Get-AdbState {
    $out = & $adb devices 2>$null
    foreach ($l in $out) { if ($l -match '^\S+\s+(recovery|device|sideload|bootloader)\s*$') { return $Matches[1] } }
    return ''
}
function Wait-Twrp([int]$TimeoutSec) {
    $dl = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $dl) {
        if ((Get-AdbState) -eq 'recovery') { return $true }
        Start-Sleep -Milliseconds 1500
    }
    return $false
}
$tests = [ordered]@{
    m7c14 = 'port\pdrm00\shim\m2-m7c14.img'
    va    = 'port\pdrm00\shim\m2-va.img'
    vb    = 'port\pdrm00\shim\m2-vb.img'
    ve    = 'port\pdrm00\shim\m2-ve.img'
    vf    = 'port\pdrm00\shim\m2-vf.img'
    vc    = 'port\pdrm00\shim\m2-vc.img'
    vd    = 'port\pdrm00\shim\m2-vd.img'
    vg    = 'port\pdrm00\shim\m2-vg.img'
}
Say ("waiting for TWRP (up to $WaitTwrpMin min)...")
if (-not (Wait-Twrp ($WaitTwrpMin * 60))) { Say 'TIMEOUT waiting for TWRP'; exit 2 }
$results = @()
foreach ($name in $tests.Keys) {
    if ($Skip -contains $name) { continue }
    $img = Join-Path $root $tests[$name]
    if (-not (Test-Path $img)) { Say "missing image $img"; continue }
    Say "=== variant $name : waiting TWRP"
    if (-not (Wait-Twrp 900)) { Say "$name : TWRP not available, stop"; break }
    $ser = "logs\serial-$name-r2.txt"
    Remove-Item (Join-Path $root $ser), (Join-Path $root ($ser + '.cap.log')) -ErrorAction SilentlyContinue
    Say "$name : adb reboot bootloader"
    & $adb reboot bootloader | Out-Null
    $fok = $false
    $dl = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $dl) {
        $fo = & $fb devices 2>$null
        if ($fo -match 'fastboot') { $fok = $true; break }
        Start-Sleep -Milliseconds 700
    }
    if (-not $fok) { Say "$name : fastboot device did not appear"; break }
    $cap = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'tools\fast-serial-capture.ps1'),'-OutFile',$ser,'-WaitSec',$CaptureWaitSecs,'-MaxSecs',$CaptureMaxSecs) -WindowStyle Hidden -PassThru
    Start-Sleep -Milliseconds 1500
    Say "$name : fastboot boot $img"
    $bootOut = & $fb boot $img 2>&1 | Out-String
    $bootRc = $LASTEXITCODE
    Say "$name : fastboot rc=$bootRc"
    Say ("$name : fastboot boot: " + ($bootOut.Trim() -replace '\s+',' '))
    $t0 = Get-Date
    $capDeadline = $t0.AddSeconds($CaptureWaitSecs + $CaptureMaxSecs + 20)
    while (-not $cap.HasExited -and (Get-Date) -lt $capDeadline) { Start-Sleep -Milliseconds 1000 }
    if (-not $cap.HasExited) { try { $cap.Kill() } catch {}; Say "$name : capture still running, killed" }
    $bytes = 0
    $txt = ''
    $full = Join-Path $root $ser
    if (Test-Path $full) { $bytes = (Get-Item $full).Length; $txt = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8) }
    $w3 = $txt.Contains('SWEET WIFI: W3 DONE')
    $sb = $txt.Contains('SpringBoard')
    Say ("$name : serial=$bytes bytes W3DONE=$w3 SpringBoard=$sb")
    Start-Sleep -Seconds 5
    $state = Get-AdbState
    if ($state -eq 'recovery') {
        Say "$name : OUTCOME CRASH->TWRP"
        $results += "$name=CRASH"
        Start-Sleep -Seconds 2
    } elseif ($w3 -or $sb -or $state -eq 'device') {
        Say "$name : OUTCOME BOOTED (iOS)"
        $results += "$name=BOOTED"
        Say 'stopping: first booting variant found'
        break
    } else {
        Say "$name : no recovery yet, waiting up to 100s for TWRP..."
        if (Wait-Twrp 100) { Say "$name : OUTCOME CRASH (late)->TWRP"; $results += "$name=CRASH" }
        else { Say "$name : OUTCOME BOOTED? (no W3 marker, no recovery)"; $results += "$name=BOOTED?"; break }
    }
}
Say ("SUMMARY: " + ($results -join ' | '))
