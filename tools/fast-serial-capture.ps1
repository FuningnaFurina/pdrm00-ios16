# fast-serial-capture.ps1 -- pre-arm before `fastboot boot`: polls for the HakiOS USB CDC-ACM gadget
# (VID_1209/PID_0001, kernel patch 0143) and opens it within ~100 ms in this same process, then
# streams the kernel console to -OutFile. Tolerates the device rolling over (disconnect) mid-read.
# Usage (Windows PowerShell 5.1): powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\fast-serial-capture.ps1 -OutFile logs\serial-x.txt
param(
    [string]$OutFile = 'logs\serial-fast.txt',
    [string]$Port = '',
    [int]$WaitSec = 180,
    [int]$MaxSecs = 1800,
    [int]$Baud = 115200
)
$ErrorActionPreference = 'Continue'
function Log($m) { Add-Content -Path ($OutFile + '.cap.log') -Value ("[{0:HH:mm:ss.fff}] {1}" -f (Get-Date), $m) -Encoding UTF8 }
function Find-Port {
    $pnp = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USB\VID_1209&PID_0001*' } | Select-Object -First 1
    if ($pnp) {
        $com = ([regex]::Match($pnp.FriendlyName, 'COM\d+')).Value
        if ($com) { return $com }
    }
    return $null
}
$deadline = (Get-Date).AddSeconds($WaitSec)
$sp = $null
Log ("armed: wait=${WaitSec}s max=${MaxSecs}s port='$Port'")
while ((Get-Date) -lt $deadline -and -not $sp) {
    $cands = @()
    if ($Port) { $cands += $Port }
    foreach ($n in [System.IO.Ports.SerialPort]::GetPortNames()) { if ($cands -notcontains $n) { $cands += $n } }
    $p = Find-Port
    if ($p -and ($cands -notcontains $p)) { $cands = @($p) + $cands }
    foreach ($c in $cands) {
        if ($c -eq 'COM3' -or $c -eq 'COM4') { continue }
        $try = New-Object System.IO.Ports.SerialPort $c, $Baud, 'None', 8, 'One'
        $try.ReadTimeout = 200; $try.WriteTimeout = 200; $try.DtrEnable = $true; $try.RtsEnable = $true
        try {
            $try.Open()
            $sp = $try
            Log ("opened $c")
            break
        } catch {
            try { $try.Dispose() } catch {}
        }
    }
    if (-not $sp) { Start-Sleep -Milliseconds 100 }
}
if (-not $sp) { Log 'TIMEOUT: no port opened'; exit 2 }
$stream = [System.IO.File]::Open($OutFile, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
$enc = [System.Text.Encoding]::UTF8
$buf = New-Object byte[] 4096
$stopAt = (Get-Date).AddSeconds($MaxSecs)
$total = 0
try {
    while ((Get-Date) -lt $stopAt) {
        try {
            $n = $sp.BytesToRead
            if ($n -gt 0) {
                if ($n -gt $buf.Length) { $n = $buf.Length }
                $got = $sp.Read($buf, 0, $n)
                if ($got -gt 0) { $stream.Write($buf, 0, $got); $stream.Flush(); $total += $got }
            } else { Start-Sleep -Milliseconds 30 }
        } catch {
            Log ("read exception after $total bytes: " + $_.Exception.Message)
            Start-Sleep -Milliseconds 200
            if (-not $sp.IsOpen) { Log 'port closed by device'; break }
        }
    }
} finally {
    Log ("exit: total=$total bytes")
    try { $stream.Close() } catch {}
    try { if ($sp.IsOpen) { $sp.Close() } } catch {}
}
