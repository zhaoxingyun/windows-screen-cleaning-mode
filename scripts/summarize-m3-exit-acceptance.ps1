param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath (Join-Path $SessionDirectory 'session.json') -Raw | ConvertFrom-Json
$completion = Get-Content -LiteralPath (Join-Path $SessionDirectory 'completion.json') -Raw | ConvertFrom-Json
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
$recorderLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'recorder-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
if ($null -eq $applicationLog -or $null -eq $recorderLog) { throw 'M3 acceptance logs are incomplete.' }

$applicationRecords = @(Import-Csv -LiteralPath $applicationLog.FullName)
$recorderRecords = @(Import-Csv -LiteralPath $recorderLog.FullName)
$inputSummary = $applicationRecords | Where-Object { $_.event_name -eq 'input_summary' } | Select-Object -Last 1
$holdCompleted = @($applicationRecords | Where-Object { $_.event_name -eq 'exit_hold_completed' })
$holdClose = @($applicationRecords | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=hold_to_exit' })
$windowClosed = @($applicationRecords | Where-Object { $_.event_name -eq 'window_closed' })
$markerCleared = @($applicationRecords | Where-Object { $_.event_name -eq 'cleaning_marker_cleared' -and $_.details -match 'source=session_closed' })
$resetRecord = @($recorderRecords | Where-Object { $_.event_name -eq 'counters_reset' -and $_.details -eq 'source=acceptance_watcher' })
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
foreach ($entry in $recorderCounts.GetEnumerator()) {
    $number = 0L
    if ([long]::TryParse([string]$entry.Value, [ref]$number) -and -not $entry.Key.Equals('mouse_move', [StringComparison]::OrdinalIgnoreCase)) {
        $underlyingActionTotal += $number
    }
}

$checks = [ordered]@{
    synchronized_recorder_reset = $resetRecord.Count -ge 1
    hold_completed_exactly_once = $holdCompleted.Count -eq 1
    close_source_is_hold_to_exit = $holdClose.Count -eq 1
    overlay_closed = $windowClosed.Count -eq 1
    cleaning_marker_cleared = $markerCleared.Count -ge 1
    post_overlay_observation_is_five_seconds = [int]$completion.post_overlay_wait_seconds -ge 5
    underlying_action_event_total_zero = $underlyingActionTotal -eq 0
    input_summary_present = $null -ne $inputSummary
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0

$result = [ordered]@{
    session_id = $session.session_id
    automated_log_result = if ($passed) { 'PASS' } else { 'FAIL' }
    checks = $checks
    underlying_action_event_total = $underlyingActionTotal
    recorder_counts = $recorderCounts
    application_log = $applicationLog.FullName
    recorder_log = $recorderLog.FullName
}
$result | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M3 Normal Exit and No-Replay Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated log result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Post-overlay observation | $($completion.post_overlay_wait_seconds) seconds |
| Underlying action event total | $underlyingActionTotal |

## Automated checks

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

## Manual confirmation still required

Confirm that touch is usable after exit and that no visible click, scroll, context menu, or other action is replayed during the five-second observation window.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M3 normal-exit acceptance result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
Write-Output "Underlying action event total: $underlyingActionTotal"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
