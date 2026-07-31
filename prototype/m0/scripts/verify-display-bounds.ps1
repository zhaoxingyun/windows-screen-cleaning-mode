$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'

if (-not (Test-Path -LiteralPath $executablePath)) {
    & (Join-Path $PSScriptRoot 'build.ps1')
}

Add-Type -AssemblyName System.Windows.Forms
$screens = @([System.Windows.Forms.Screen]::AllScreens)
$results = @()

for ($index = 0; $index -lt $screens.Count; $index++) {
    $screen = $screens[$index]
    $process = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--screen',"$index",'--auto-close-ms','900','--log-dir',$logDirectory) -PassThru
    $process.WaitForExit(8000) | Out-Null
    if (-not $process.HasExited) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        throw "Screen $index overlay did not exit on time."
    }

    $log = Get-ChildItem -LiteralPath $logDirectory -Filter "overlay-*-$($process.Id).csv" | Select-Object -Last 1
    if ($null -eq $log) {
        throw "Screen $index overlay log was not found."
    }

    $shown = Import-Csv -LiteralPath $log.FullName | Where-Object { $_.event_name -eq 'window_shown' } | Select-Object -Last 1
    if ($null -eq $shown -or $shown.details -notmatch 'bounds=(-?\d+),(-?\d+),(\d+),(\d+)') {
        throw "Screen $index window_shown bounds were not found."
    }

    $actual = @([int]$Matches[1],[int]$Matches[2],[int]$Matches[3],[int]$Matches[4])
    $expected = @($screen.Bounds.X,$screen.Bounds.Y,$screen.Bounds.Width,$screen.Bounds.Height)
    $passed = ($actual -join ',') -eq ($expected -join ',')
    $results += [pscustomobject]@{
        ScreenIndex = $index
        DeviceName = $screen.DeviceName
        Primary = $screen.Primary
        ExpectedBounds = $expected -join ','
        ActualBounds = $actual -join ','
        Passed = $passed
        Log = $log.FullName
    }
}

$results | Format-Table -AutoSize
if (@($results | Where-Object { -not $_.Passed }).Count -gt 0) {
    throw 'One or more display-bound checks failed.'
}

Write-Output "Display-bound verification: PASS ($($results.Count)/$($results.Count) screens)"
