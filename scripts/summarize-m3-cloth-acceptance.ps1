param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath (Join-Path $SessionDirectory 'session.json') -Raw | ConvertFrom-Json
$records = @(Import-Csv -LiteralPath $session.application_log)
$shown = $records | Where-Object { $_.event_name -eq 'window_shown' } | Select-Object -Last 1
$closed = $records | Where-Object { $_.event_name -eq 'window_closed' } | Select-Object -Last 1
$inputSummary = $records | Where-Object { $_.event_name -eq 'input_summary' } | Select-Object -Last 1
$holdCompleted = @($records | Where-Object { $_.event_name -eq 'exit_hold_completed' })
$escapeClose = @($records | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=escape' })
$markerCleared = @($records | Where-Object { $_.event_name -eq 'cleaning_marker_cleared' -and $_.details -match 'source=session_closed' })
$appClosed = @($records | Where-Object { $_.event_name -eq 'app_closed' })

$lifetimeMilliseconds = 0L
if ($null -ne $closed -and $closed.details -match 'lifetime_ms=(\d+)') {
    $lifetimeMilliseconds = [long]$Matches[1]
}
$touchMessages = 0L
if ($null -ne $inputSummary -and $inputSummary.details -match 'pointer_touch=(\d+)') {
    $touchMessages = [long]$Matches[1]
}

$checks = [ordered]@{
    overlay_shown = $null -ne $shown
    cleaning_session_lasted_at_least_sixty_seconds = $lifetimeMilliseconds -ge 60000
    input_summary_present = $null -ne $inputSummary
    no_hold_exit_completed_during_cloth_test = $holdCompleted.Count -eq 0
    final_exit_used_escape = $escapeClose.Count -eq 1
    overlay_closed = $null -ne $closed
    cleaning_marker_cleared = $markerCleared.Count -eq 1
    application_closed = $appClosed.Count -eq 1
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0

$result = [ordered]@{
    session_id = $session.session_id
    automated_log_result = if ($passed) { 'PASS' } else { 'FAIL' }
    checks = $checks
    cleaning_lifetime_ms = $lifetimeMilliseconds
    touch_messages = $touchMessages
    application_log = $session.application_log
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M3 Cloth Mis-Exit Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated log result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Cleaning lifetime | $lifetimeMilliseconds ms |
| Touch messages | $touchMessages |

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

Manual confirmation is required for twenty fast passes across the exit control and sixty seconds of full-screen cloth wiping.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M3 cloth acceptance result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
