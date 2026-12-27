param(
    [string]$Out = 'D:\hackios-images\post-root26.img',
    [string]$Log = 'logs\dump-root26.log'
)
# Chunked dd+pull dump of sda11 (userdata) while phone is in TWRP.
# TWRP adb exec-out stream stalls after ~500MB, so do 512MiB device-dd to /tmp + adb pull per chunk.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Core
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
$dir = Split-Path $Out -Parent
$tmp = Join-Path $dir 'post26chunk.bin'
$chunkMB = 512
$totalMB = 16384
$parts = [int]($totalMB / $chunkMB)
if (-not (Test-Path $Log)) { Set-Content -Path $Log -Value '' }
function log([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Add-Content -Path $Log -Value $line
    Write-Output $line
}
function adb_quiet([string[]]$a) {
    # adb writes progress to stderr; with $ErrorActionPreference='Stop' a 2>&1 redirect
    # turns that into a terminating NativeCommandError, so relax EAP just for the call.
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $adb @a 2>&1 | Out-Null } finally { $ErrorActionPreference = $old }
}
if (Test-Path $Out) { Remove-Item $Out -Force }
$fs = [IO.File]::Open($Out, 'Create', 'Write', 'None')
try {
    for ($i = 0; $i -lt $parts; $i++) {
        $skip = $i * $chunkMB
        $ok = $false
        for ($try = 1; $try -le 3 -and -not $ok; $try++) {
            $t0 = Get-Date
            adb_quiet @('shell', "dd if=/dev/block/sda11 bs=1M skip=$skip count=$chunkMB of=/tmp/chunk.bin 2>/dev/null; sync; ls -l /tmp/chunk.bin")
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
            adb_quiet @('pull', '/tmp/chunk.bin', $tmp)
            $sz = if (Test-Path $tmp) { (Get-Item $tmp).Length } else { -1 }
            if ($sz -eq ($chunkMB * 1MB)) {
                $in = [IO.File]::OpenRead($tmp)
                try { $in.CopyTo($fs) } finally { $in.Close() }
                Remove-Item $tmp -Force
                $ok = $true
                log ("chunk {0}/{1} ok total={2:N0} {3}s" -f ($i + 1), $parts, $fs.Length, [int]((Get-Date) - $t0).TotalSeconds)
            } else {
                log ("chunk {0} try {1} FAILED size={2}" -f ($i + 1), $try, $sz)
                Remove-Item $tmp -Force -ErrorAction SilentlyContinue
                Start-Sleep 2
            }
        }
        if (-not $ok) { throw "chunk $i failed after retries" }
    }
} finally {
    $fs.Close()
}
adb_quiet @('shell', 'rm -f /tmp/chunk.bin')
log ("DONE size={0:N0}" -f (Get-Item $Out).Length)
