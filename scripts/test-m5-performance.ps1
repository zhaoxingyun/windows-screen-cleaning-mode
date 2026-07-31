param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateRange(30, 7200)]
    [int]$IdleDurationSeconds = 600,
    [ValidateRange(1, 60)]
    [int]$SampleIntervalSeconds = 5,
    [string]$StabilityEvidenceDirectory,
    [string]$CandidateManifest,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration
}

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $applicationExecutable -PathType Leaf)) {
    throw "Application executable was not found: $applicationExecutable"
}
$applicationHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
if ([string]::IsNullOrWhiteSpace($CandidateManifest)) {
    $candidateManifestFile = Get-ChildItem -LiteralPath (Join-Path $root 'artifacts\M5\pre-rc') -Filter 'release-manifest.json' -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notlike '*\portable-smoke\*' } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($null -eq $candidateManifestFile) { throw 'A frozen PRE-RC release manifest is required for the M5 performance test.' }
    $CandidateManifest = $candidateManifestFile.FullName
}
$CandidateManifest = (Resolve-Path -LiteralPath $CandidateManifest).Path
$candidate = Get-Content -Raw -LiteralPath $CandidateManifest | ConvertFrom-Json
$candidateExecutable = @($candidate.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
if ($candidateExecutable.Count -ne 1) { throw 'The candidate manifest must contain exactly one ScreenCleaningWizard.exe entry.' }
$expectedApplicationHash = [string]$candidateExecutable[0].sha256
if (-not $applicationHash.Equals($expectedApplicationHash, [StringComparison]::OrdinalIgnoreCase)) {
    throw "The build executable is not the frozen PRE-RC candidate. Expected $expectedApplicationHash but found $applicationHash. Restore the packaged executable before testing."
}
if (@(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'ScreenCleaningWizard is already running. Close it before the M5 performance test.'
}

if ([string]::IsNullOrWhiteSpace($StabilityEvidenceDirectory)) {
    $stabilityResult = Get-ChildItem -LiteralPath (Join-Path $root 'artifacts\M5\stability') -Filter 'result.json' -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Where-Object { (Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json).result -eq 'PASS' } |
        Select-Object -First 1
    if ($null -eq $stabilityResult) { throw 'A passing M5 stability result is required for the entry/exit measurements.' }
    $StabilityEvidenceDirectory = Split-Path -Parent $stabilityResult.FullName
}
$StabilityEvidenceDirectory = (Resolve-Path -LiteralPath $StabilityEvidenceDirectory).Path
$stabilityJson = Get-Content -Raw -LiteralPath (Join-Path $StabilityEvidenceDirectory 'result.json') | ConvertFrom-Json
if ($stabilityJson.result -ne 'PASS' -or [int]$stabilityJson.cycles_passed -lt 30) {
    throw 'The selected stability evidence must contain at least 30 passing entry/exit cycles.'
}

if (-not ('M5PerformanceNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class M5PerformanceNativeMethods
{
    public delegate bool EnumWindowsCallback(IntPtr windowHandle, IntPtr parameter);
    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr parameter);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr windowHandle, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr windowHandle, StringBuilder text, int maximumCount);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr windowHandle);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll")]
    public static extern uint SetThreadExecutionState(uint executionState);

    public static IntPtr FindVisibleWindowByTitle(uint targetProcessId, string title)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr handle, IntPtr parameter)
        {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (processId != targetProcessId || !IsWindowVisible(handle)) return true;
            StringBuilder text = new StringBuilder(512);
            GetWindowText(handle, text, text.Capacity);
            if (text.ToString() == title)
            {
                found = handle;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@
}

function Wait-Until {
    param([scriptblock]$Condition, [string]$FailureMessage, [int]$TimeoutMilliseconds = 15000)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMilliseconds)
    do {
        $value = & $Condition
        if ($value) { return $value }
        Start-Sleep -Milliseconds 50
    } while ([DateTime]::UtcNow -lt $deadline)
    throw $FailureMessage
}

function Read-Records {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @(Import-Csv -LiteralPath $Path)
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5\performance\$timestamp"
$stateDirectory = Join-Path $evidenceDirectory 'state'
New-Item -ItemType Directory -Force -Path $stateDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

$application = $null
$samples = @()
$executionStateApplied = $false
try {
    $continuousSystemAndDisplayRequired = [Convert]::ToUInt32('80000003', 16)
    if ([M5PerformanceNativeMethods]::SetThreadExecutionState($continuousSystemAndDisplayRequired) -eq 0) {
        throw 'Could not hold the benchmark power state.'
    }
    $executionStateApplied = $true
    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '500',
        '--log-dir', $evidenceDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru
    $applicationLog = Wait-Until -FailureMessage 'The application log was not created.' -Condition {
        Get-ChildItem -LiteralPath $evidenceDirectory -Filter "application-*-$($application.Id).csv" -ErrorAction SilentlyContinue |
            Select-Object -Last 1 -ExpandProperty FullName
    }
    Wait-Until -FailureMessage 'The cleaning overlay did not become active.' -Condition {
        $records = Read-Records -Path $applicationLog
        @($records | Where-Object { $_.event_name -eq 'window_shown' }).Count -eq 1
    } | Out-Null
    Wait-Until -FailureMessage 'The cleaning overlay window was not found.' -Condition {
        [M5PerformanceNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式 - 清洁中')
    } | Out-Null

    Start-Sleep -Seconds 5
    $logicalProcessorCount = [Math]::Max(1, [Environment]::ProcessorCount)
    $previousWall = [DateTime]::UtcNow
    $application.Refresh()
    $previousCpu = $application.TotalProcessorTime
    $started = [DateTime]::UtcNow
    $deadline = $started.AddSeconds($IdleDurationSeconds)
    $sampleNumber = 0
    while ([DateTime]::UtcNow -lt $deadline) {
        $remainingMilliseconds = [Math]::Max(1, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
        Start-Sleep -Milliseconds ([int][Math]::Min($SampleIntervalSeconds * 1000, $remainingMilliseconds))
        $application.Refresh()
        if ($application.HasExited) { throw 'The application exited during the idle performance test.' }
        $now = [DateTime]::UtcNow
        $cpuNow = $application.TotalProcessorTime
        $wallMilliseconds = ($now - $previousWall).TotalMilliseconds
        $cpuPercent = if ($wallMilliseconds -gt 0) {
            (($cpuNow - $previousCpu).TotalMilliseconds / ($wallMilliseconds * $logicalProcessorCount)) * 100
        } else { 0 }
        $sampleNumber++
        $samples += [pscustomobject][ordered]@{
            sample = $sampleNumber
            elapsed_seconds = [Math]::Round(($now - $started).TotalSeconds, 3)
            cpu_percent = [Math]::Round($cpuPercent, 4)
            working_set_mb = [Math]::Round($application.WorkingSet64 / 1MB, 3)
            private_memory_mb = [Math]::Round($application.PrivateMemorySize64 / 1MB, 3)
            handle_count = $application.HandleCount
        }
        $previousWall = $now
        $previousCpu = $cpuNow
        if (($sampleNumber % [Math]::Max(1, [int](60 / $SampleIntervalSeconds))) -eq 0) {
            Write-Output ("M5 performance progress: {0:N0}/{1} seconds; CPU={2}% private={3} MB" -f `
                ($now - $started).TotalSeconds, $IdleDurationSeconds, $samples[-1].cpu_percent, $samples[-1].private_memory_mb)
        }
    }

    $overlayWindow = [M5PerformanceNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式 - 清洁中')
    if ($overlayWindow -eq [IntPtr]::Zero) { throw 'The cleaning overlay disappeared before the performance test completed.' }
    $exitTimer = [System.Diagnostics.Stopwatch]::StartNew()
    if (-not [M5PerformanceNativeMethods]::PostMessage($overlayWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
        throw 'Could not request a normal close after idle sampling.'
    }
    Wait-Until -FailureMessage 'The cleaning overlay did not log window_closed.' -Condition {
        $records = Read-Records -Path $applicationLog
        @($records | Where-Object { $_.event_name -eq 'window_closed' }).Count -eq 1
    } | Out-Null
    $exitTimer.Stop()

    $records = Read-Records -Path $applicationLog
    if (@($records | Where-Object { $_.event_name -in @('protection_failed', 'start_failed', 'cleaning_marker_write_failed', 'cleaning_marker_clear_failed') }).Count -ne 0) {
        throw 'A protection, startup, or marker failure was logged during the idle performance test.'
    }
    $sessionTransitionCount = @($records | Where-Object { $_.event_name -in @('session_left', 'session_returned') }).Count
    if (Test-Path -LiteralPath (Join-Path $stateDirectory 'cleaning-active.marker')) {
        throw 'The cleaning activity marker remained after normal exit.'
    }

    $cpuAverage = [Math]::Round(($samples.cpu_percent | Measure-Object -Average).Average, 4)
    $cpuMaximum = [Math]::Round(($samples.cpu_percent | Measure-Object -Maximum).Maximum, 4)
    $memoryGrowth = [Math]::Round($samples[-1].private_memory_mb - $samples[0].private_memory_mb, 3)
    $fullDuration = $IdleDurationSeconds -ge 600
    $hardTimingPass = [double]$stabilityJson.enter_ms.maximum -le 1000 -and [double]$stabilityJson.exit_ms.maximum -le 1000
    $cpuPass = $cpuAverage -le 2
    $memoryPass = $memoryGrowth -le 32
    $sessionStable = $sessionTransitionCount -eq 0
    $inputSummary = @($records | Where-Object { $_.event_name -eq 'input_summary' } | Select-Object -Last 1)
    if ($inputSummary.Count -ne 1) { throw 'The cleaning overlay did not log exactly one input summary.' }
    $inputDetails = [string]$inputSummary[0].details
    $touchMessages = if ($inputDetails -match '(?:^|;)pointer_touch=(\d+)') { [int]$Matches[1] } else { throw 'The input summary did not contain pointer_touch.' }
    $penMessages = if ($inputDetails -match '(?:^|;)pointer_pen=(\d+)') { [int]$Matches[1] } else { throw 'The input summary did not contain pointer_pen.' }
    $gestureMessages = if ($inputDetails -match '(?:^|;)gesture_messages=(\d+)') { [int]$Matches[1] } else { throw 'The input summary did not contain gesture_messages.' }
    $idleInputStable = $touchMessages -eq 0 -and $penMessages -eq 0 -and $gestureMessages -eq 0
    $passed = $fullDuration -and $hardTimingPass -and $cpuPass -and $memoryPass -and $sessionStable -and $idleInputStable
    $resultName = if ($passed) { 'PASS' } elseif (-not $fullDuration) { 'PARTIAL' } else { 'FAIL' }

    $operatingSystem = Get-CimInstance Win32_OperatingSystem
    $computer = Get-CimInstance Win32_ComputerSystem
    $processor = Get-CimInstance Win32_Processor | Select-Object -First 1
    $result = [ordered]@{
        result = $resultName
        configuration = $Configuration
        application_sha256 = $applicationHash
        candidate_manifest = $CandidateManifest
        timing_source = $StabilityEvidenceDirectory
        timing_samples = [int]$stabilityJson.cycles_passed
        enter_ms = $stabilityJson.enter_ms
        exit_ms = $stabilityJson.exit_ms
        idle = [ordered]@{
            requested_seconds = $IdleDurationSeconds
            actual_seconds = [Math]::Round($samples[-1].elapsed_seconds, 3)
            samples = $samples.Count
            sample_interval_seconds = $SampleIntervalSeconds
            average_cpu_percent = $cpuAverage
            maximum_cpu_percent = $cpuMaximum
            private_memory_growth_mb = $memoryGrowth
            session_transition_count = $sessionTransitionCount
            touch_message_count = $touchMessages
            pen_message_count = $penMessages
            gesture_message_count = $gestureMessages
            benchmark_power_hold_applied = $executionStateApplied
            closing_exit_ms = $exitTimer.ElapsedMilliseconds
        }
        gates = [ordered]@{
            duration_at_least_10_minutes = $fullDuration
            entry_and_exit_maximum_under_1000_ms = $hardTimingPass
            idle_average_cpu_at_most_2_percent = $cpuPass
            idle_private_memory_growth_at_most_32_mb = $memoryPass
            no_session_lock_or_unlock_during_benchmark = $sessionStable
            no_touch_pen_or_gesture_input_during_benchmark = $idleInputStable
        }
        device = [ordered]@{
            manufacturer = $computer.Manufacturer
            model = $computer.Model
            cpu = $processor.Name
            memory_gb = [Math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
            logical_processors = $logicalProcessorCount
            windows = $operatingSystem.Caption
            version = $operatingSystem.Version
            build = $operatingSystem.BuildNumber
            architecture = $operatingSystem.OSArchitecture
        }
    }
    $samples | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'performance-samples.csv') -NoTypeInformation -Encoding UTF8
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    $markdown = @"
# M5 Performance Gate Result

| Field | Value |
| --- | --- |
| Result | $resultName |
| Timing samples | $($stabilityJson.cycles_passed) real Release overlay cycles |
| Enter avg / P95 / max | $($stabilityJson.enter_ms.average) / $($stabilityJson.enter_ms.p95) / $($stabilityJson.enter_ms.maximum) ms |
| Exit avg / P95 / max | $($stabilityJson.exit_ms.average) / $($stabilityJson.exit_ms.p95) / $($stabilityJson.exit_ms.maximum) ms |
| Idle duration | $($result.idle.actual_seconds) seconds |
| Idle CPU avg / max | $cpuAverage% / $cpuMaximum% |
| Private memory growth | $memoryGrowth MB |
| Session lock/unlock events | $sessionTransitionCount |
| Touch / pen / gesture messages | $touchMessages / $penMessages / $gestureMessages |
| Timing hard limit | $(if ($hardTimingPass) { 'PASS' } else { 'FAIL' }) (max <= 1000 ms) |
| CPU target | $(if ($cpuPass) { 'PASS' } else { 'FAIL' }) (average <= 2%) |
| Private memory guardrail | $(if ($memoryPass) { 'PASS' } else { 'FAIL' }) (growth <= 32 MB) |
| Controlled session | $(if ($sessionStable) { 'PASS' } else { 'FAIL' }) (no lock/unlock) |
| Idle input guard | $(if ($idleInputStable) { 'PASS' } else { 'FAIL' }) (no touch, pen, or gesture input) |

Timing statistics come from the linked historical M5-named 100-cycle stability evidence. Idle CPU is normalized across $logicalProcessorCount logical processors. A run shorter than 600 seconds is reported as PARTIAL and cannot satisfy M6-TC-006. Any touch, pen, or gesture input invalidates the idle sample.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
    if ($passed) { Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8 }

    Write-Output "M5 performance gate: $resultName"
    Write-Output "Evidence: $evidenceDirectory"
    if ($resultName -eq 'FAIL') { throw 'M5 performance gate failed.' }
}
catch {
    if ($samples.Count -gt 0) {
        $samples | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'performance-samples.csv') -NoTypeInformation -Encoding UTF8
    }
    if (-not (Test-Path -LiteralPath (Join-Path $evidenceDirectory 'result.json'))) {
        [ordered]@{
            result = 'FAIL'
            failed_at = (Get-Date).ToString('O')
            error = $_.Exception.Message
            samples_collected = $samples.Count
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    }
    throw
}
finally {
    if ($null -ne $application) {
        try {
            if (-not $application.HasExited) {
                $configurationWindow = [M5PerformanceNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式')
                if ($configurationWindow -ne [IntPtr]::Zero) {
                    [M5PerformanceNativeMethods]::PostMessage($configurationWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                }
                if (-not $application.WaitForExit(5000)) { Stop-Process -Id $application.Id -Force }
            }
        } catch {}
    }
    if ($executionStateApplied) {
        [M5PerformanceNativeMethods]::SetThreadExecutionState([Convert]::ToUInt32('80000000', 16)) | Out-Null
    }
}
