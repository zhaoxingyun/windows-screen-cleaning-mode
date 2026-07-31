param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateRange(1, 500)]
    [int]$Cycles = 100,
    [ValidateRange(100, 10000)]
    [int]$OverlayHoldMilliseconds = 300,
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
$candidateId = $null
if (-not [string]::IsNullOrWhiteSpace($CandidateManifest)) {
    $candidateManifestPath = (Resolve-Path -LiteralPath $CandidateManifest).Path
    $candidate = Get-Content -Raw -LiteralPath $candidateManifestPath | ConvertFrom-Json
    $candidateExecutable = @($candidate.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
    if ($candidateExecutable.Count -ne 1) {
        throw 'The candidate manifest must contain exactly one ScreenCleaningWizard.exe entry.'
    }
    $candidateHash = [string]$candidateExecutable[0].sha256
    if (-not $applicationHash.Equals($candidateHash, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The build executable is not frozen candidate $($candidate.candidate_id). Expected $candidateHash but found $applicationHash."
    }
    $candidateId = [string]$candidate.candidate_id
}

$existing = @(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue)
if ($existing.Count -gt 0) {
    throw 'ScreenCleaningWizard is already running. Close it before the M5 stability test.'
}

if (-not ('M5StabilityNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class M5StabilityNativeMethods
{
    public delegate bool EnumWindowsCallback(IntPtr windowHandle, IntPtr parameter);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr parameter);

    [DllImport("user32.dll")]
    public static extern bool EnumChildWindows(IntPtr parentHandle, EnumWindowsCallback callback, IntPtr parameter);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr windowHandle, out uint processId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr windowHandle, StringBuilder text, int maximumCount);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr windowHandle);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint GetGuiResources(IntPtr processHandle, uint flags);

    public static string ReadTitle(IntPtr windowHandle)
    {
        StringBuilder text = new StringBuilder(512);
        GetWindowText(windowHandle, text, text.Capacity);
        return text.ToString();
    }

    public static IntPtr[] FindTopLevelWindows(uint targetProcessId)
    {
        List<IntPtr> windows = new List<IntPtr>();
        EnumWindows(delegate(IntPtr handle, IntPtr parameter)
        {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (processId == targetProcessId) windows.Add(handle);
            return true;
        }, IntPtr.Zero);
        return windows.ToArray();
    }

    public static IntPtr FindVisibleWindowByTitle(uint targetProcessId, string title)
    {
        foreach (IntPtr handle in FindTopLevelWindows(targetProcessId))
        {
            if (IsWindowVisible(handle) && ReadTitle(handle) == title) return handle;
        }
        return IntPtr.Zero;
    }

    public static IntPtr FindVisibleChildByTitle(IntPtr parentHandle, string title)
    {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(parentHandle, delegate(IntPtr handle, IntPtr parameter)
        {
            if (IsWindowVisible(handle) && ReadTitle(handle) == title)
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
    param(
        [scriptblock]$Condition,
        [string]$FailureMessage,
        [int]$TimeoutMilliseconds = 10000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMilliseconds)
    do {
        $value = & $Condition
        if ($value) { return $value }
        Start-Sleep -Milliseconds 20
    } while ([DateTime]::UtcNow -lt $deadline)
    throw $FailureMessage
}

function Read-Records {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @(Import-Csv -LiteralPath $Path)
}

function Wait-ForEventCount {
    param(
        [string]$LogPath,
        [string]$EventName,
        [int]$MinimumCount,
        [int]$TimeoutMilliseconds = 10000
    )

    return Wait-Until -TimeoutMilliseconds $TimeoutMilliseconds `
        -FailureMessage "The application did not log $EventName count $MinimumCount before the deadline." `
        -Condition {
            $records = Read-Records -Path $LogPath
            if (@($records | Where-Object { $_.event_name -eq $EventName }).Count -ge $MinimumCount) {
                return $records
            }
            return $null
        }
}

function Get-Percentile {
    param([double[]]$Values, [double]$Percentile)
    if ($Values.Count -eq 0) { return 0 }
    $sorted = @($Values | Sort-Object)
    $index = [Math]::Ceiling($Percentile * $sorted.Count) - 1
    $index = [Math]::Max(0, [Math]::Min($sorted.Count - 1, $index))
    return [double]$sorted[$index]
}

function Get-ResourceSnapshot {
    param([System.Diagnostics.Process]$Process, [int]$Cycle)
    $Process.Refresh()
    $windows = @([M5StabilityNativeMethods]::FindTopLevelWindows([uint32]$Process.Id))
    return [pscustomobject][ordered]@{
        cycle = $Cycle
        utc_time = (Get-Date).ToUniversalTime().ToString('O')
        working_set_mb = [Math]::Round($Process.WorkingSet64 / 1MB, 3)
        private_memory_mb = [Math]::Round($Process.PrivateMemorySize64 / 1MB, 3)
        handle_count = $Process.HandleCount
        gdi_objects = [M5StabilityNativeMethods]::GetGuiResources($Process.Handle, 0)
        user_objects = [M5StabilityNativeMethods]::GetGuiResources($Process.Handle, 1)
        top_level_windows = $windows.Count
        visible_top_level_windows = @($windows | Where-Object { [M5StabilityNativeMethods]::IsWindowVisible($_) }).Count
    }
}

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5\stability\$timestamp"
$stateDirectory = Join-Path $evidenceDirectory 'state'
New-Item -ItemType Directory -Force -Path $stateDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

$application = $null
$cycleResults = @()
$resourceSamples = @()
$result = 'FAIL'
try {
    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--log-dir', $evidenceDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru

    $applicationLog = Wait-Until -TimeoutMilliseconds 15000 `
        -FailureMessage 'The application log was not created before the deadline.' `
        -Condition {
            Get-ChildItem -LiteralPath $evidenceDirectory -Filter "application-*-$($application.Id).csv" -ErrorAction SilentlyContinue |
                Select-Object -Last 1 -ExpandProperty FullName
        }
    Wait-ForEventCount -LogPath $applicationLog -EventName 'configuration_shown' -MinimumCount 1 | Out-Null
    $configurationWindow = Wait-Until -TimeoutMilliseconds 10000 `
        -FailureMessage 'The configuration window was not found.' `
        -Condition { [M5StabilityNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式') }
    $startButton = Wait-Until -TimeoutMilliseconds 10000 `
        -FailureMessage 'The Start Cleaning button was not found.' `
        -Condition { [M5StabilityNativeMethods]::FindVisibleChildByTitle($configurationWindow, '开始清洁') }

    $baseline = Get-ResourceSnapshot -Process $application -Cycle 0
    $resourceSamples += $baseline

    for ($cycle = 1; $cycle -le $Cycles; $cycle++) {
        $enterTimer = [System.Diagnostics.Stopwatch]::StartNew()
        if (-not [M5StabilityNativeMethods]::PostMessage($startButton, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw "Cycle $cycle could not invoke Start Cleaning."
        }
        $records = Wait-ForEventCount -LogPath $applicationLog -EventName 'window_shown' -MinimumCount $cycle
        $enterTimer.Stop()
        $shown = @($records | Where-Object { $_.event_name -eq 'window_shown' })[$cycle - 1]
        $internalEnterMilliseconds = 0
        if ($shown.details -match 'elapsed_ms=(\d+)') { $internalEnterMilliseconds = [int]$Matches[1] }

        $overlayWindow = Wait-Until -TimeoutMilliseconds 5000 `
            -FailureMessage "Cycle $cycle did not expose the cleaning overlay window." `
            -Condition { [M5StabilityNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式 - 清洁中') }
        Start-Sleep -Milliseconds $OverlayHoldMilliseconds

        $exitTimer = [System.Diagnostics.Stopwatch]::StartNew()
        if (-not [M5StabilityNativeMethods]::PostMessage($overlayWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw "Cycle $cycle could not request a normal overlay close."
        }
        $records = Wait-ForEventCount -LogPath $applicationLog -EventName 'window_closed' -MinimumCount $cycle
        Wait-ForEventCount -LogPath $applicationLog -EventName 'cleaning_marker_cleared' -MinimumCount $cycle | Out-Null
        $exitTimer.Stop()

        if (Test-Path -LiteralPath (Join-Path $stateDirectory 'cleaning-active.marker')) {
            throw "Cycle $cycle left the cleaning activity marker behind."
        }
        Wait-Until -TimeoutMilliseconds 2000 `
            -FailureMessage "Cycle $cycle left a visible cleaning overlay behind." `
            -Condition {
                [M5StabilityNativeMethods]::FindVisibleWindowByTitle(
                    [uint32]$application.Id,
                    '屏幕清洁模式 - 清洁中') -eq [IntPtr]::Zero
            } | Out-Null

        $application.Refresh()
        if ($application.HasExited) { throw "Cycle $cycle terminated the application unexpectedly." }
        $cycleResults += [pscustomobject][ordered]@{
            cycle = $cycle
            result = 'PASS'
            enter_ms = $enterTimer.ElapsedMilliseconds
            overlay_internal_enter_ms = $internalEnterMilliseconds
            exit_ms = $exitTimer.ElapsedMilliseconds
            working_set_mb = [Math]::Round($application.WorkingSet64 / 1MB, 3)
            private_memory_mb = [Math]::Round($application.PrivateMemorySize64 / 1MB, 3)
            handle_count = $application.HandleCount
        }

        if (($cycle % 10) -eq 0 -or $cycle -eq $Cycles) {
            $sample = Get-ResourceSnapshot -Process $application -Cycle $cycle
            $resourceSamples += $sample
            Write-Output ("M5 stability progress: {0}/{1}; private={2} MB; handles={3}; GDI={4}; USER={5}" -f `
                $cycle, $Cycles, $sample.private_memory_mb, $sample.handle_count, $sample.gdi_objects, $sample.user_objects)
        }
    }

    $records = Read-Records -Path $applicationLog
    $requiredCounts = [ordered]@{
        session_created = $Cycles
        window_shown = $Cycles
        window_closing = $Cycles
        input_summary = $Cycles
        window_closed = $Cycles
        cleaning_marker_created = $Cycles
        cleaning_marker_cleared = $Cycles
        start_succeeded = $Cycles
    }
    foreach ($entry in $requiredCounts.GetEnumerator()) {
        $actual = @($records | Where-Object { $_.event_name -eq $entry.Key }).Count
        if ($actual -ne $entry.Value) {
            throw "Event count mismatch for $($entry.Key): expected $($entry.Value), actual $actual."
        }
    }
    if (@($records | Where-Object { $_.event_name -in @('protection_failed', 'start_failed', 'cleaning_marker_write_failed', 'cleaning_marker_clear_failed') }).Count -ne 0) {
        throw 'The application recorded a protection, startup, or marker failure during the stability run.'
    }

    $final = $resourceSamples[-1]
    $warmupCycle = [Math]::Min(10, $Cycles)
    $trendBaseline = @($resourceSamples | Where-Object { $_.cycle -ge $warmupCycle } | Select-Object -First 1)[0]
    $privateGrowth = [Math]::Round($final.private_memory_mb - $trendBaseline.private_memory_mb, 3)
    $handleGrowth = $final.handle_count - $trendBaseline.handle_count
    $gdiGrowth = [int]$final.gdi_objects - [int]$trendBaseline.gdi_objects
    $userGrowth = [int]$final.user_objects - [int]$trendBaseline.user_objects
    $plateauStartCycle = [Math]::Max($warmupCycle, [Math]::Floor($Cycles * 0.7))
    $plateauBaseline = @($resourceSamples | Where-Object { $_.cycle -ge $plateauStartCycle } | Select-Object -First 1)[0]
    $plateauPrivateGrowth = [Math]::Round($final.private_memory_mb - $plateauBaseline.private_memory_mb, 3)
    $plateauHandleGrowth = $final.handle_count - $plateauBaseline.handle_count
    $plateauGdiGrowth = [int]$final.gdi_objects - [int]$plateauBaseline.gdi_objects
    $plateauUserGrowth = [int]$final.user_objects - [int]$plateauBaseline.user_objects
    $totalPrivateGrowth = [Math]::Round($final.private_memory_mb - $baseline.private_memory_mb, 3)
    $totalHandleGrowth = $final.handle_count - $baseline.handle_count
    $resourceTrendPass = `
        $privateGrowth -le 32 -and $handleGrowth -le 32 -and $gdiGrowth -le 10 -and $userGrowth -le 10 -and `
        $plateauPrivateGrowth -le 8 -and $plateauHandleGrowth -le 5 -and $plateauGdiGrowth -le 3 -and $plateauUserGrowth -le 3 -and `
        $final.visible_top_level_windows -eq 1
    if (-not $resourceTrendPass) {
        throw "Resource trend exceeded the M5 guardrail: warmup-to-final private +$privateGrowth MB, handles +$handleGrowth, GDI +$gdiGrowth, USER +$userGrowth; plateau private +$plateauPrivateGrowth MB, handles +$plateauHandleGrowth, GDI +$plateauGdiGrowth, USER +$plateauUserGrowth."
    }

    $enterValues = @($cycleResults | ForEach-Object { [double]$_.enter_ms })
    $exitValues = @($cycleResults | ForEach-Object { [double]$_.exit_ms })
    $summary = [ordered]@{
        result = 'PASS'
        candidate_id = $candidateId
        application_sha256 = $applicationHash
        automated_scope = 'one-process real Release overlay lifecycle and resource monitoring'
        cycles_passed = $cycleResults.Count
        cycles_required = $Cycles
        enter_ms = [ordered]@{
            average = [Math]::Round(($enterValues | Measure-Object -Average).Average, 3)
            p95 = Get-Percentile -Values $enterValues -Percentile 0.95
            maximum = ($enterValues | Measure-Object -Maximum).Maximum
        }
        exit_ms = [ordered]@{
            average = [Math]::Round(($exitValues | Measure-Object -Average).Average, 3)
            p95 = Get-Percentile -Values $exitValues -Percentile 0.95
            maximum = ($exitValues | Measure-Object -Maximum).Maximum
        }
        resource_guardrail = [ordered]@{
            result = 'PASS'
            trend_baseline_cycle = $trendBaseline.cycle
            private_memory_growth_mb = $privateGrowth
            handle_growth = $handleGrowth
            gdi_object_growth = $gdiGrowth
            user_object_growth = $userGrowth
            process_start_to_final_private_memory_growth_mb = $totalPrivateGrowth
            process_start_to_final_handle_growth = $totalHandleGrowth
            plateau_baseline_cycle = $plateauBaseline.cycle
            plateau_private_memory_growth_mb = $plateauPrivateGrowth
            plateau_handle_growth = $plateauHandleGrowth
            plateau_gdi_object_growth = $plateauGdiGrowth
            plateau_user_object_growth = $plateauUserGrowth
            final_visible_top_level_windows = $final.visible_top_level_windows
            thresholds = 'warmup: private<=32MB, handles<=32, GDI/USER<=10; final 30% plateau: private<=8MB, handles<=5, GDI/USER<=3; visible top-level windows=1'
        }
        failure_event_count = 0
        cleaning_marker_absent = $true
        limitations = @(
            'Does not replace real touch, gesture, pen, or underlying-event counter acceptance.',
            'Does not replace the three-device release matrix.',
            'CPU idle sampling is executed by the separate M5 performance test.'
        )
    }
    $cycleResults | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'cycle-results.csv') -NoTypeInformation -Encoding UTF8
    $resourceSamples | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'resource-samples.csv') -NoTypeInformation -Encoding UTF8
    $summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8

    $markdown = @"
# M5 100-Cycle Stability Result

| Field | Value |
| --- | --- |
| Result | PASS |
| Candidate | $candidateId |
| Application SHA-256 | $applicationHash |
| Scope | One-process real $Configuration overlay lifecycle |
| Cycles | $($cycleResults.Count)/$Cycles |
| Enter avg / P95 / max | $($summary.enter_ms.average) / $($summary.enter_ms.p95) / $($summary.enter_ms.maximum) ms |
| Exit avg / P95 / max | $($summary.exit_ms.average) / $($summary.exit_ms.p95) / $($summary.exit_ms.maximum) ms |
| Post-warmup private memory growth | $privateGrowth MB (cycle $($trendBaseline.cycle) to final; guardrail <= 32 MB) |
| Post-warmup handle growth | $handleGrowth (guardrail <= 32) |
| Post-warmup GDI / USER growth | $gdiGrowth / $userGrowth (guardrail <= 10 each) |
| Final 30% plateau private / handle growth | $plateauPrivateGrowth MB / $plateauHandleGrowth (guardrails <= 8 MB / <= 5) |
| Final 30% plateau GDI / USER growth | $plateauGdiGrowth / $plateauUserGrowth (guardrail <= 3 each) |
| Process-start total private / handle growth | $totalPrivateGrowth MB / $totalHandleGrowth (diagnostic only) |
| Failure events | 0 |
| Residual cleaning marker | None |

This automated result covers repeated creation and normal closure of the actual Release cleaning overlay in one application process. It does not replace real touch, gesture, pen, underlying-event counter, or three-device release acceptance.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
    $result = 'PASS'

    Write-Output 'M5 stability automation: PASS'
    Write-Output "Evidence: $evidenceDirectory"
}
catch {
    if ($cycleResults.Count -gt 0) {
        $cycleResults | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'cycle-results.csv') -NoTypeInformation -Encoding UTF8
    }
    if ($resourceSamples.Count -gt 0) {
        $resourceSamples | Export-Csv -LiteralPath (Join-Path $evidenceDirectory 'resource-samples.csv') -NoTypeInformation -Encoding UTF8
    }
    [ordered]@{
        result = 'FAIL'
        failed_at = (Get-Date).ToString('O')
        cycles_passed = $cycleResults.Count
        cycles_required = $Cycles
        error = $_.Exception.Message
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    throw
}
finally {
    if ($null -ne $application) {
        try {
            if (-not $application.HasExited) {
                $configurationWindow = [M5StabilityNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式')
                if ($configurationWindow -ne [IntPtr]::Zero) {
                    [M5StabilityNativeMethods]::PostMessage($configurationWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                }
                if (-not $application.WaitForExit(5000)) { Stop-Process -Id $application.Id -Force }
            }
        } catch {}
    }
}
