param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory
)

$ErrorActionPreference = 'Stop'
$baseSummary = Join-Path $PSScriptRoot 'summarize-m2-touch-acceptance.ps1'
& $baseSummary -SessionDirectory $SessionDirectory -RequirePen $false

$baseResult = Get-Content -Raw -LiteralPath (Join-Path $SessionDirectory 'result.json') | ConvertFrom-Json
$applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
$applicationRecords = @(Import-Csv -LiteralPath $applicationLog.FullName)
$closed = $applicationRecords |
    Where-Object { $_.source -eq 'overlay' -and $_.event_name -eq 'window_closed' } |
    Select-Object -Last 1

function Read-Count {
    param([object]$Values, [string]$Name)
    $property = $Values.PSObject.Properties[$Name]
    if ($null -eq $property) { return 0L }
    return [long]$property.Value
}

$pointerDown = Read-Count -Values $baseResult.overlay_counts -Name 'pointer_down'
$pointerUpdate = Read-Count -Values $baseResult.overlay_counts -Name 'pointer_update'
$touchMessages = Read-Count -Values $baseResult.overlay_counts -Name 'pointer_touch'
$maximumTouchPoints = [int](Read-Count -Values $baseResult.overlay_counts -Name 'max_active_touch_points')
$lifetimeMilliseconds = 0L
if ($null -ne $closed -and [string]$closed.details -match '(?:^|;)lifetime_ms=(\d+)') {
    $lifetimeMilliseconds = [long]$Matches[1]
}

$checks = [ordered]@{
    frozen_candidate_manifest_recorded = -not [string]::IsNullOrWhiteSpace(
        [string](Get-Content -Raw -LiteralPath (Join-Path $SessionDirectory 'session.json') | ConvertFrom-Json).candidate_manifest)
    base_input_isolation_checks_passed = $baseResult.automated_counter_result -eq 'PASS'
    at_least_200_touch_contacts_started = $pointerDown -ge 200
    at_least_100_touch_updates_received = $pointerUpdate -ge 100
    multi_touch_received = $maximumTouchPoints -ge 2
    multi_touch_cleaning_duration_at_least_2_minutes = $lifetimeMilliseconds -ge 120000
    underlying_action_event_total_zero = [long]$baseResult.underlying_action_event_total -eq 0
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0
$result = [ordered]@{
    result = if ($passed) { 'COUNTERS_PASS_MANUAL_CONFIRMATION_PENDING' } else { 'FAIL' }
    checks = $checks
    metrics = [ordered]@{
        pointer_down = $pointerDown
        pointer_update = $pointerUpdate
        pointer_touch = $touchMessages
        maximum_active_touch_points = $maximumTouchPoints
        overlay_lifetime_ms = $lifetimeMilliseconds
        underlying_action_event_total = [long]$baseResult.underlying_action_event_total
    }
    manual_confirmation_required = @(
        'Record any Windows-reserved edge or three/four-finger system UI; it is acceptable only when the cleaning overlay returns and the underlying application remains unchanged.',
        'No input was replayed to the underlying recorder after exit.',
        'The top-right three-second hold exit remained usable.'
    )
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $SessionDirectory 'm5-result.json') -Encoding UTF8

$checkRows = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M5 Frozen Candidate Device Touch Acceptance

| Field | Value |
| --- | --- |
| Result | $($result.result) |
| Pointer down | $pointerDown |
| Pointer update | $pointerUpdate |
| Touch messages | $touchMessages |
| Maximum active touch points | $maximumTouchPoints |
| Overlay lifetime | $lifetimeMilliseconds ms |
| Underlying action events | $($baseResult.underlying_action_event_total) |

## Automated checks

| Check | Result |
| --- | --- |
$($checkRows -join "`r`n")

## Manual confirmation required

- Record any Windows-reserved edge or three/four-finger system UI; it is acceptable only when the cleaning overlay returns and the underlying application remains unchanged.
- No input was replayed to the underlying recorder after exit.
- The top-right three-second hold exit remained usable.
"@
$markdown | Set-Content -LiteralPath (Join-Path $SessionDirectory 'm5-result.md') -Encoding UTF8
Write-Output "M5 device touch counters: $($result.result)"
Write-Output "Result: $(Join-Path $SessionDirectory 'm5-result.md')"
