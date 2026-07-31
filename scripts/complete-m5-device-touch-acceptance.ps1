param(
    [string]$SessionDirectory = '',
    [ValidateSet('NONE', 'KNOWN_WINDOWS_RESERVED_GESTURES', 'UNEXPECTED_FAILURE')]
    [string]$SystemGestureResult = 'NONE',
    [string[]]$SystemGestureObservations = @()
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($SessionDirectory)) {
    $SessionDirectory = (Get-Content -Raw -LiteralPath (Join-Path $root 'artifacts\M5\device-touch-acceptance\active-session.txt')).Trim()
}
$SessionDirectory = (Resolve-Path -LiteralPath $SessionDirectory).Path
$counterResult = Get-Content -Raw -LiteralPath (Join-Path $SessionDirectory 'm5-result.json') | ConvertFrom-Json
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
$records = @(Import-Csv -LiteralPath $applicationLog.FullName)
$holdCompleted = @($records | Where-Object { $_.event_name -eq 'exit_hold_completed' }).Count -eq 1
$holdClose = @($records | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=hold_to_exit' }).Count -eq 1
$underlyingZero = [long]$counterResult.metrics.underlying_action_event_total -eq 0
$counterPass = $counterResult.result -eq 'COUNTERS_PASS_MANUAL_CONFIRMATION_PENDING'
$knownLimitOnly = $SystemGestureResult -ne 'UNEXPECTED_FAILURE'
$passed = $counterPass -and $underlyingZero -and $holdCompleted -and $holdClose -and $knownLimitOnly
$finalName = if (-not $passed) {
    'FAIL'
} elseif ($SystemGestureResult -eq 'KNOWN_WINDOWS_RESERVED_GESTURES') {
    'PASS_WITH_KNOWN_SYSTEM_GESTURE_LIMITATIONS'
} else {
    'PASS'
}

$result = [ordered]@{
    result = $finalName
    session = $SessionDirectory
    completed_at = (Get-Date).ToString('O')
    checks = [ordered]@{
        automated_counters_passed = $counterPass
        underlying_action_event_total_zero = $underlyingZero
        top_right_touch_hold_completed = $holdCompleted -and $holdClose
        no_unexpected_manual_failure = $knownLimitOnly
    }
    system_gesture_result = $SystemGestureResult
    system_gesture_observations = @($SystemGestureObservations)
    capability_boundary = 'Windows-reserved edge and three/four-finger gestures may temporarily show system UI before the cleaning overlay reclaims the desktop; ordinary touch must not reach the underlying application.'
    metrics = $counterResult.metrics
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'device-result.json') -Encoding UTF8

$observationRows = if (@($SystemGestureObservations).Count -eq 0) {
    '- None observed.'
} else {
    (@($SystemGestureObservations) | ForEach-Object { '- ' + $_ }) -join "`r`n"
}
$markdown = @"
# M5 Device Touch Acceptance Final Result

| Field | Value |
| --- | --- |
| Result | $finalName |
| Automated counters | $(if ($counterPass) { 'PASS' } else { 'FAIL' }) |
| Underlying action events | $($counterResult.metrics.underlying_action_event_total) |
| Top-right touch hold exit | $(if ($holdCompleted -and $holdClose) { 'PASS' } else { 'FAIL' }) |
| System gesture classification | $SystemGestureResult |

## Observed Windows system gestures

$observationRows

## Capability boundary

Windows-reserved edge and three/four-finger gestures may temporarily show system UI before the cleaning overlay reclaims the desktop. Ordinary touch must not reach the underlying application.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'device-result.md') -Encoding UTF8
if ($passed) { Set-Content -LiteralPath (Join-Path $SessionDirectory 'device-complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8 }
Write-Output "M5 device touch acceptance: $finalName"
Write-Output "Evidence: $SessionDirectory"
if (-not $passed) { throw 'M5 device touch acceptance failed.' }
