param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$existing = @(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0) { throw 'ScreenCleaningWizard is already running.' }

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$acceptanceRoot = Join-Path $root 'artifacts\M3\cloth-acceptance'
$sessionDirectory = Join-Path $acceptanceRoot $timestamp
$stateDirectory = Join-Path $sessionDirectory 'state'
New-Item -ItemType Directory -Force -Path $sessionDirectory | Out-Null
Set-Content -LiteralPath (Join-Path $acceptanceRoot 'active-session.txt') -Value $sessionDirectory -Encoding UTF8

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
$application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
    '--acceptance-auto-start-ms', '500',
    '--log-dir', $sessionDirectory,
    '--state-dir', $stateDirectory
) -PassThru

$deadline = [DateTime]::UtcNow.AddSeconds(15)
$applicationLog = $null
do {
    Start-Sleep -Milliseconds 100
    $applicationLog = Get-ChildItem -LiteralPath $sessionDirectory -Filter "application-*-$($application.Id).csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($null -ne $applicationLog -and (Get-Content -LiteralPath $applicationLog.FullName -Raw) -match ',configuration_shown,') { break }
} while ([DateTime]::UtcNow -lt $deadline)
if ($null -eq $applicationLog) { throw 'The cloth acceptance application did not become ready.' }

[ordered]@{
    session_id = $timestamp
    started_at = (Get-Date).ToString('O')
    configuration = $Configuration
    application_process_id = $application.Id
    application_log = $applicationLog.FullName
} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'session.json') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $sessionDirectory 'ready.txt') -Value (Get-Date).ToString('O') -Encoding UTF8

Write-Output 'M3 cloth acceptance session: READY'
Write-Output "Session: $sessionDirectory"
Write-Output "Application PID: $($application.Id)"
