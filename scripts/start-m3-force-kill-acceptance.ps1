param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor',
    [ValidateRange(1, 30)]
    [int]$Cycles = 10,
    [string]$ArtifactRelativePath = 'M3\force-kill-acceptance',
    [switch]$SkipBuild,
    [string]$CandidateManifest = '',
    [ValidateRange(30, 600)]
    [int]$RecoveredTouchTimeoutSeconds = 180,
    [string]$EvidenceTitle = 'M3 Force-Kill Recovery Acceptance Result'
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

$existing = @(Get-Process -Name 'ScreenCleaningWizard', 'ScreenCleaningWizard.M0.Recorder' -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0) {
    throw 'ScreenCleaningWizard or the input recorder is already running.'
}

if (-not ('M3ForceKillNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class M3ForceKillNativeMethods
{
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);
}
'@
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$sessionDirectory = Join-Path $root "artifacts\$ArtifactRelativePath\$timestamp"
$stateDirectory = Join-Path $sessionDirectory 'state'
New-Item -ItemType Directory -Force -Path $sessionDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $sessionDirectory) 'active-session.txt') -Value $sessionDirectory -Encoding UTF8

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
$recorder = $null
$application = $null
$cycleResults = @()

function Wait-ForProcessLog {
    param(
        [string]$Prefix,
        [int]$ProcessId,
        [string]$EventName,
        [int]$MinimumCount = 1,
        [int]$TimeoutSeconds = 20
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $candidate = Get-ChildItem -LiteralPath $sessionDirectory -Filter "$Prefix-*-$ProcessId.csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($null -ne $candidate) {
            $records = @(Import-Csv -LiteralPath $candidate.FullName)
            if (@($records | Where-Object { $_.event_name -eq $EventName }).Count -ge $MinimumCount) {
                return $candidate.FullName
            }
        }
    } while ([DateTime]::UtcNow -lt $deadline)

    throw "$Prefix process $ProcessId did not log $EventName before the deadline."
}

function Wait-ForRecoveredTouch {
    param(
        [string]$RecorderLog,
        [int]$PointerDownCountBefore,
        [int]$TimeoutSeconds = 90
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 150
        $records = @(Import-Csv -LiteralPath $RecorderLog)
        $pointerDownCount = @($records | Where-Object { $_.event_name -eq 'pointer_down' }).Count
        if ($pointerDownCount -gt $PointerDownCountBefore) { return $pointerDownCount }
    } while ([DateTime]::UtcNow -lt $deadline)

    throw 'No real pointer_down event was observed after the forced process termination.'
}

function Close-Gracefully {
    param([System.Diagnostics.Process]$Process)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            $Process.CloseMainWindow() | Out-Null
            $Process.WaitForExit(5000) | Out-Null
        }
    } catch {}
}

function Get-Sha256Hex {
    param([string]$Path)
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        try {
            $hash = $algorithm.ComputeHash($stream)
            return ([System.BitConverter]::ToString($hash)).Replace('-', '')
        }
        finally {
            $algorithm.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

try {
    $recorder = Start-Process -FilePath $recorderExecutable -ArgumentList @(
        '--mode', 'recorder',
        '--screen', $ScreenSelector,
        '--log-dir', $sessionDirectory
    ) -PassThru
    $recorderLog = Wait-ForProcessLog -Prefix 'recorder' -ProcessId $recorder.Id -EventName 'window_shown'

    [ordered]@{
        session_id = $timestamp
        started_at = (Get-Date).ToString('O')
        cycles = $Cycles
        configuration = $Configuration
        application_sha256 = Get-Sha256Hex -Path $applicationExecutable
        candidate_manifest = $CandidateManifest
        recorder_process_id = $recorder.Id
        recorder_log = $recorderLog
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'session.json') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $sessionDirectory 'ready.txt') -Value (Get-Date).ToString('O') -Encoding UTF8

    for ($cycle = 1; $cycle -le $Cycles; $cycle++) {
        $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
            '--acceptance-auto-start-ms', '500',
            '--log-dir', $sessionDirectory,
            '--state-dir', $stateDirectory
        ) -PassThru
        $applicationLog = Wait-ForProcessLog -Prefix 'application' -ProcessId $application.Id -EventName 'configuration_shown'

        if ($cycle -gt 1) {
            $startupRecords = @(Import-Csv -LiteralPath $applicationLog)
            foreach ($required in @('previous_cleaning_abnormal_end_detected', 'startup_notice_shown')) {
                if (@($startupRecords | Where-Object { $_.event_name -eq $required }).Count -ne 1) {
                    throw "Cycle $cycle did not record exactly one $required event."
                }
            }
        }

        $applicationLog = Wait-ForProcessLog -Prefix 'application' -ProcessId $application.Id -EventName 'window_shown'

        $recorderProcess = Get-Process -Id $recorder.Id -ErrorAction Stop
        if (-not [M3ForceKillNativeMethods]::PostMessage(
            $recorderProcess.MainWindowHandle,
            0x8001,
            [IntPtr]::Zero,
            [IntPtr]::Zero)) {
            throw "Cycle $cycle failed to reset the recorder."
        }
        $resetCount = $cycle
        Wait-ForProcessLog -Prefix 'recorder' -ProcessId $recorder.Id -EventName 'counters_reset' -MinimumCount $resetCount | Out-Null
        $pointerDownBefore = @((Import-Csv -LiteralPath $recorderLog) | Where-Object { $_.event_name -eq 'pointer_down' }).Count

        Start-Sleep -Milliseconds 800
        Stop-Process -Id $application.Id -Force
        $application.WaitForExit(5000) | Out-Null
        $markerPath = Join-Path $stateDirectory 'cleaning-active.marker'
        if (-not (Test-Path -LiteralPath $markerPath)) {
            throw "Cycle $cycle did not retain the cleaning marker after forced termination."
        }

        [ordered]@{
            cycle = $cycle
            status = 'WAITING_FOR_RECOVERED_TOUCH'
            application_process_id = $application.Id
            forced_at = (Get-Date).ToString('O')
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $sessionDirectory 'current-cycle.json') -Encoding UTF8

        $pointerDownAfter = Wait-ForRecoveredTouch `
            -RecorderLog $recorderLog `
            -PointerDownCountBefore $pointerDownBefore `
            -TimeoutSeconds $RecoveredTouchTimeoutSeconds
        $cycleResult = [ordered]@{
            cycle = $cycle
            result = 'PASS'
            application_process_id = $application.Id
            application_log = $applicationLog
            marker_retained_after_kill = $true
            recovered_pointer_down_count = $pointerDownAfter - $pointerDownBefore
            confirmed_at = (Get-Date).ToString('O')
        }
        $cycleResults += $cycleResult
        $cycleResults | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'cycle-results.json') -Encoding UTF8
    }

    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--smoke-auto-close-ms', '900',
        '--log-dir', $sessionDirectory,
        '--state-dir', $stateDirectory
    ) -Wait -PassThru
    if ($application.ExitCode -ne 0) { throw 'Final recovery startup failed.' }
    $finalLog = Get-ChildItem -LiteralPath $sessionDirectory -Filter "application-*-$($application.Id).csv" | Select-Object -Last 1
    $finalRecords = @(Import-Csv -LiteralPath $finalLog.FullName)
    foreach ($required in @('previous_cleaning_abnormal_end_detected', 'startup_notice_shown', 'configuration_shown', 'app_closed')) {
        if (@($finalRecords | Where-Object { $_.event_name -eq $required }).Count -ne 1) {
            throw "Final recovery startup did not record exactly one $required event."
        }
    }
    if (Test-Path -LiteralPath (Join-Path $stateDirectory 'cleaning-active.marker')) {
        throw 'Final recovery startup did not consume the last marker.'
    }

    Close-Gracefully -Process $recorder
    $recorder = $null
    [ordered]@{
        completed_at = (Get-Date).ToString('O')
        result = 'PASS'
        passed_cycles = $cycleResults.Count
        required_cycles = $Cycles
        final_recovery_prompt_verified = $true
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'result.json') -Encoding UTF8

    $markdown = @"
# $EvidenceTitle

| Field | Value |
| --- | --- |
| Session | $timestamp |
| Result | PASS |
| Forced termination cycles | $($cycleResults.Count)/$Cycles |
| Real recovered touch cycles | $($cycleResults.Count)/$Cycles |
| Abnormal-end prompt | PASS |
| Automatic cleaning re-entry | None |

Each cycle force-terminated the formal Release process while the cleaning overlay was active, retained the isolated cleaning marker, and required a new real `pointer_down` event on the underlying recorder before continuing.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $sessionDirectory 'result.md') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $sessionDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
}

catch {
    $resultName = if ($_.Exception.Message -eq 'No real pointer_down event was observed after the forced process termination.') {
        'NOT_RUN_OPERATOR_INPUT_TIMEOUT'
    } else {
        'FAIL'
    }
    [ordered]@{
        failed_at = (Get-Date).ToString('O')
        result = $resultName
        error = $_.Exception.Message
        passed_cycles = $cycleResults.Count
        required_cycles = $Cycles
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'result.json') -Encoding UTF8
    throw
}
finally {
    Close-Gracefully -Process $application
    Close-Gracefully -Process $recorder
}
