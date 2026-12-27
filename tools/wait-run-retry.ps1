# Wait for the xnu CI run of a head sha; if a job is cancelled while still
# waiting for a macOS runner (steps=0, no runner), re-run automatically.
param(
    [string]$HeadSha,
    [int]$TotalMin = 180,
    [int]$PollSec = 20
)
$tok = (Get-Content "$env:TEMP\gh-token.txt" -Raw).Trim()
$hdr = @{ Authorization = "Bearer $tok"; "User-Agent" = "dsh"; Accept = "application/vnd.github+json" }
$repo = "https://api.github.com/repos/FuningnaFurina/pdrm00-ios16"
$deadline = (Get-Date).AddMinutes($TotalMin)

function Get-XnuRun {
    $runs = Invoke-RestMethod -Uri "$repo/actions/runs?per_page=30" -Headers $hdr -Method Get
    return $runs.workflow_runs | Where-Object { $_.name -eq "xnu" -and $_.head_sha -like "$HeadSha*" } | Sort-Object id -Descending | Select-Object -First 1
}

"WATCH $HeadSha until $($deadline.ToString('HH:mm:ss'))"
while ((Get-Date) -lt $deadline) {
    $run = Get-XnuRun
    if (-not $run) {
        # one retry before believing the API: a transient miss must never trigger a second run
        Start-Sleep -Seconds 3
        $run = Get-XnuRun
        if (-not $run) {
            # never dispatch while any xnu run is still queued/in_progress (concurrency would cancel it)
            $all = Invoke-RestMethod -Uri "$repo/actions/workflows/xnu.yml/runs?per_page=5" -Headers $hdr
            $busy = @($all.workflow_runs | Where-Object { $_.status -ne "completed" })
            if ($busy.Count -gt 0) {
                "[$((Get-Date).ToString('HH:mm:ss'))] no run for $HeadSha yet; another xnu run ($($busy[0].id) $($busy[0].status)) is active; wait"
                Start-Sleep -Seconds $PollSec
                continue
            }
            "[$((Get-Date).ToString('HH:mm:ss'))] no run yet; dispatch"
            $body = @{ ref = "main" } | ConvertTo-Json -Compress
            try { $null = Invoke-RestMethod -Uri "$repo/actions/workflows/xnu.yml/dispatches" -Headers $hdr -Method Post -Body $body -ContentType "application/json" } catch { "dispatch error: $($_.Exception.Message)" }
        }
        Start-Sleep -Seconds 15
        continue
    }
    if ($run.status -ne "completed") {
        "[$((Get-Date).ToString('HH:mm:ss'))] run $($run.id) attempt=$($run.run_attempt) $($run.status)"
        Start-Sleep -Seconds $PollSec
        continue
    }
    if ($run.conclusion -eq "success") {
        "RUN=$($run.id) SUCCESS SHA=$($run.head_sha) ARTIFACTS:"
        $arts = Invoke-RestMethod -Uri "$repo/actions/runs/$($run.id)/artifacts" -Headers $hdr -Method Get
        foreach ($a in $arts.artifacts) { "ART=$($a.id) NAME=$($a.name) SIZE=$($a.size_in_bytes)" }
        exit 0
    }
    # completed non-success: decide starvation vs real failure
    $jobs = Invoke-RestMethod -Uri "$repo/actions/runs/$($run.id)/attempts/$($run.run_attempt)/jobs" -Headers $hdr -Method Get
    $starved = $true
    foreach ($jb in $jobs.jobs) {
        $steps = 0
        if ($jb.steps) { $steps = @($jb.steps).Count }
        if ($jb.conclusion -ne "cancelled" -or $steps -gt 0 -or $jb.runner_name) { $starved = $false }
    }
    if ($starved) {
        "[$((Get-Date).ToString('HH:mm:ss'))] run $($run.id) attempt=$($run.run_attempt) starved (no runner); rerun"
        try { $null = Invoke-RestMethod -Uri "$repo/actions/runs/$($run.id)/rerun" -Headers $hdr -Method Post -Body '{}' -ContentType "application/json" } catch { "rerun error: $($_.Exception.Message)" }
        Start-Sleep -Seconds 15
        continue
    }
    "RUN=$($run.id) FAILURE attempt=$($run.run_attempt) SHA=$($run.head_sha)"
    foreach ($jb in $jobs.jobs) {
        "JOB $($jb.name) $($jb.status)/$($jb.conclusion) runner='$($jb.runner_name)'"
        if ($jb.steps) { foreach ($s in $jb.steps) { "  STEP $($s.number) $($s.name) $($s.status)/$($s.conclusion)" } }
        if ($jb.conclusion -ne "success") {
            try {
                $logs = Invoke-WebRequest -Uri "$repo/actions/jobs/$($jb.id)/logs" -Headers $hdr -Method Get -MaximumRedirection 5 -UseBasicParsing
                if ($logs.StatusCode -eq 200) { $txt = $logs.Content; $lines = $txt -split "`n"; "  --- last 60 lines ---"; ($lines | Select-Object -Last 60) -join "`n" }
            } catch { "  (logs unavailable: $($_.Exception.Message))" }
        }
    }
    exit 3
}
"TIMEOUT waiting for $HeadSha"
exit 4
