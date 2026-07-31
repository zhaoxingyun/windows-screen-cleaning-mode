param(
    [int]$Rounds = 30,
    [int]$IdleSeconds = 30,
    [int]$ScreenIndex = 0
)

$ErrorActionPreference = 'Stop'

if ($Rounds -lt 1) { throw 'Rounds must be at least 1.' }
if ($IdleSeconds -lt 5) { throw 'IdleSeconds must be at least 5.' }
if ($ScreenIndex -lt 0) { throw 'ScreenIndex must be non-negative.' }

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'
$performanceDirectory = Join-Path $prototypeRoot 'build\performance'

if (-not (Test-Path -LiteralPath $executablePath)) {
    & (Join-Path $PSScriptRoot 'build.ps1')
}

New-Item -ItemType Directory -Force -Path $performanceDirectory | Out-Null
$timestamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$roundResults = @()

for ($round = 1; $round -le $Rounds; $round++) {
    $process = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--screen',"$ScreenIndex",'--auto-close-ms','850','--log-dir',$logDirectory) -PassThru
    $process.WaitForExit(8000) | Out-Null
    if (-not $process.HasExited) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        throw "Performance round $round did not exit on time."
    }

    $log = Get-ChildItem -LiteralPath $logDirectory -Filter "overlay-*-$($process.Id).csv" | Select-Object -Last 1
    if ($null -eq $log) { throw "Performance round $round log was not found." }
    $rows = Import-Csv -LiteralPath $log.FullName
    $shown = $rows | Where-Object { $_.event_name -eq 'window_shown' } | Select-Object -Last 1
    $closeRequested = $rows | Where-Object { $_.event_name -eq 'close_requested' } | Select-Object -Last 1
    $closed = $rows | Where-Object { $_.event_name -eq 'window_closed' } | Select-Object -Last 1
    if ($null -eq $shown -or $null -eq $closeRequested -or $null -eq $closed) {
        throw "Performance round $round is missing lifecycle events."
    }

    $roundResults += [pscustomobject]@{
        Round = $round
        EntryMs = [int]$shown.elapsed_ms
        ExitMs = [int]$closed.elapsed_ms - [int]$closeRequested.elapsed_ms
        ProcessLifetimeMs = [int]$closed.elapsed_ms
        Log = $log.Name
    }
}

$roundCsv = Join-Path $performanceDirectory "rounds-$timestamp.csv"
$roundResults | Export-Csv -LiteralPath $roundCsv -NoTypeInformation -Encoding UTF8

function Get-Percentile95([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $index = [Math]::Max(0, [Math]::Ceiling($sorted.Count * 0.95) - 1)
    return $sorted[$index]
}

$entryValues = @($roundResults | ForEach-Object { [double]$_.EntryMs })
$exitValues = @($roundResults | ForEach-Object { [double]$_.ExitMs })

$idleAutoCloseMs = ($IdleSeconds + 15) * 1000
$idleProcess = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--screen',"$ScreenIndex",'--auto-close-ms',"$idleAutoCloseMs",'--log-dir',$logDirectory) -PassThru
$idleLog = $null
$readyDeadline = [DateTime]::UtcNow.AddSeconds(8)
do {
    Start-Sleep -Milliseconds 100
    $candidate = Get-ChildItem -LiteralPath $logDirectory -Filter "overlay-*-$($idleProcess.Id).csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($null -ne $candidate -and (Get-Content -LiteralPath $candidate.FullName -Raw) -match 'window_shown') {
        $idleLog = $candidate
    }
} while ($null -eq $idleLog -and -not $idleProcess.HasExited -and [DateTime]::UtcNow -lt $readyDeadline)

if ($null -eq $idleLog) {
    if (-not $idleProcess.HasExited) { Stop-Process -Id $idleProcess.Id -Force -ErrorAction SilentlyContinue }
    throw 'Idle performance overlay did not become ready.'
}

$logicalProcessors = [Environment]::ProcessorCount
$idleSamples = @()
$idleProcess.Refresh()
$previousCpuMs = $idleProcess.TotalProcessorTime.TotalMilliseconds
for ($second = 1; $second -le $IdleSeconds; $second++) {
    Start-Sleep -Seconds 1
    $idleProcess.Refresh()
    if ($idleProcess.HasExited) {
        throw "Idle performance overlay exited before sample $second of $IdleSeconds."
    }
    $currentCpuMs = $idleProcess.TotalProcessorTime.TotalMilliseconds
    $deltaCpuMs = $currentCpuMs - $previousCpuMs
    $previousCpuMs = $currentCpuMs
    $idleSamples += [pscustomobject]@{
        Second = $second
        CpuPercent = [Math]::Round(($deltaCpuMs / (1000.0 * $logicalProcessors)) * 100.0, 3)
        WorkingSetMB = [Math]::Round($idleProcess.WorkingSet64 / 1MB, 3)
        PrivateMemoryMB = [Math]::Round($idleProcess.PrivateMemorySize64 / 1MB, 3)
        HandleCount = $idleProcess.HandleCount
    }
}

$idleProcess.WaitForExit(25000) | Out-Null
if (-not $idleProcess.HasExited) {
    Stop-Process -Id $idleProcess.Id -Force -ErrorAction SilentlyContinue
    throw 'Idle performance overlay did not exit on time.'
}

$idleCsv = Join-Path $performanceDirectory "idle-$timestamp.csv"
$idleSamples | Export-Csv -LiteralPath $idleCsv -NoTypeInformation -Encoding UTF8

$summary = [pscustomobject]@{
    Rounds = $Rounds
    EntryAverageMs = [Math]::Round(($entryValues | Measure-Object -Average).Average, 2)
    EntryP95Ms = Get-Percentile95 $entryValues
    EntryMaxMs = ($entryValues | Measure-Object -Maximum).Maximum
    ExitAverageMs = [Math]::Round(($exitValues | Measure-Object -Average).Average, 2)
    ExitP95Ms = Get-Percentile95 $exitValues
    ExitMaxMs = ($exitValues | Measure-Object -Maximum).Maximum
    IdleSeconds = $IdleSeconds
    IdleCpuAveragePercent = [Math]::Round((($idleSamples.CpuPercent | Measure-Object -Average).Average), 3)
    IdleCpuMaxPercent = ($idleSamples.CpuPercent | Measure-Object -Maximum).Maximum
    IdleWorkingSetStartMB = $idleSamples[0].WorkingSetMB
    IdleWorkingSetEndMB = $idleSamples[-1].WorkingSetMB
    IdleWorkingSetMaxMB = ($idleSamples.WorkingSetMB | Measure-Object -Maximum).Maximum
    IdlePrivateMemoryStartMB = $idleSamples[0].PrivateMemoryMB
    IdlePrivateMemoryEndMB = $idleSamples[-1].PrivateMemoryMB
    IdlePrivateMemoryMaxMB = ($idleSamples.PrivateMemoryMB | Measure-Object -Maximum).Maximum
    IdleHandleCountStart = $idleSamples[0].HandleCount
    IdleHandleCountEnd = $idleSamples[-1].HandleCount
    IdleHandleCountMax = ($idleSamples.HandleCount | Measure-Object -Maximum).Maximum
    RoundsEvidence = $roundCsv
    IdleEvidence = $idleCsv
}

$summary | Format-List
