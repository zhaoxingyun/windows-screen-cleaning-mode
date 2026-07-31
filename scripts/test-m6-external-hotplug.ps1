param(
    [Parameter(Mandatory = $true)]
    [string]$CandidateManifest,
    [ValidateRange(30, 600)]
    [int]$OperatorTimeoutSeconds = 240
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$manifestPath = (Resolve-Path -LiteralPath $CandidateManifest).Path
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$applicationFile = @($manifest.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
if ($manifest.package_status -ne 'RC_CANDIDATE_NOT_APPROVED' -or $applicationFile.Count -ne 1) {
    throw 'A frozen M6 candidate manifest with one ScreenCleaningWizard.exe entry is required.'
}
$applicationExecutable = [string]$manifest.application_executable
$applicationHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
if ($applicationHash -ne [string]$applicationFile[0].sha256) {
    throw 'The application executable does not match the frozen candidate manifest.'
}
if (@(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -ne 0) {
    throw 'ScreenCleaningWizard is already running.'
}

Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class M6HotplugNativeMethods
{
    public delegate bool EnumWindowsCallback(IntPtr windowHandle, IntPtr parameter);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int index);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr parameter);

    [DllImport("user32.dll")]
    public static extern bool EnumChildWindows(IntPtr parent, EnumWindowsCallback callback, IntPtr parameter);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr windowHandle, out uint processId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr windowHandle, StringBuilder text, int maximumCount);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr windowHandle);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);

    public static IntPtr FindVisibleWindowByTitle(uint expectedProcessId, string expectedTitle)
    {
        IntPtr result = IntPtr.Zero;
        EnumWindows(delegate(IntPtr handle, IntPtr ignored)
        {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (processId != expectedProcessId || !IsWindowVisible(handle)) return true;
            StringBuilder text = new StringBuilder(512);
            GetWindowText(handle, text, text.Capacity);
            if (!string.Equals(text.ToString(), expectedTitle, StringComparison.Ordinal)) return true;
            result = handle;
            return false;
        }, IntPtr.Zero);
        return result;
    }

    public static IntPtr FindVisibleChildByTitle(IntPtr parent, string expectedTitle)
    {
        IntPtr result = IntPtr.Zero;
        EnumChildWindows(parent, delegate(IntPtr handle, IntPtr ignored)
        {
            if (!IsWindowVisible(handle)) return true;
            StringBuilder text = new StringBuilder(512);
            GetWindowText(handle, text, text.Capacity);
            if (!string.Equals(text.ToString(), expectedTitle, StringComparison.Ordinal)) return true;
            result = handle;
            return false;
        }, IntPtr.Zero);
        return result;
    }
}
'@
if (-not [M6HotplugNativeMethods]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
    throw "Unable to enable Per-Monitor V2 DPI awareness; Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
}
Add-Type -AssemblyName System.Windows.Forms

function Read-ApplicationRecords {
    param([string]$LogPath)
    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) { return @() }
    return @(Import-Csv -LiteralPath $LogPath)
}

function Wait-Until {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Condition,
        [Parameter(Mandatory = $true)][string]$FailureMessage,
        [int]$TimeoutSeconds = 15
    )
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $value = & $Condition
        if ($value) { return $value }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    throw $FailureMessage
}

function Wait-ForEventCount {
    param(
        [Parameter(Mandatory = $true)][string]$LogPath,
        [Parameter(Mandatory = $true)][string]$EventName,
        [Parameter(Mandatory = $true)][int]$MinimumCount,
        [string]$DetailsPattern = '',
        [int]$TimeoutSeconds = 15
    )
    return Wait-Until -TimeoutSeconds $TimeoutSeconds -FailureMessage "Timed out waiting for $EventName count $MinimumCount." -Condition {
        $records = Read-ApplicationRecords -LogPath $LogPath
        $matches = @($records | Where-Object {
            $_.event_name -eq $EventName -and
            ([string]::IsNullOrEmpty($DetailsPattern) -or $_.details -match $DetailsPattern)
        })
        if ($matches.Count -ge $MinimumCount) { return $records }
        return $null
    }
}

function Get-ScreenSnapshot {
    return @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object {
        [ordered]@{
            device_name = $_.DeviceName
            primary = $_.Primary
            x = $_.Bounds.X
            y = $_.Bounds.Y
            width = $_.Bounds.Width
            height = $_.Bounds.Height
        }
    })
}

$screensBefore = @([System.Windows.Forms.Screen]::AllScreens)
if ($screensBefore.Count -lt 2) {
    throw "At least two active screens are required; found $($screensBefore.Count)."
}
$externalScreen = @($screensBefore | Where-Object { -not $_.Primary } | Select-Object -First 1)
if ($externalScreen.Count -ne 1) {
    throw 'Unable to select exactly one non-primary external screen.'
}
$externalScreen = $externalScreen[0]
$screenSnapshotBefore = Get-ScreenSnapshot
$initialScreenCount = [M6HotplugNativeMethods]::GetSystemMetrics(80)
$originalCursor = [System.Windows.Forms.Cursor]::Position
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M6\external-hotplug\$timestamp"
$logDirectory = Join-Path $evidenceDirectory 'logs'
$stateDirectory = Join-Path $evidenceDirectory 'state'
New-Item -ItemType Directory -Force -Path $logDirectory, $stateDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

$application = $null
$applicationLog = $null
try {
    [System.Windows.Forms.Cursor]::Position = New-Object System.Drawing.Point(
        ($externalScreen.Bounds.Left + [int]($externalScreen.Bounds.Width / 2)),
        ($externalScreen.Bounds.Top + [int]($externalScreen.Bounds.Height / 2)))
    Start-Sleep -Milliseconds 250
    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '500',
        '--acceptance-max-touch-points', '10',
        '--log-dir', $logDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru
    $applicationLog = Wait-Until -TimeoutSeconds 15 -FailureMessage 'Application log was not created.' -Condition {
        Get-ChildItem -LiteralPath $logDirectory -Filter "application-*-$($application.Id).csv" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime |
            Select-Object -Last 1 -ExpandProperty FullName
    }
    Wait-ForEventCount -LogPath $applicationLog -EventName 'window_shown' -MinimumCount 1 `
        -DetailsPattern ([regex]::Escape("screen=$($externalScreen.DeviceName)")) | Out-Null

    Set-Content -LiteralPath (Join-Path $evidenceDirectory 'ready-to-disconnect.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
    Write-Output "READY_TO_DISCONNECT: $($externalScreen.DeviceName)"
    Write-Output "Disconnect the external display within $OperatorTimeoutSeconds seconds."
    Wait-Until -TimeoutSeconds $OperatorTimeoutSeconds -FailureMessage 'External display was not disconnected before the operator timeout.' -Condition {
        [M6HotplugNativeMethods]::GetSystemMetrics(80) -lt $initialScreenCount
    } | Out-Null
    $disconnectedAt = Get-Date
    Write-Output 'EXTERNAL_DISPLAY_DISCONNECTED'

    Wait-ForEventCount -LogPath $applicationLog -EventName 'window_closed' -MinimumCount 1 -DetailsPattern 'reason=DisplayTargetLost' -TimeoutSeconds 15 | Out-Null
    Wait-ForEventCount -LogPath $applicationLog -EventName 'cleaning_marker_cleared' -MinimumCount 1 -DetailsPattern 'reason=DisplayTargetLost' -TimeoutSeconds 15 | Out-Null
    if ($application.HasExited) {
        throw 'Application exited instead of returning to configuration after target display loss.'
    }
    if (Test-Path -LiteralPath (Join-Path $stateDirectory 'cleaning-active.marker')) {
        throw 'Cleaning activity marker remained after target display loss.'
    }

    Set-Content -LiteralPath (Join-Path $evidenceDirectory 'ready-to-reconnect.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
    Write-Output 'READY_TO_RECONNECT'
    Write-Output "Reconnect the external display within $OperatorTimeoutSeconds seconds."
    Wait-Until -TimeoutSeconds $OperatorTimeoutSeconds -FailureMessage 'External display was not reconnected before the operator timeout.' -Condition {
        [M6HotplugNativeMethods]::GetSystemMetrics(80) -ge $initialScreenCount
    } | Out-Null
    $reconnectedAt = Get-Date

    $resolvedExternal = Wait-Until -TimeoutSeconds 30 -FailureMessage 'The original external display device name did not return.' -Condition {
        [System.Windows.Forms.Screen]::AllScreens | Where-Object { $_.DeviceName -eq $externalScreen.DeviceName } | Select-Object -First 1
    }
    $topologyStability = @{
        Samples = 0
        Bounds = $null
    }
    $resolvedExternal = Wait-Until -TimeoutSeconds 30 -FailureMessage 'The reconnected external display topology did not stabilize.' -Condition {
        $currentExternal = [System.Windows.Forms.Screen]::AllScreens |
            Where-Object { $_.DeviceName -eq $externalScreen.DeviceName } |
            Select-Object -First 1
        if ($null -eq $currentExternal) {
            $topologyStability.Samples = 0
            $topologyStability.Bounds = $null
            return $null
        }
        $currentBounds = "$($currentExternal.Bounds.X),$($currentExternal.Bounds.Y),$($currentExternal.Bounds.Width),$($currentExternal.Bounds.Height)"
        if ($currentBounds -eq $topologyStability.Bounds) {
            $topologyStability.Samples++
        }
        else {
            $topologyStability.Bounds = $currentBounds
            $topologyStability.Samples = 1
        }
        if ($topologyStability.Samples -ge 10) { return $currentExternal }
        return $null
    }
    $cursorCenter = New-Object System.Drawing.Point(
        ($resolvedExternal.Bounds.Left + [int]($resolvedExternal.Bounds.Width / 2)),
        ($resolvedExternal.Bounds.Top + [int]($resolvedExternal.Bounds.Height / 2)))
    $cursorScreen = Wait-Until -TimeoutSeconds 15 -FailureMessage 'The cursor could not be placed on the reconnected external display.' -Condition {
        [System.Windows.Forms.Cursor]::Position = $cursorCenter
        Start-Sleep -Milliseconds 100
        $currentCursorScreen = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
        if ($currentCursorScreen.DeviceName -eq $externalScreen.DeviceName) { return $currentCursorScreen }
        return $null
    }
    Start-Sleep -Milliseconds 1000

    $configurationWindow = Wait-Until -TimeoutSeconds 10 -FailureMessage 'Configuration window was not visible after reconnect.' -Condition {
        [M6HotplugNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式')
    }
    $startButton = Wait-Until -TimeoutSeconds 10 -FailureMessage 'Start Cleaning button was not found after reconnect.' -Condition {
        [M6HotplugNativeMethods]::FindVisibleChildByTitle($configurationWindow, '开始清洁')
    }
    [System.Windows.Forms.Cursor]::Position = $cursorCenter
    Start-Sleep -Milliseconds 150
    $cursorScreen = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
    if ($cursorScreen.DeviceName -ne $externalScreen.DeviceName) {
        throw "The cursor left the reconnected external display before re-entry: expected=$($externalScreen.DeviceName) actual=$($cursorScreen.DeviceName)."
    }
    if (-not [M6HotplugNativeMethods]::PostMessage($startButton, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)) {
        throw 'Unable to start the second cleaning session after reconnect.'
    }
    $records = Wait-ForEventCount -LogPath $applicationLog -EventName 'window_shown' -MinimumCount 2 `
        -DetailsPattern ([regex]::Escape("screen=$($externalScreen.DeviceName)")) -TimeoutSeconds 15
    $shownAfterReconnect = @($records | Where-Object { $_.event_name -eq 'window_shown' })[-1]
    $expectedBounds = "$($resolvedExternal.Bounds.X),$($resolvedExternal.Bounds.Y),$($resolvedExternal.Bounds.Width),$($resolvedExternal.Bounds.Height)"
    if ($shownAfterReconnect.details -notmatch "bounds=$([regex]::Escape($expectedBounds))") {
        throw "Reconnected overlay bounds mismatch: expected=$expectedBounds details=$($shownAfterReconnect.details)"
    }

    $overlayWindow = Wait-Until -TimeoutSeconds 10 -FailureMessage 'Reconnected cleaning overlay window was not visible.' -Condition {
        [M6HotplugNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式 - 清洁中')
    }
    Start-Sleep -Milliseconds 800
    if (-not [M6HotplugNativeMethods]::PostMessage($overlayWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
        throw 'Unable to close the reconnected cleaning overlay normally.'
    }
    Wait-ForEventCount -LogPath $applicationLog -EventName 'window_closed' -MinimumCount 2 -TimeoutSeconds 15 | Out-Null
    Wait-ForEventCount -LogPath $applicationLog -EventName 'cleaning_marker_cleared' -MinimumCount 2 -TimeoutSeconds 15 | Out-Null

    $configurationWindow = Wait-Until -TimeoutSeconds 10 -FailureMessage 'Configuration window did not return after the second cleaning session.' -Condition {
        [M6HotplugNativeMethods]::FindVisibleWindowByTitle([uint32]$application.Id, '屏幕清洁模式')
    }
    [M6HotplugNativeMethods]::PostMessage($configurationWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
    if (-not $application.WaitForExit(10000)) {
        throw 'Application did not close after hotplug acceptance.'
    }

    $records = Read-ApplicationRecords -LogPath $applicationLog
    $targetLossClose = @($records | Where-Object { $_.event_name -eq 'window_closed' -and $_.details -match 'reason=DisplayTargetLost' })
    $normalClose = @($records | Where-Object { $_.event_name -eq 'window_closed' -and $_.details -match 'reason=UserRequested' })
    $protectionFailure = @($records | Where-Object { $_.event_name -eq 'protection_failed' -and $_.details -match 'source=display_change' })
    if ($targetLossClose.Count -ne 1 -or $normalClose.Count -ne 1 -or $protectionFailure.Count -ne 1) {
        throw 'Hotplug log did not contain the expected target-loss and post-reconnect lifecycle.'
    }
    if (@($records | Where-Object { $_.event_name -in @('start_failed', 'cleaning_marker_clear_failed') }).Count -ne 0) {
        throw 'Hotplug acceptance recorded an unexpected failure event.'
    }

    $screensAfter = Get-ScreenSnapshot
    $brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
    if (($brightnessBefore -join ',') -ne ($brightnessAfter -join ',')) {
        throw "System brightness changed: before=$($brightnessBefore -join ',') after=$($brightnessAfter -join ',')"
    }
    $result = [ordered]@{
        result = 'PASS'
        executed_at = (Get-Date).ToString('O')
        candidate_id = $manifest.candidate_id
        candidate_manifest = $manifestPath
        application_sha256 = $applicationHash
        external_device_name = $externalScreen.DeviceName
        initial_screens = $screenSnapshotBefore
        disconnected_at = $disconnectedAt.ToString('O')
        reconnected_at = $reconnectedAt.ToString('O')
        display_target_lost_safe_exit = $true
        cleaning_marker_cleared_after_loss = $true
        application_remained_running = $true
        cleaning_reentered_after_reconnect = $true
        cursor_screen_before_reentry = $cursorScreen.DeviceName
        reconnected_bounds = $expectedBounds
        second_session_normal_exit = $true
        brightness_before = $brightnessBefore
        brightness_after = $brightnessAfter
        final_screens = $screensAfter
        external_touch_tested = $false
        application_log = $applicationLog
    }
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
    $markdown = @"
# M6 external-display hotplug verification

| Check | Result |
| --- | --- |
| Candidate | $($manifest.candidate_id) / $applicationHash |
| Initial external target | $($externalScreen.DeviceName) |
| Disconnect detected | PASS |
| Target-loss safe exit | PASS |
| Cleaning marker cleared | PASS |
| Application remained on configuration page | PASS |
| Original display returned | PASS |
| Cursor on original display before re-entry | PASS, $($cursorScreen.DeviceName) |
| Re-enter cleaning after reconnect | PASS, $expectedBounds |
| Second normal exit | PASS |
| System brightness unchanged | PASS, $($brightnessBefore -join ',') |
| External-display touch | NOT_TESTED |

The candidate safely exits cleaning when its target display remains unavailable beyond the protection window, then re-enters the same external display after reconnect. This test does not claim external-display touch routing.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
    Write-Output 'M6 external-display hotplug verification: PASS'
    Write-Output "Evidence: $evidenceDirectory"
}
finally {
    [System.Windows.Forms.Cursor]::Position = $originalCursor
    if ($null -ne $application -and -not $application.HasExited) {
        Stop-Process -Id $application.Id -Force
        $application.WaitForExit(3000) | Out-Null
    }
}
