param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'

$sessionPath = Join-Path $SessionDirectory 'session.json'
if (-not (Test-Path -LiteralPath $sessionPath)) {
    throw "Missing session metadata: $sessionPath"
}

$session = Get-Content -LiteralPath $sessionPath -Raw | ConvertFrom-Json
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
if ($null -eq $applicationLog) {
    throw 'Application acceptance log was not found.'
}

$records = @(Import-Csv -LiteralPath $applicationLog.FullName)
$overlayShown = $records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'window_shown' } | Select-Object -Last 1
$holdStarts = @($records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'exit_hold_started' })
$holdCancels = @($records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'exit_hold_canceled' })
$holdCompletions = @($records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'exit_hold_completed' })
$holdClose = $records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'close_requested' -and $_.details -match 'source=hold_to_exit' } | Select-Object -Last 1
$windowClosed = $records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'window_closed' } | Select-Object -Last 1
$inputSummary = $records | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'input_summary' } | Select-Object -Last 1

$finalHoldDuration = $null
if ($holdCompletions.Count -eq 1) {
    $completionElapsed = [long]$holdCompletions[0].elapsed_ms
    $precedingStart = $holdStarts |
        Where-Object { [long]$_.elapsed_ms -le $completionElapsed } |
        Sort-Object { [long]$_.elapsed_ms } |
        Select-Object -Last 1
    if ($null -ne $precedingStart) {
        $finalHoldDuration = $completionElapsed - [long]$precedingStart.elapsed_ms
    }
}

$checks = [ordered]@{
    overlay_shown = $null -ne $overlayShown
    canceled_hold_present = $holdCancels.Count -ge 1
    hold_completed_exactly_once = $holdCompletions.Count -eq 1
    final_hold_reached_three_seconds = $null -ne $finalHoldDuration -and $finalHoldDuration -ge 3000
    hold_exit_source_recorded = $null -ne $holdClose
    overlay_closed = $null -ne $windowClosed
    input_summary_present = $null -ne $inputSummary
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0

$result = [ordered]@{
    session_id = $session.session_id
    automated_log_result = if ($passed) { 'PASS' } else { 'FAIL' }
    checks = $checks
    hold_start_count = $holdStarts.Count
    hold_cancel_count = $holdCancels.Count
    hold_completion_count = $holdCompletions.Count
    final_hold_duration_ms = $finalHoldDuration
    application_log = $applicationLog.FullName
    note = 'Move-out and concurrent-touch semantics require manual confirmation plus state-machine tests; this log only proves observed cancellation and completion.'
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M3 Hold-to-Exit Device Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated log result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Hold starts | $($holdStarts.Count) |
| Hold cancellations | $($holdCancels.Count) |
| Hold completions | $($holdCompletions.Count) |
| Final hold duration | $finalHoldDuration ms |
| Executable SHA-256 | $($session.sha256) |

## Automated checks

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

## Evidence boundary

This result verifies the structured application log. Move-out and concurrent-touch semantics are accepted separately through the operator's device confirmation and the hold state-machine tests because this trace did not record a move-out cancellation or two concurrent touch points.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M3 hold acceptance log result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
Write-Output "Hold starts: $($holdStarts.Count)"
Write-Output "Hold cancellations: $($holdCancels.Count)"
Write-Output "Final hold duration: $finalHoldDuration ms"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
