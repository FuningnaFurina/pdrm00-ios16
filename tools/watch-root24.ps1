# Watch round24 progress and exit at the first useful milestone so the agent gets woken:
#   AVW-MOBILE  : rectest attempt 1's avw root+mobile probes appear in logs\serial-root24.txt
#   DISPLAY-ON  : SWEET FB: display on
#   DONE        : round24.ps1 ended (flash/boot problem or capture timeout)
#   TIMEOUT     : 150 min without milestone
$root = 'C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00'
Set-Location $root
$log = Join-Path $root 'logs\round24.log'
$ser = Join-Path $root 'logs\serial-root24.txt'
$start = Get-Date
$deadline = $start.AddMinutes(150)
function ReadShared([string]$p) {
    $st = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
    try { $sr = New-Object IO.StreamReader($st); return $sr.ReadToEnd() } finally { if ($sr) { $sr.Close() }; $st.Close() }
}
while ((Get-Date) -lt $deadline) {
    $rl = ''
    if (Test-Path $log) { try { $rl = ReadShared $log } catch { $rl = '' } }
    if ($rl -match 'boot image:') { $boot = $true }
    if ($rl -match 'DONE') {
        $tail = ($rl -split "`n" | Where-Object { $_.Trim() } | Select-Object -Last 4) -join ' | '
        "DONE: $tail"
        exit 0
    }
    if (Test-Path $ser) {
        $ri = Get-Item $ser
        if ($ri.LastWriteTime -gt $start.AddSeconds(-10)) {
            $t = ''
            try { $t = ReadShared $ser } catch { $t = '' }
            if ($t -match 'SWEET FB: display on') { "DISPLAY-ON: serial=$($ri.Length) B"; exit 0 }
            if ($t -match 'avw: \[mobile\] AVAudioFile initForWriting') { "AVW-MOBILE: serial=$($ri.Length) B"; exit 0 }
        }
    }
    Start-Sleep 10
}
"TIMEOUT waiting for round24 milestones"
exit 1
