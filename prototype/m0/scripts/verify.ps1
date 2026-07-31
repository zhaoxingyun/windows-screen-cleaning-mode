$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$buildScript = Join-Path $PSScriptRoot 'build.ps1'
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'

& $buildScript

$beforeLogs = @(Get-ChildItem -LiteralPath $logDirectory -Filter '*.csv' -ErrorAction SilentlyContinue).Count

$recorder = Start-Process -FilePath $executablePath -ArgumentList @('--mode','recorder','--auto-close-ms','800','--log-dir',$logDirectory) -Wait -PassThru
if ($recorder.ExitCode -ne 0) {
    throw "Recorder smoke test failed with exit code $($recorder.ExitCode)"
}

$overlay = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--color','gray','--brightness','medium','--screen','primary','--auto-close-ms','800','--log-dir',$logDirectory) -Wait -PassThru
if ($overlay.ExitCode -ne 0) {
    throw "Overlay smoke test failed with exit code $($overlay.ExitCode)"
}

$logs = @(Get-ChildItem -LiteralPath $logDirectory -Filter '*.csv' | Sort-Object LastWriteTime)
$newLogs = $logs.Count - $beforeLogs
if ($newLogs -lt 2) {
    throw "Smoke runs did not create enough logs. New log count: $newLogs"
}

$recentContents = ($logs | Select-Object -Last 2 | Get-Content -Raw) -join "`n"
foreach ($requiredEvent in @('gesture_blocking_enabled','window_shown','window_closed')) {
    if ($recentContents -notmatch $requiredEvent) {
        throw "A required log event is missing: $requiredEvent"
    }
}

Write-Output 'M0 automated verification: PASS'
Write-Output 'Covered: build, self-tests, recorder launch, overlay launch/auto-close, Windows Touch gesture configuration, log generation'
Write-Output 'Not covered: physical touch gestures, multi-touch, process kill, rotation, dynamic DPI, OS-reserved gestures'
