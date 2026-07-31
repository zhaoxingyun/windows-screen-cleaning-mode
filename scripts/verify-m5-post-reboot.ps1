param(
    [string]$LifecycleEvidenceDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($LifecycleEvidenceDirectory)) {
    $activeSession = Join-Path $root 'artifacts\M5\install-lifecycle\active-session.txt'
    if (-not (Test-Path -LiteralPath $activeSession -PathType Leaf)) {
        throw 'No M5 install lifecycle active-session pointer was found.'
    }
    $LifecycleEvidenceDirectory = (Get-Content -LiteralPath $activeSession -Raw).Trim()
}
$LifecycleEvidenceDirectory = (Resolve-Path -LiteralPath $LifecycleEvidenceDirectory).Path
$lifecycleResultPath = Join-Path $LifecycleEvidenceDirectory 'result.json'
if (-not (Test-Path -LiteralPath $lifecycleResultPath -PathType Leaf)) {
    throw "Lifecycle result was not found: $lifecycleResultPath"
}
$lifecycleResult = Get-Content -Raw -LiteralPath $lifecycleResultPath | ConvertFrom-Json
if ($lifecycleResult.result -ne 'PASS_WITH_RESTART_NOT_RUN') {
    throw "Post-reboot verification requires PASS_WITH_RESTART_NOT_RUN evidence; actual=$($lifecycleResult.result)."
}

$lifecycleCompletedAt = (Get-Item -LiteralPath $lifecycleResultPath).LastWriteTime
$operatingSystem = Get-CimInstance Win32_OperatingSystem
$bootTime = $operatingSystem.LastBootUpTime
if ($bootTime -le $lifecycleCompletedAt) {
    throw "Windows has not restarted since the lifecycle result was written at $($lifecycleCompletedAt.ToString('O'))."
}

$installDirectory = Join-Path $env:LOCALAPPDATA 'Programs\ScreenCleaningWizard'
$shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\屏幕清洁模式.lnk'
$uninstallRegistry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ScreenCleaningWizard'
$temporaryHelpers = @(Get-ChildItem -LiteralPath $env:TEMP -Filter 'ScreenCleaningWizard-Uninstall-*.exe' -ErrorAction SilentlyContinue)
$configurationPath = Join-Path $LifecycleEvidenceDirectory 'preserved-user-state\configuration.json'
$touchDevices = @()
try {
    $touchDevices = @(Get-PnpDevice -Class HIDClass -ErrorAction Stop |
        Where-Object { $_.FriendlyName -match 'touch|触摸' } |
        Select-Object FriendlyName, Status)
}
catch {}

$checks = [ordered]@{
    reboot_occurred_after_lifecycle = $true
    install_directory_absent = -not (Test-Path -LiteralPath $installDirectory)
    start_menu_shortcut_absent = -not (Test-Path -LiteralPath $shortcut)
    hkcu_uninstall_registration_absent = -not (Test-Path -LiteralPath $uninstallRegistry)
    temporary_uninstall_helper_absent = $temporaryHelpers.Count -eq 0
    application_process_absent = @(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -eq 0
    preserved_configuration_present = Test-Path -LiteralPath $configurationPath -PathType Leaf
    discovered_touch_devices_not_failed = @($touchDevices | Where-Object { $_.Status -notin @('OK', 'Unknown') }).Count -eq 0
}
$passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0
$result = [ordered]@{
    result = if ($passed) { 'PASS' } else { 'FAIL' }
    lifecycle_evidence = $LifecycleEvidenceDirectory
    lifecycle_completed_at = $lifecycleCompletedAt.ToString('O')
    boot_time = $bootTime.ToString('O')
    verified_at = (Get-Date).ToString('O')
    touch_device_count = $touchDevices.Count
    checks = $checks
}
$result | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $LifecycleEvidenceDirectory 'post-reboot-result.json') -Encoding UTF8

$checkLines = foreach ($entry in $checks.GetEnumerator()) {
    "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
}
$markdown = @"
# M5 Post-Reboot Uninstall Verification

| Field | Value |
| --- | --- |
| Result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Lifecycle completed | $($lifecycleCompletedAt.ToString('O')) |
| Windows boot time | $($bootTime.ToString('O')) |
| Verified at | $((Get-Date).ToString('O')) |
| Touch devices discovered | $($touchDevices.Count) |

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")
"@
$markdown | Set-Content -LiteralPath (Join-Path $LifecycleEvidenceDirectory 'post-reboot-result.md') -Encoding UTF8

if (-not $passed) { throw 'M5 post-reboot verification failed one or more checks.' }
$aggregate = [ordered]@{
    result = 'PASS_LOCAL_PRE_RC'
    lifecycle_result = $lifecycleResult.result
    post_reboot_result = $result.result
    lifecycle_result_file = $lifecycleResultPath
    post_reboot_result_file = Join-Path $LifecycleEvidenceDirectory 'post-reboot-result.json'
    completed_at = (Get-Date).ToString('O')
    formal_release_limitations = @(
        'PD-010 formal product identity is confirmed as 屏幕清洁模式.',
        'Unsigned first release was explicitly approved.',
        'The three-device release matrix and formal release review remain incomplete.'
    )
}
$aggregate | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $LifecycleEvidenceDirectory 'aggregate-result.json') -Encoding UTF8
Write-Output 'M5 post-reboot uninstall verification: PASS'
Write-Output "Evidence: $LifecycleEvidenceDirectory"
