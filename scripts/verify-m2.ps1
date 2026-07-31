param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$testExecutable = Join-Path $root "artifacts\build\tests\$Configuration\ScreenCleaningWizard.Tests.exe"
$logDirectory = Join-Path $root 'artifacts\M2\verification-logs'
New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null

Add-Type -AssemblyName System.Windows.Forms
$targetScreen = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
$expectedBounds = @($targetScreen.Bounds.X, $targetScreen.Bounds.Y, $targetScreen.Bounds.Width, $targetScreen.Bounds.Height) -join ','
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$before = @(Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' -ErrorAction SilentlyContinue).Count

& $testExecutable '--overlay-smoke' '--duration-ms' '1400' '--log-dir' $logDirectory
if ($LASTEXITCODE -ne 0) { throw "M2 overlay smoke failed with exit code $LASTEXITCODE." }

$logs = @(Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime)
if ($logs.Count -le $before) { throw 'M2 overlay smoke did not create a new structured log.' }
$records = @(Import-Csv -LiteralPath $logs[-1].FullName)
foreach ($required in @('gesture_blocking_enabled', 'bounds_applied', 'window_shown', 'input_summary', 'window_closed')) {
    if (@($records | Where-Object { $_.event_name -eq $required }).Count -eq 0) {
        throw "M2 overlay smoke is missing event: $required"
    }
}

$shown = $records | Where-Object { $_.event_name -eq 'window_shown' } | Select-Object -Last 1
if ($shown.details -notmatch 'elapsed_ms=(\d+);screen=([^;]+);bounds=(-?\d+),(-?\d+),(\d+),(\d+)') {
    throw 'M2 overlay smoke window_shown details are invalid.'
}
$elapsedMilliseconds = [int]$Matches[1]
$actualBounds = @($Matches[3], $Matches[4], $Matches[5], $Matches[6]) -join ','
if ($elapsedMilliseconds -gt 1000) { throw "M2 overlay took $elapsedMilliseconds ms to show; expected no more than 1000 ms." }
if ($actualBounds -ne $expectedBounds) { throw "M2 overlay bounds mismatch: expected=$expectedBounds actual=$actualBounds" }

$beforeProtectionLoss = $logs.Count
& $testExecutable '--protection-loss-smoke' '--duration-ms' '2500' '--log-dir' $logDirectory
if ($LASTEXITCODE -ne 0) { throw "M2 protection-loss smoke failed with exit code $LASTEXITCODE." }
$logsAfterProtectionLoss = @(Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime)
if ($logsAfterProtectionLoss.Count -le $beforeProtectionLoss) { throw 'M2 protection-loss smoke did not create a new structured log.' }
$protectionRecords = @(Import-Csv -LiteralPath $logsAfterProtectionLoss[-1].FullName)
foreach ($required in @('window_shown', 'protection_failed', 'window_closed')) {
    if (@($protectionRecords | Where-Object { $_.event_name -eq $required }).Count -eq 0) {
        throw "M2 protection-loss smoke is missing event: $required"
    }
}
$protectionClosed = $protectionRecords | Where-Object { $_.event_name -eq 'window_closed' } | Select-Object -Last 1
if ($protectionClosed.details -notmatch 'reason=ProtectionLost') {
    throw "M2 protection-loss smoke closed with an unexpected reason: $($protectionClosed.details)"
}

$brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
if (($brightnessBefore -join ',') -ne ($brightnessAfter -join ',')) {
    throw "System display brightness changed during M2 smoke: before=$($brightnessBefore -join ',') after=$($brightnessAfter -join ',')"
}

$forbiddenPatterns = 'RegisterPointerInputTarget|WmiSetBrightness|SetMonitorBrightness|SetDeviceGammaRamp|pnputil|devcon'
$forbidden = Get-ChildItem -LiteralPath (Join-Path $root 'src\ScreenCleaningWizard') -Recurse -Filter '*.cs' | Select-String -Pattern $forbiddenPatterns
if ($forbidden) { throw "A forbidden global input or device mutation API was found:`n$($forbidden | Out-String)" }

$residual = @(Get-Process -Name 'ScreenCleaningWizard', 'ScreenCleaningWizard.Tests' -ErrorAction SilentlyContinue)
if ($residual.Count -gt 0) { throw 'M2 overlay smoke left one or more processes running.' }

Write-Output 'M2 automated verification: PASS'
Write-Output "Target: $($targetScreen.DeviceName) ($expectedBounds)"
Write-Output "Overlay shown in: $elapsedMilliseconds ms"
Write-Output "System brightness unchanged: $($brightnessBefore -join ',')"
Write-Output "Evidence: $($logs[-1].FullName)"
Write-Output "Protection-loss evidence: $($logsAfterProtectionLoss[-1].FullName)"
Write-Output 'Boundary: automated smoke does not replace real touch, multi-touch, pen, or Windows gesture acceptance.'
