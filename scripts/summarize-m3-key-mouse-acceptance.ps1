param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath (Join-Path $SessionDirectory 'session.json') -Raw | ConvertFrom-Json
$applicationLog = Get-Item -LiteralPath $session.application_log
$records = @(Import-Csv -LiteralPath $applicationLog.FullName)

$windowShown = @($records | Where-Object { $_.event_name -eq 'window_shown' })
$windowClosed = @($records | Where-Object { $_.event_name -eq 'window_closed' })
$escapeClose = @($records | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=escape' })
$altF4Close = @($records | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=alt_f4' })
$holdClose = @($records | Where-Object { $_.event_name -eq 'close_requested' -and $_.details -match 'source=hold_to_exit' })
$mouseHoldStarts = @($records | Where-Object { $_.event_name -eq 'exit_hold_started' -and $_.details -eq 'source=mouse' })
$mouseHoldCancels = @($records | Where-Object { $_.event_name -eq 'exit_hold_canceled' -and $_.details -match '^reason=mouse_' })
$markerCleared = @($records | Where-Object { $_.event_name -eq 'cleaning_marker_cleared' -and $_.details -match 'source=session_closed' })
$appClosed = @($records | Where-Object { $_.event_name -eq 'app_closed' })

$mouseHoldCompleted = $false
foreach ($start in $mouseHoldStarts) {
    $startElapsed = [long]$start.elapsed_ms
    $terminal = $records |
        Where-Object {
            [long]$_.elapsed_ms -ge $startElapsed -and
            $_.event_name -in @('exit_hold_canceled', 'exit_hold_completed')
        } |
        Sort-Object { [long]$_.elapsed_ms } |
        Select-Object -First 1
    if ($null -ne $terminal -and $terminal.event_name -eq 'exit_hold_completed') {
        $mouseHoldCompleted = $true
        break
    }
}

$checks = [ordered]@{
    at_least_four_overlay_sessions_shown = $windowShown.Count -ge 4
    every_overlay_session_closed = $windowClosed.Count -eq $windowShown.Count
    escape_exit_recorded = $escapeClose.Count -ge 2
    alt_f4_exit_recorded = $altF4Close.Count -eq 1
    hold_exit_recorded = $holdClose.Count -ge 1
    mouse_hold_reached_three_seconds = $mouseHoldCompleted
    mouse_short_clicks_canceled = $mouseHoldCancels.Count -ge 1
    mouse_input_reached_exit_control = $mouseHoldStarts.Count -ge 2
    marker_cleared_after_every_exit = $markerCleared.Count -eq $windowClosed.Count
    application_closed = $appClosed.Count -eq 1
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0

$result = [ordered]@{
    session_id = $session.session_id
    automated_log_result = if ($passed) { 'PASS' } else { 'FAIL' }
    checks = $checks
    application_log = $applicationLog.FullName
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M3 Keyboard and Mouse Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated log result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

Manual confirmation is still required for visible response time, no residual overlay, and single/double-click behavior.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M3 key/mouse acceptance result: $(if ($passed) { 'PASS' } else { 'FAIL' })"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
