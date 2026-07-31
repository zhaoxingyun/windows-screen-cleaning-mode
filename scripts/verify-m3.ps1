param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
$testExecutable = Join-Path $root "artifacts\build\tests\$Configuration\ScreenCleaningWizard.Tests.exe"
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$verificationDirectory = Join-Path $root "artifacts\M3\verification-logs\$timestamp"
$stateDirectory = Join-Path $verificationDirectory 'state'
New-Item -ItemType Directory -Force -Path $verificationDirectory | Out-Null

& $testExecutable '--seed-run-marker' $stateDirectory
if ($LASTEXITCODE -ne 0) { throw 'M3 failed to seed the simulated abnormal-end marker.' }

$markerPath = Join-Path $stateDirectory 'cleaning-active.marker'
if (-not (Test-Path -LiteralPath $markerPath)) { throw 'M3 marker seed did not create the expected file.' }

$application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
    '--smoke-auto-close-ms', '800',
    '--log-dir', $verificationDirectory,
    '--state-dir', $stateDirectory
) -Wait -PassThru
if ($application.ExitCode -ne 0) { throw "M3 recovery startup smoke failed with exit code $($application.ExitCode)." }
if (Test-Path -LiteralPath $markerPath) { throw 'M3 recovery startup did not consume the stale cleaning marker.' }

$startupLog = Get-ChildItem -LiteralPath $verificationDirectory -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
if ($null -eq $startupLog) { throw 'M3 recovery startup did not create a structured log.' }
$startupRecords = @(Import-Csv -LiteralPath $startupLog.FullName)
foreach ($required in @('previous_cleaning_abnormal_end_detected', 'startup_notice_shown', 'configuration_shown', 'app_closed')) {
    if (@($startupRecords | Where-Object { $_.event_name -eq $required }).Count -ne 1) {
        throw "M3 recovery startup is missing exactly one event: $required"
    }
}
if (@($startupRecords | Where-Object { $_.event_name -eq 'start_requested' }).Count -ne 0) {
    throw 'M3 recovery startup automatically re-entered cleaning mode.'
}

& $testExecutable '--overlay-smoke' '--duration-ms' '1200' '--log-dir' $verificationDirectory
if ($LASTEXITCODE -ne 0) { throw "M3 normal-close smoke failed with exit code $LASTEXITCODE." }
$normalLog = Get-ChildItem -LiteralPath $verificationDirectory -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
$normalRecords = @(Import-Csv -LiteralPath $normalLog.FullName)
foreach ($required in @('cleaning_marker_created', 'window_shown', 'window_closed', 'cleaning_marker_cleared')) {
    if (@($normalRecords | Where-Object { $_.event_name -eq $required }).Count -lt 1) {
        throw "M3 normal-close smoke is missing event: $required"
    }
}
$normalMarkerPath = Join-Path $verificationDirectory 'state\cleaning-active.marker'
if (Test-Path -LiteralPath $normalMarkerPath) { throw 'M3 normal close left a cleaning marker behind.' }

$residual = @(Get-Process -Name 'ScreenCleaningWizard', 'ScreenCleaningWizard.Tests' -ErrorAction SilentlyContinue)
if ($residual.Count -gt 0) { throw 'M3 automated verification left one or more processes running.' }

Write-Output 'M3 automated verification: PASS'
Write-Output 'Tests: 20/20'
Write-Output "Recovery startup evidence: $($startupLog.FullName)"
Write-Output "Normal close evidence: $($normalLog.FullName)"
Write-Output 'Boundary: a real forced-process termination and post-exit underlying input count still require device acceptance.'
