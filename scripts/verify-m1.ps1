param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$executable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
$logDirectory = Join-Path $root 'artifacts\M1\verification-logs'
New-Item -ItemType Directory -Force -Path $logDirectory | Out-Null
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$before = @(Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' -ErrorAction SilentlyContinue).Count
$process = Start-Process -FilePath $executable -ArgumentList @('--smoke-auto-close-ms','1200','--log-dir',$logDirectory) -Wait -PassThru
if ($process.ExitCode -ne 0) { throw "M1 startup smoke failed with exit code $($process.ExitCode)." }

$logs = @(Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime)
if ($logs.Count -le $before) { throw 'M1 startup smoke did not create an application log.' }
$content = Get-Content -LiteralPath $logs[-1].FullName -Raw
foreach ($required in @('app_started','configuration_shown','app_closed')) {
    if ($content -notmatch ",$required,") { throw "M1 startup smoke is missing event: $required" }
}
if ($content -match ',start_requested,') { throw 'Application entered the start flow without user action.' }
$brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
if (($brightnessBefore -join ',') -ne ($brightnessAfter -join ',')) {
    throw "System display brightness changed during M1 smoke: before=$($brightnessBefore -join ',') after=$($brightnessAfter -join ',')"
}
$forbiddenBrightnessApis = Get-ChildItem -LiteralPath (Join-Path $root 'src\ScreenCleaningWizard') -Filter '*.cs' | Select-String -Pattern 'WmiSetBrightness|SetMonitorBrightness|SetDeviceGammaRamp'
if ($forbiddenBrightnessApis) { throw "A system brightness mutation API was found:`n$($forbiddenBrightnessApis | Out-String)" }

Write-Output 'M1 automated verification: PASS'
Write-Output "Evidence: $($logs[-1].FullName)"
Write-Output "System brightness unchanged: $($brightnessBefore -join ',')"
