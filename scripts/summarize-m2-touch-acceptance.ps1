param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory,
    [bool]$RequirePen = $true
)

$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath (Join-Path $SessionDirectory 'session.json') -Raw | ConvertFrom-Json
$completionPath = Join-Path $SessionDirectory 'completion.json'
$completion = if (Test-Path -LiteralPath $completionPath) {
    Get-Content -LiteralPath $completionPath -Raw | ConvertFrom-Json
} else { $null }
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
$recorderLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'recorder-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
if ($null -eq $applicationLog -or $null -eq $recorderLog) { throw 'Acceptance logs are incomplete.' }

$applicationRecords = @(Import-Csv -LiteralPath $applicationLog.FullName)
$recorderRecords = @(Import-Csv -LiteralPath $recorderLog.FullName)
$inputSummary = $applicationRecords | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'input_summary' } | Select-Object -Last 1
$recorderSummary = $recorderRecords | Where-Object { $_.source -eq 'recorder' -and $_.event_name -eq 'window_closing' } | Select-Object -Last 1
$resetRecord = $recorderRecords | Where-Object { $_.source -eq 'recorder' -and $_.event_name -eq 'counters_reset' -and $_.details -eq 'source=acceptance_watcher' } | Select-Object -Last 1
$overlayShown = $applicationRecords | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'window_shown' } | Select-Object -Last 1
$gestureEnabled = $applicationRecords | Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'gesture_blocking_enabled' } | Select-Object -Last 1

function Parse-KeyValues {
    param([string]$Details)
    $values = @{}
    foreach ($part in @($Details -split ';')) {
        if ($part -match '^([^=]+)=(.*)$') { $values[$Matches[1]] = $Matches[2] }
    }
    return $values
}

$overlayCounts = if ($null -ne $inputSummary) { Parse-KeyValues $inputSummary.details } else { @{} }
$recorderCounts = if ($null -ne $recorderSummary) { Parse-KeyValues $recorderSummary.details } else { @{} }
$underlyingTotal = 0L
$underlyingActionTotal = 0L
if ($recorderCounts.ContainsKey('total')) {
    $underlyingTotal = [long]$recorderCounts['total']
    $underlyingActionTotal = $underlyingTotal
} else {
    foreach ($entry in $recorderCounts.GetEnumerator()) {
        $number = 0L
        if ([long]::TryParse([string]$entry.Value, [ref]$number)) {
            $underlyingTotal += $number
            if (-not $entry.Key.Equals('mouse_move', [StringComparison]::OrdinalIgnoreCase)) {
                $underlyingActionTotal += $number
            }
        }
    }
}

$touchMessages = if ($overlayCounts.ContainsKey('pointer_touch')) { [long]$overlayCounts['pointer_touch'] } else { 0L }
$penMessages = if ($overlayCounts.ContainsKey('pointer_pen')) { [long]$overlayCounts['pointer_pen'] } else { 0L }
$maximumTouchPoints = if ($overlayCounts.ContainsKey('max_active_touch_points')) { [int]$overlayCounts['max_active_touch_points'] } else { 0 }
$brightnessBefore = @($session.brightness_before) -join ','
$brightnessAfter = if ($null -ne $completion) { @($completion.brightness_after) -join ',' } else { '' }

$checks = [ordered]@{
    overlay_shown = $null -ne $overlayShown
    gesture_blocking_enabled = $null -ne $gestureEnabled
    recorder_synchronized_reset = $null -ne $resetRecord
    input_summary_present = $null -ne $inputSummary
    underlying_action_event_total_zero = $underlyingActionTotal -eq 0
    touch_messages_received = $touchMessages -gt 0
    multi_touch_received = $maximumTouchPoints -ge 2
    pen_requirement_satisfied = (-not $RequirePen) -or $penMessages -gt 0
    system_brightness_unchanged = $brightnessBefore -eq $brightnessAfter
    overlay_closed_normally = $null -ne $completion -and $completion.completion_reason -eq 'overlay_closed'
}
$counterPass = @($checks.Values | Where-Object { -not $_ }).Count -eq 0
$result = [ordered]@{
    session_id = $session.session_id
    automated_counter_result = if ($counterPass) { 'PASS' } else { 'FAIL' }
    checks = $checks
    overlay_counts = $overlayCounts
    recorder_counts = $recorderCounts
    underlying_event_total = $underlyingTotal
    underlying_action_event_total = $underlyingActionTotal
    pen_required = $RequirePen
    application_log = $applicationLog.FullName
    recorder_log = $recorderLog.FullName
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M2 Formal Release Device Acceptance Result

| Field | Value |
| --- | --- |
| Session | $($session.session_id) |
| Automated counter result | $(if ($counterPass) { 'PASS' } else { 'FAIL' }) |
| Target display | $($session.target_screen.device_name) ($($session.target_screen.x),$($session.target_screen.y),$($session.target_screen.width),$($session.target_screen.height)) |
| System maximum touch points | $($session.maximum_touch_points) |
| Overlay touch messages | $touchMessages |
| Overlay pen messages | $penMessages |
| Overlay maximum concurrent touch points | $maximumTouchPoints |
| Underlying event total | $underlyingTotal |
| Underlying action event total | $underlyingActionTotal |
| System brightness | $brightnessBefore -> $brightnessAfter |

## Automated checks

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

## Manual confirmation still required

After the automated counters pass, the operator must still confirm visible behavior for pan, zoom, rotate, context menus, post-exit input replay, pen buttons, and Windows-reserved system gestures.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'result.md') -Encoding UTF8

Write-Output "M2 touch acceptance counter result: $(if ($counterPass) { 'PASS' } else { 'FAIL' })"
Write-Output "Touch messages: $touchMessages"
Write-Output "Pen messages: $penMessages"
Write-Output "Maximum active touch points: $maximumTouchPoints"
Write-Output "Underlying event total: $underlyingTotal"
Write-Output "Underlying action event total: $underlyingActionTotal"
Write-Output "Result: $(Join-Path $SessionDirectory 'result.md')"
