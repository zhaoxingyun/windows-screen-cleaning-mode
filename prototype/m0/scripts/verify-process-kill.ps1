$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'

if (-not (Test-Path -LiteralPath $executablePath)) {
    & (Join-Path $PSScriptRoot 'build.ps1')
}

$process = $null
$overlayLogPath = $null
$existingLogs = @{}
Get-ChildItem -LiteralPath $logDirectory -Filter 'overlay-*.csv' -ErrorAction SilentlyContinue | ForEach-Object {
    $existingLogs[$_.FullName] = $true
}
try {
    $process = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--color','black','--brightness','medium','--screen','primary','--auto-close-ms','30000','--log-dir',$logDirectory) -PassThru
    $deadline = [DateTime]::UtcNow.AddSeconds(8)
    do {
        Start-Sleep -Milliseconds 100
        $process.Refresh()
        $newLog = Get-ChildItem -LiteralPath $logDirectory -Filter 'overlay-*.csv' -ErrorAction SilentlyContinue |
            Where-Object { -not $existingLogs.ContainsKey($_.FullName) } |
            Sort-Object LastWriteTime |
            Select-Object -Last 1
        if ($null -ne $newLog -and (Get-Content -LiteralPath $newLog.FullName -Raw) -match 'window_shown') {
            $overlayLogPath = $newLog.FullName
        }
    } while (-not $process.HasExited -and $null -eq $overlayLogPath -and [DateTime]::UtcNow -lt $deadline)

    if ($process.HasExited) {
        throw "Overlay exited before the kill test. Exit code: $($process.ExitCode)"
    }

    if ($null -eq $overlayLogPath) {
        throw 'The overlay did not log window_shown before the kill deadline.'
    }

    Stop-Process -Id $process.Id -Force
    $process.WaitForExit(5000) | Out-Null

    if (Get-Process -Id $process.Id -ErrorAction SilentlyContinue) {
        throw "Overlay process still exists after forced termination: $($process.Id)"
    }

    Write-Output "Forced process termination: PASS (PID $($process.Id))"
    Write-Output "Readiness evidence: $overlayLogPath"
    Write-Output 'This proves process/window cleanup only. Real touch recovery still requires a touch device.'
}
finally {
    if ($null -ne $process -and -not $process.HasExited) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
}
