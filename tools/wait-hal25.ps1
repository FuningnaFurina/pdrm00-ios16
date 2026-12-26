# Wait for hal run for commit 11bdb485 (vmhook precreate output file hook), download the artifact,
# install out/* into research\artifacts\hal\out (incl. libvmhook.dylib). Log: logs\hal25-watch.log
$ErrorActionPreference = "Stop"
$repo = "C:\Users\Elysia\Documents\deepseek-harness\default-workspace\hackios-pdrm00"
Set-Location $repo
$log = Join-Path $repo "logs\hal25-watch.log"
function Say($m) { $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m; $line | Tee-Object -FilePath $log -Append }
if (Test-Path $log) { Remove-Item $log }
$tok = $null
foreach ($p in @("$env:USERPROFILE\.gh-token", "$env:TEMP\gh-token.txt")) {
    if (Test-Path $p) { $t = (Get-Content $p -Raw).Trim(); if ($t) { $tok = $t; break } }
}
if (-not $tok) { throw "no GitHub token" }
$h = @{ Authorization = "Bearer $tok"; "User-Agent" = "dsh"; Accept = "application/vnd.github+json" }
$want = "11bdb485c993faf1112cc9353b8dd37d04ddd661"
$run = $null
$deadline = (Get-Date).AddMinutes(75)
while ((Get-Date) -lt $deadline) {
    $r = Invoke-RestMethod -Uri "https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/workflows/hal.yml/runs?per_page=8" -Headers $h
    $run = $r.workflow_runs | Where-Object { $_.head_sha -eq $want } | Select-Object -First 1
    if (-not $run) {
        Say "no run yet; dispatch hal.yml"
        $body = @{ ref = "main" } | ConvertTo-Json -Compress
        try { $null = Invoke-RestMethod -Uri "https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/workflows/hal.yml/dispatches" -Headers $h -Method Post -Body $body -ContentType "application/json" } catch { Say ("dispatch error: " + $_.Exception.Message) }
        Start-Sleep 20
        continue
    }
    Say ("run #{0} id={1} attempt={2} {3} {4}" -f $run.run_number, $run.id, $run.run_attempt, $run.status, $run.conclusion)
    if ($run.status -eq "completed") {
        if ($run.conclusion -eq "success") { break }
        # check starvation (queued job cancelled with 0 steps, no runner)
        $jobs = Invoke-RestMethod -Uri ("https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/runs/{0}/attempts/{1}/jobs" -f $run.id, $run.run_attempt) -Headers $h
        $starved = $true
        foreach ($jb in $jobs.jobs) {
            $steps = 0
            if ($jb.steps) { $steps = @($jb.steps).Count }
            if ($jb.conclusion -ne "cancelled" -or $steps -gt 0 -or $jb.runner_name) { $starved = $false }
        }
        if ($starved) {
            Say ("run #{0} starved (no runner); rerun" -f $run.run_number)
            try { $null = Invoke-RestMethod -Uri ("https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/runs/{0}/rerun" -f $run.id) -Headers $h -Method Post -Body '{}' -ContentType "application/json" } catch { Say ("rerun error: " + $_.Exception.Message) }
            Start-Sleep 25
            continue
        }
        Say ("RUN FAILED: {0}" -f $run.conclusion)
        foreach ($jb in $jobs.jobs) {
            Say ("JOB {0} {1}/{2} runner={3}" -f $jb.name, $jb.status, $jb.conclusion, $jb.runner_name)
            if ($jb.steps) { foreach ($s in $jb.steps) { if ($s.conclusion -ne "success") { Say ("  STEP {0} {1} {2}/{3}" -f $s.number, $s.name, $s.status, $s.conclusion) } } }
        }
        exit 2
    }
    Start-Sleep 20
}
if (-not $run -or $run.status -ne "completed" -or $run.conclusion -ne "success") { Say "GIVE UP waiting for the run"; exit 1 }
$arts = Invoke-RestMethod -Uri ("https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/runs/{0}/artifacts" -f $run.id) -Headers $h
$art = $arts.artifacts | Where-Object { $_.name -eq "hakios-audio" } | Select-Object -First 1
if (-not $art) { Say "no hakios-audio artifact"; exit 3 }
Say ("artifact {0} ({1} B)" -f $art.id, $art.size_in_bytes)
$zip = Join-Path $env:TEMP ("hal-{0}.zip" -f $art.id)
if (Test-Path $zip) { Remove-Item $zip }
& curl.exe -sL -H "Authorization: Bearer $tok" -H "User-Agent: dsh" -H "Accept: application/vnd.github+json" ("https://api.github.com/repos/FuningnaFurina/pdrm00-ios16/actions/artifacts/{0}/zip" -f $art.id) -o $zip
Say ("zip {0} B" -f (Get-Item $zip).Length)
$ex = Join-Path $env:TEMP ("hal-{0}" -f $art.id)
if (Test-Path $ex) { Remove-Item $ex -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath $ex -Force
$out = Join-Path $repo "research\artifacts\hal\out"
$map = @{ "rectest" = "rectest"; "rectest_ent" = "rectest_ent"; "libvmhook.dylib" = "libvmhook.dylib"; "HakiosAudio.driver\HakiosAudio" = "HakiosAudio.driver\HakiosAudio"; "HakiosAudio.driver\Info.plist" = "HakiosAudio.driver\Info.plist" }
foreach ($k in $map.Keys) {
    $src = Join-Path $ex $k
    if (Test-Path $src) {
        Copy-Item $src (Join-Path $out $map[$k]) -Force
        $md5 = (Get-FileHash (Join-Path $out $map[$k]) -Algorithm MD5).Hash
        Say ("installed {0} {1} B md5 {2}" -f $map[$k], (Get-Item (Join-Path $out $map[$k])).Length, $md5)
    } else { Say ("MISSING in zip: {0}" -f $k) }
}
Say "DONE"






