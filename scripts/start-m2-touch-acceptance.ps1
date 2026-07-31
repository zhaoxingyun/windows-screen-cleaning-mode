param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor',
    [string]$ArtifactRelativePath = 'M2\touch-acceptance',
    [int]$PostOverlayWaitSeconds = 0,
    [string]$SummaryScriptPath = '',
    [string]$SessionLabel = 'M2 real-device acceptance session',
    [switch]$SkipBuild,
    [string]$CandidateManifest = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$prototypeRoot = Join-Path $root 'prototype\m0'
$recorderExecutable = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.Recorder.exe'

if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration
}
if (-not (Test-Path -LiteralPath $recorderExecutable)) {
    & (Join-Path $prototypeRoot 'scripts\build.ps1')
}

$existing = @(Get-Process -Name 'ScreenCleaningWizard', 'ScreenCleaningWizard.Automation', 'ScreenCleaningWizard.M0.Recorder' -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0) {
    throw 'ScreenCleaningWizard or the input recorder is already running. Close it before starting acceptance.'
}

Add-Type -AssemblyName System.Windows.Forms
$screens = @([System.Windows.Forms.Screen]::AllScreens)
if ($ScreenSelector.Equals('cursor', [StringComparison]::OrdinalIgnoreCase)) {
    $targetScreen = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
}
elseif ($ScreenSelector.Equals('primary', [StringComparison]::OrdinalIgnoreCase)) {
    $targetScreen = [System.Windows.Forms.Screen]::PrimaryScreen
}
else {
    $screenIndex = 0
    if (-not [int]::TryParse($ScreenSelector, [ref]$screenIndex) -or $screenIndex -lt 0 -or $screenIndex -ge $screens.Count) {
        throw "ScreenSelector must be cursor, primary, or a valid non-negative screen index. Screen count: $($screens.Count)."
    }
    $targetScreen = $screens[$screenIndex]
}

if (-not ('M2TouchMetrics' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class M2TouchMetrics
{
    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int index);
}
'@
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$sessionDirectory = Join-Path $root "artifacts\$ArtifactRelativePath\$timestamp"
New-Item -ItemType Directory -Force -Path $sessionDirectory | Out-Null
$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $applicationExecutable -PathType Leaf)) {
    throw "Application executable was not found: $applicationExecutable"
}
if (-not [string]::IsNullOrWhiteSpace($CandidateManifest)) {
    $CandidateManifest = (Resolve-Path -LiteralPath $CandidateManifest).Path
    $candidate = Get-Content -Raw -LiteralPath $CandidateManifest | ConvertFrom-Json
    $candidateExecutable = @($candidate.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
    if ($candidateExecutable.Count -ne 1) { throw 'The candidate manifest must contain exactly one ScreenCleaningWizard.exe entry.' }
    $expectedHash = [string]$candidateExecutable[0].sha256
    $actualHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
    if (-not $actualHash.Equals($expectedHash, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The application is not the frozen candidate. Expected $expectedHash but found $actualHash."
    }
}
$operatingSystem = Get-CimInstance Win32_OperatingSystem
$touchDevices = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
    $_.FriendlyName -match 'Touch|Pen'
} | Select-Object Status, Class, FriendlyName, InstanceId)
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$sessionMetadata = [ordered]@{
    session_id = $timestamp
    started_at = (Get-Date).ToString('O')
    configuration = $Configuration
    application_sha256 = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
    candidate_manifest = $CandidateManifest
    os_caption = $operatingSystem.Caption
    os_version = $operatingSystem.Version
    os_build = $operatingSystem.BuildNumber
    target_screen = [ordered]@{
        selector = $ScreenSelector
        device_name = $targetScreen.DeviceName
        primary = $targetScreen.Primary
        x = $targetScreen.Bounds.X
        y = $targetScreen.Bounds.Y
        width = $targetScreen.Bounds.Width
        height = $targetScreen.Bounds.Height
    }
    maximum_touch_points = [M2TouchMetrics]::GetSystemMetrics(95)
    brightness_before = $brightnessBefore
    touch_and_pen_devices = $touchDevices
}
$sessionMetadata | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'session.json') -Encoding UTF8

function Wait-ForLogEvent {
    param(
        [string]$Prefix,
        [int]$ProcessId,
        [string]$EventName,
        [int]$TimeoutSeconds = 15
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $candidate = Get-ChildItem -LiteralPath $sessionDirectory -Filter "$Prefix-*-$ProcessId.csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($null -ne $candidate -and (Get-Content -LiteralPath $candidate.FullName -Raw) -match ",$EventName,") {
            return $candidate.FullName
        }
    } while ([DateTime]::UtcNow -lt $deadline)

    throw "$Prefix process $ProcessId did not log $EventName before the readiness deadline."
}

$recorder = $null
$application = $null
try {
    $recorder = Start-Process -FilePath $recorderExecutable -ArgumentList @(
        '--mode', 'recorder',
        '--screen', $ScreenSelector,
        '--log-dir', $sessionDirectory
    ) -PassThru
    $recorderLog = Wait-ForLogEvent -Prefix 'recorder' -ProcessId $recorder.Id -EventName 'window_shown'

    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @('--log-dir', $sessionDirectory) -PassThru
    $applicationLog = Wait-ForLogEvent -Prefix 'application' -ProcessId $application.Id -EventName 'configuration_shown'

    $processMetadata = [ordered]@{
        recorder_process_id = $recorder.Id
        application_process_id = $application.Id
        recorder_log = $recorderLog
        application_log = $applicationLog
    }
    $processMetadata | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $sessionDirectory 'processes.json') -Encoding UTF8

    $watcherScript = Join-Path $PSScriptRoot 'watch-m2-touch-acceptance.ps1'
    if ([string]::IsNullOrWhiteSpace($SummaryScriptPath)) {
        $SummaryScriptPath = Join-Path $PSScriptRoot 'summarize-m2-touch-acceptance.ps1'
    }
    $watcherOutput = Join-Path $sessionDirectory 'watcher-output.log'
    $watcherError = Join-Path $sessionDirectory 'watcher-error.log'
    $watcher = Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', $watcherScript,
        '-SessionDirectory', $sessionDirectory,
        '-ApplicationProcessId', $application.Id,
        '-RecorderProcessId', $recorder.Id,
        '-PostOverlayWaitSeconds', $PostOverlayWaitSeconds,
        '-SummaryScriptPath', $SummaryScriptPath
    ) -WindowStyle Hidden -RedirectStandardOutput $watcherOutput -RedirectStandardError $watcherError -PassThru

    [ordered]@{
        watcher_process_id = $watcher.Id
        session_directory = $sessionDirectory
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $sessionDirectory 'watcher.json') -Encoding UTF8

    $activeDirectory = Join-Path $root "artifacts\$ArtifactRelativePath"
    Set-Content -LiteralPath (Join-Path $activeDirectory 'active-session.txt') -Value $sessionDirectory -Encoding UTF8

    Write-Output "$SessionLabel`: READY"
    Write-Output "Session: $sessionDirectory"
    Write-Output "Target screen: $($targetScreen.DeviceName) ($($targetScreen.Bounds.X),$($targetScreen.Bounds.Y),$($targetScreen.Bounds.Width),$($targetScreen.Bounds.Height))"
    Write-Output "Maximum touch points: $([M2TouchMetrics]::GetSystemMetrics(95))"
    Write-Output "Recorder PID: $($recorder.Id)"
    Write-Output "Application PID: $($application.Id)"
    Write-Output "Watcher PID: $($watcher.Id)"
}
catch {
    foreach ($process in @($application, $recorder)) {
        if ($null -ne $process -and -not $process.HasExited) {
            $process.CloseMainWindow() | Out-Null
        }
    }
    throw
}
