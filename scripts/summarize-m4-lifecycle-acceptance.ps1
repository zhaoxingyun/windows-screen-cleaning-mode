param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath (Join-Path $SessionDirectory 'session.json') -Raw | ConvertFrom-Json
$completion = Get-Content -LiteralPath (Join-Path $SessionDirectory 'completion.json') -Raw | ConvertFrom-Json
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
$recorderLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'recorder-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
if ($null -eq $applicationLog -or $null -eq $recorderLog) { throw 'M4 lifecycle acceptance logs are incomplete.' }

$applicationRecords = @(Import-Csv -LiteralPath $applicationLog.FullName)
$recorderRecords = @(Import-Csv -LiteralPath $recorderLog.FullName)
$recorderSummary = $recorderRecords | Where-Object { $_.event_name -eq 'window_closing' } | Select-Object -Last 1

function Parse-KeyValues {
    param([string]$Details)
    $values = @{}
    foreach ($part in @($Details -split ';')) {
        if ($part -match '^([^=]+)=(.*)$') { $values[$Matches[1]] = $Matches[2] }
    }
    return $values
}

$recorderCounts = if ($null -ne $recorderSummary) { Parse-KeyValues $recorderSummary.details } else { @{} }
$underlyingActionTotal = 0L
if ($recorderCounts.ContainsKey('total')) {
    $underlyingActionTotal = [long]$recorderCounts['total']
}
else {
    foreach ($entry in $recorderCounts.GetEnumerator()) {
        $number = 0L
        if ([long]::TryParse([string]$entry.Value, [ref]$number) -and -not $entry.Key.Equals('mouse_move', [StringComparison]::OrdinalIgnoreCase)) {
            $underlyingActionTotal += $number
        }
    }
}

$sessionLock = @($applicationRecords | Where-Object { $_.event_name -eq 'session_left' -and $_.details -match 'reason=SessionLock' })
$sessionUnlock = @($applicationRecords | Where-Object { $_.event_name -eq 'session_returned' -and $_.details -match 'reason=SessionUnlock' })
$unlockRevalidated = @($applicationRecords | Where-Object { $_.event_name -eq 'overlay_revalidated' -and $_.details -match 'reason=session_SessionUnlock' })
$suspend = @($applicationRecords | Where-Object { $_.event_name -eq 'power_changed' -and $_.details -match 'mode=Suspend' })
$resume = @($applicationRecords | Where-Object { $_.event_name -eq 'power_resumed' -and $_.details -match 'mode=Resume' })
$resumeRevalidated = @($applicationRecords | Where-Object { $_.event_name -eq 'overlay_revalidated' -and $_.details -match 'reason=power_Resume' })
$displayChanges = @($applicationRecords | Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=(display_change|dpi_change)' })
$windowClosed = @($applicationRecords | Where-Object { $_.event_name -eq 'window_closed' })
$markerCleared = @($applicationRecords | Where-Object { $_.event_name -eq 'cleaning_marker_cleared' -and $_.details -match 'source=session_closed' })
$inputSummary = @($applicationRecords | Where-Object { $_.event_name -eq 'input_summary' })
$recorderReset = @($recorderRecords | Where-Object { $_.event_name -eq 'counters_reset' -and $_.details -eq 'source=acceptance_watcher' })

$checks = [ordered]@{
    recorder_synchronized_reset = $recorderReset.Count -ge 1
    session_lock_observed = $sessionLock.Count -ge 1
    session_unlock_observed = $sessionUnlock.Count -ge 1
    overlay_revalidated_after_unlock = $unlockRevalidated.Count -ge 1
    suspend_observed = $suspend.Count -ge 1
    resume_observed = $resume.Count -ge 1
    overlay_revalidated_after_resume = $resumeRevalidated.Count -ge 1
    display_or_dpi_change_observed = $displayChanges.Count -ge 1
    underlying_action_event_total_zero = $underlyingActionTotal -eq 0
    input_summary_present = $inputSummary.Count -eq 1
    overlay_closed = $windowClosed.Count -eq 1
    cleaning_marker_cleared = $markerCleared.Count -ge 1
    post_exit_observation_is_five_seconds = [int]$completion.post_overlay_wait_seconds -ge 5
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0

$result = [ordered]@{
    session_id = $session.session_id
    automated_log_result = if ($passed) { 'PASS' } else { 'FAIL' }
    checks = $checks
    underlying_action_event_total = $underlyingActionTotal
    recorder_counts = $recorderCounts
    lifecycle_events = [ordered]@{
        session_lock = $sessionLock.Count
        session_unlock = $sessionUnlock.Count
        unlock_revalidated = $unlockRevalidated.Count
        suspend = $suspend.Count
        resume = $resume.Count
        resume_revalidated = $resumeRevalidated.Count
        display_or_dpi_change = $displayChanges.Count
    }
    application_log = $applicationLog.FullName
    recorder_log = $recorderLog.FullName
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M4 Lifecycle Device Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated log result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Underlying action event total | $underlyingActionTotal |

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

Manual confirmation is still required for visible full-screen coverage, right-top exit control usability, and immediate touch recovery after exit.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M4 lifecycle acceptance result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
Write-Output "Underlying action event total: $underlyingActionTotal"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
