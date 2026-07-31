param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$CandidateManifest,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build-m5-installer.ps1') -Configuration $Configuration
}

$installer = Join-Path $root "artifacts\build\installer\$Configuration\ScreenCleaningWizard.Setup.exe"
$sourceApplication = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
$candidateId = $null
$expectedApplicationHash = $null
$expectedInstallerHash = $null
if (-not [string]::IsNullOrWhiteSpace($CandidateManifest)) {
    $candidateManifestPath = (Resolve-Path -LiteralPath $CandidateManifest).Path
    $candidate = Get-Content -Raw -LiteralPath $candidateManifestPath | ConvertFrom-Json
    $candidateExecutable = @($candidate.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
    if ($candidateExecutable.Count -ne 1) {
        throw 'The candidate manifest must contain exactly one ScreenCleaningWizard.exe entry.'
    }
    $candidateId = [string]$candidate.candidate_id
    $expectedApplicationHash = [string]$candidateExecutable[0].sha256
    $expectedInstallerHash = [string]$candidate.installer_sha256
    $installer = (Resolve-Path -LiteralPath ([string]$candidate.installer)).Path
}
foreach ($required in @($installer, $sourceApplication)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required lifecycle artifact is missing: $required" }
}
$sourceApplicationHash = (Get-FileHash -LiteralPath $sourceApplication -Algorithm SHA256).Hash
$installerArtifactHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash
if ($null -ne $expectedApplicationHash -and
    -not $sourceApplicationHash.Equals($expectedApplicationHash, [StringComparison]::OrdinalIgnoreCase)) {
    throw "The Release executable is not frozen candidate $candidateId. Expected $expectedApplicationHash but found $sourceApplicationHash."
}
if ($null -ne $expectedInstallerHash -and
    -not $installerArtifactHash.Equals($expectedInstallerHash, [StringComparison]::OrdinalIgnoreCase)) {
    throw "The installer is not frozen candidate $candidateId. Expected $expectedInstallerHash but found $installerArtifactHash."
}

$installDirectory = Join-Path $env:LOCALAPPDATA 'Programs\ScreenCleaningWizard'
$installedApplication = Join-Path $installDirectory 'ScreenCleaningWizard.exe'
$installedSetup = Join-Path $installDirectory 'ScreenCleaningWizard.Setup.exe'
$shortcut = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\屏幕清洁模式.lnk'
$uninstallRegistry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ScreenCleaningWizard'
if (Test-Path -LiteralPath $installDirectory) { throw "Refusing to replace an existing installation during lifecycle setup: $installDirectory" }
if (Test-Path -LiteralPath $shortcut) { throw "Refusing to replace an existing Start Menu shortcut: $shortcut" }
if (Test-Path -LiteralPath $uninstallRegistry) { throw 'Refusing to replace an existing uninstall registration.' }
if (@(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'ScreenCleaningWizard is already running.'
}

function Get-BrightnessSnapshot {
    try {
        return @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorBrightness -ErrorAction Stop |
            Sort-Object InstanceName |
            ForEach-Object { [pscustomobject]@{ InstanceName = $_.InstanceName; CurrentBrightness = $_.CurrentBrightness } })
    }
    catch { return @() }
}

function Get-TouchDeviceSnapshot {
    try {
        return @(Get-PnpDevice -Class HIDClass -ErrorAction Stop |
            Where-Object { $_.FriendlyName -match 'touch|触摸' } |
            Sort-Object InstanceId |
            ForEach-Object { [pscustomobject]@{ InstanceId = $_.InstanceId; FriendlyName = $_.FriendlyName; Status = $_.Status } })
    }
    catch { return @() }
}

function Wait-Until {
    param([scriptblock]$Condition, [string]$FailureMessage, [int]$TimeoutSeconds = 30)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    throw $FailureMessage
}

function Invoke-Setup {
    param([string]$Path, [string[]]$Arguments)
    $process = Start-Process -FilePath $Path -ArgumentList $Arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Setup operation failed with exit code $($process.ExitCode): $($Arguments -join ' ')" }
}

function Invoke-InstalledSmoke {
    param([string]$LogDirectory, [string]$StateDirectory, [bool]$EnterCleaning)
    $arguments = @('--smoke-auto-close-ms', $(if ($EnterCleaning) { '1500' } else { '900' }), '--log-dir', $LogDirectory, '--state-dir', $StateDirectory)
    if ($EnterCleaning) {
        $arguments += @('--acceptance-auto-start-ms', '300', '--acceptance-max-touch-points', '10')
    }
    $process = Start-Process -FilePath $installedApplication -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Installed application smoke failed with exit code $($process.ExitCode)." }
    $log = Get-ChildItem -LiteralPath $LogDirectory -Filter "application-*-$($process.Id).csv" | Select-Object -Last 1
    if ($null -eq $log) { throw 'Installed application smoke did not create a structured log.' }
    return $log.FullName
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5\install-lifecycle\$timestamp"
$stateDirectory = Join-Path $evidenceDirectory 'preserved-user-state'
$firstSmokeLogs = Join-Path $evidenceDirectory 'first-install-smoke'
$overwriteSmokeLogs = Join-Path $evidenceDirectory 'overwrite-smoke'
New-Item -ItemType Directory -Force -Path $stateDirectory, $firstSmokeLogs, $overwriteSmokeLogs | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

$brightnessBefore = Get-BrightnessSnapshot
$touchBefore = Get-TouchDeviceSnapshot
$bootBefore = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
$sourceHash = $sourceApplicationHash
$installerHash = $installerArtifactHash
$resultWritten = $false

try {
    Invoke-Setup -Path $installer -Arguments @('--silent')
    foreach ($required in @($installedApplication, "$installedApplication.config", $installedSetup, $shortcut)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "First install did not create: $required" }
    }
    if (-not (Test-Path -LiteralPath $uninstallRegistry)) { throw 'First install did not create the HKCU uninstall registration.' }
    $registration = Get-ItemProperty -LiteralPath $uninstallRegistry
    if ($registration.DisplayName -ne '屏幕清洁模式' -or $registration.DisplayVersion -ne '0.1.0.0') {
        throw 'Uninstall registration identity is incorrect.'
    }
    if ($registration.UninstallString -notmatch '--uninstall' -or $registration.QuietUninstallString -notmatch '--uninstall --silent') {
        throw 'Uninstall registration commands are incomplete.'
    }
    if ((Get-FileHash -LiteralPath $installedApplication -Algorithm SHA256).Hash -ne $sourceHash) {
        throw 'Installed application hash does not match the Release payload.'
    }
    if ((Get-FileHash -LiteralPath $installedSetup -Algorithm SHA256).Hash -ne $installerHash) {
        throw 'Installed uninstaller hash does not match the setup package.'
    }

    $firstLog = Invoke-InstalledSmoke -LogDirectory $firstSmokeLogs -StateDirectory $stateDirectory -EnterCleaning $true
    $firstRecords = @(Import-Csv -LiteralPath $firstLog)
    foreach ($eventName in @('window_shown', 'window_closed', 'cleaning_marker_cleared', 'app_closed')) {
        if (@($firstRecords | Where-Object { $_.event_name -eq $eventName }).Count -ne 1) {
            throw "First installed smoke did not record exactly one $eventName event."
        }
    }
    if (@($firstRecords | Where-Object { $_.event_name -match 'failed' }).Count -ne 0) {
        throw 'First installed smoke recorded a failure event.'
    }
    $configurationPath = Join-Path $stateDirectory 'configuration.json'
    if (-not (Test-Path -LiteralPath $configurationPath -PathType Leaf)) { throw 'First installed smoke did not persist configuration.' }
    $configurationHashBeforeOverwrite = (Get-FileHash -LiteralPath $configurationPath -Algorithm SHA256).Hash

    Invoke-Setup -Path $installer -Arguments @('--silent')
    if ((Get-FileHash -LiteralPath $configurationPath -Algorithm SHA256).Hash -ne $configurationHashBeforeOverwrite) {
        throw 'Overwrite installation changed the preserved user configuration.'
    }
    if ((Get-FileHash -LiteralPath $installedApplication -Algorithm SHA256).Hash -ne $sourceHash) {
        throw 'Overwrite installation produced an application hash mismatch.'
    }
    $overwriteLog = Invoke-InstalledSmoke -LogDirectory $overwriteSmokeLogs -StateDirectory $stateDirectory -EnterCleaning $false
    $overwriteRecords = @(Import-Csv -LiteralPath $overwriteLog)
    if (@($overwriteRecords | Where-Object { $_.event_name -eq 'configuration_loaded' -and $_.details -match 'status=Loaded' }).Count -ne 1) {
        throw 'The overwritten application did not load the preserved configuration.'
    }
    if (@($overwriteRecords | Where-Object { $_.event_name -eq 'start_requested' }).Count -ne 0) {
        throw 'The overwritten application entered cleaning mode without user action.'
    }

    $temporaryHelpersBefore = @(Get-ChildItem -LiteralPath $env:TEMP -Filter 'ScreenCleaningWizard-Uninstall-*.exe' -ErrorAction SilentlyContinue).FullName
    Invoke-Setup -Path $installedSetup -Arguments @('--uninstall', '--silent')
    Wait-Until -FailureMessage 'The installed files were not removed after uninstall.' -Condition { -not (Test-Path -LiteralPath $installDirectory) }
    Wait-Until -FailureMessage 'The uninstall registry entry was not removed.' -Condition { -not (Test-Path -LiteralPath $uninstallRegistry) }
    Wait-Until -FailureMessage 'The Start Menu shortcut was not removed.' -Condition { -not (Test-Path -LiteralPath $shortcut) }
    Wait-Until -FailureMessage 'The temporary uninstall helper was not self-deleted.' -TimeoutSeconds 45 -Condition {
        $current = @(Get-ChildItem -LiteralPath $env:TEMP -Filter 'ScreenCleaningWizard-Uninstall-*.exe' -ErrorAction SilentlyContinue).FullName
        @($current | Where-Object { $_ -notin $temporaryHelpersBefore }).Count -eq 0
    }

    if (-not (Test-Path -LiteralPath $configurationPath -PathType Leaf)) {
        throw 'Uninstall removed the explicitly preserved user configuration evidence.'
    }
    if ((Get-FileHash -LiteralPath $configurationPath -Algorithm SHA256).Hash -ne $configurationHashBeforeOverwrite) {
        throw 'Uninstall changed the preserved user configuration evidence.'
    }
    $brightnessAfter = Get-BrightnessSnapshot
    $touchAfter = Get-TouchDeviceSnapshot
    $bootAfter = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $brightnessUnchanged = (($brightnessBefore | ConvertTo-Json -Compress) -eq ($brightnessAfter | ConvertTo-Json -Compress))
    $touchDevicesUnchanged = (($touchBefore | ConvertTo-Json -Compress) -eq ($touchAfter | ConvertTo-Json -Compress))
    if (-not $brightnessUnchanged) { throw 'Monitor brightness state changed during install lifecycle.' }
    if (-not $touchDevicesUnchanged) { throw 'Touch-device status changed during install lifecycle.' }

    $result = [ordered]@{
        result = 'PASS_WITH_RESTART_NOT_RUN'
        status = 'PRE_RC_NOT_FOR_RELEASE'
        candidate_id = $candidateId
        installer_sha256 = $installerHash
        application_sha256 = $sourceHash
        checks = [ordered]@{
            clean_per_user_install = $true
            installed_application_hash_matches_release = $true
            start_menu_shortcut_created = $true
            hkcu_uninstall_registration_created = $true
            installed_application_cleaning_smoke = $true
            overwrite_install = $true
            configuration_preserved_across_overwrite = $true
            overwritten_application_loaded_configuration = $true
            uninstall_via_installed_uninstaller = $true
            install_directory_removed = $true
            start_menu_shortcut_removed = $true
            hkcu_uninstall_registration_removed = $true
            temporary_uninstall_helper_self_deleted = $true
            user_configuration_preserved_after_uninstall = $true
            monitor_brightness_unchanged = $true
            touch_device_status_unchanged = $true
            reboot_after_uninstall = $false
        }
        device_snapshots = [ordered]@{
            brightness_devices = $brightnessBefore.Count
            touch_devices = $touchBefore.Count
            boot_time_unchanged_during_test = $bootBefore -eq $bootAfter
        }
        limitations = @(
            'The lifecycle ran on one local Windows 11 device only.',
            'A reboot was intentionally not performed automatically.',
            'The installer uses the confirmed 屏幕清洁模式 identity.',
            'The package is unsigned.'
        )
    }
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    $resultWritten = $true
    $markdown = @"
# M5 PRE-RC Install Lifecycle Result

| Field | Value |
| --- | --- |
| Result | PASS_WITH_RESTART_NOT_RUN |
| Candidate | $candidateId |
| Application SHA-256 | $sourceHash |
| Installer SHA-256 | $installerHash |
| Scope | Per-user PRE-RC installer on one local Windows 11 device |
| Clean install | PASS |
| Installed application smoke | PASS |
| Overwrite install | PASS |
| Configuration preserved and reloaded | PASS |
| Uninstall through installed uninstaller | PASS |
| Program directory / shortcut / HKCU uninstall entry removed | PASS / PASS / PASS |
| Temporary uninstall helper self-deleted | PASS |
| User configuration retained | PASS |
| Brightness / touch-device status unchanged | PASS / PASS |
| Reboot-after-uninstall check | NOT_RUN |
| Installer signature | UNSIGNED PRE-RC |

This historical M5-named script produces evidence for M6-TC-007 but does not close it. M5 theme migration, formal candidate identity, clean-machine coverage, and the required reboot-after-uninstall verification remain release gates.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
    Write-Output 'M5 PRE-RC install lifecycle: PASS_WITH_RESTART_NOT_RUN'
    Write-Output "Evidence: $evidenceDirectory"
}
catch {
    if (-not $resultWritten) {
        [ordered]@{
            result = 'FAIL'
            failed_at = (Get-Date).ToString('O')
            error = $_.Exception.Message
            install_directory_exists = Test-Path -LiteralPath $installDirectory
            shortcut_exists = Test-Path -LiteralPath $shortcut
            uninstall_registry_exists = Test-Path -LiteralPath $uninstallRegistry
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    }
    throw
}
