param(
    [Parameter(Mandatory = $true)]
    [ValidateSet(100, 125, 150, 175, 200)]
    [int]$Scale,

    [Parameter(Mandatory = $true)]
    [string]$EvidenceRoot,

    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',

    [ValidateSet('System', 'Light', 'Dark')]
    [string]$ApplicationTheme = 'System'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$evidenceRootPath = [IO.Path]::GetFullPath($EvidenceRoot)
if (-not $evidenceRootPath.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Evidence root must be inside the workspace: $evidenceRootPath"
}

$themeCaseRequested = $PSBoundParameters.ContainsKey('ApplicationTheme')
$caseName = if ($themeCaseRequested) {
    "scale-{0}-{1}" -f $Scale, $ApplicationTheme.ToLowerInvariant()
} else {
    "scale-{0}" -f $Scale
}
$caseDirectory = Join-Path $evidenceRootPath $caseName
$stateDirectory = Join-Path $caseDirectory 'state'
New-Item -ItemType Directory -Path $caseDirectory -Force | Out-Null
New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null

$configurationPayload = [ordered]@{
    version = 2
    background = 'Black'
    brightness = 'Medium'
    applicationTheme = $ApplicationTheme
}
$configurationPayload | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stateDirectory 'configuration.json') -Encoding UTF8

$systemThemeValue = 1
try {
    $systemThemeValue = [int](Get-ItemPropertyValue `
        -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' `
        -Name 'AppsUseLightTheme' `
        -ErrorAction Stop)
}
catch {
    $systemThemeValue = 1
}
$expectedEffectiveTheme = if ($ApplicationTheme -eq 'System') {
    if ($systemThemeValue -eq 0) { 'Dark' } else { 'Light' }
} else {
    $ApplicationTheme
}

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $applicationExecutable)) {
    throw "Application build not found: $applicationExecutable"
}
if (@(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'ScreenCleaningWizard is already running.'
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
if (-not ('M4DpiCaptureNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class M4DpiCaptureNativeMethods
{
    public delegate bool EnumWindowsCallback(IntPtr windowHandle, IntPtr parameter);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr parameter);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr windowHandle, out uint processId);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr windowHandle);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr windowHandle, out RECT rectangle);
    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr windowHandle);
    [DllImport("user32.dll")]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr windowHandle);
    [DllImport("user32.dll")]
    public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr dpiContext);
    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr windowHandle, IntPtr deviceContext, uint flags);

    public static IntPtr FindLargestVisibleWindow(uint targetProcessId)
    {
        IntPtr found = IntPtr.Zero;
        long largestArea = -1;
        EnumWindows(delegate(IntPtr handle, IntPtr parameter)
        {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (processId != targetProcessId || !IsWindowVisible(handle)) return true;
            RECT rectangle;
            if (!GetWindowRect(handle, out rectangle)) return true;
            long width = Math.Max(0, rectangle.Right - rectangle.Left);
            long height = Math.Max(0, rectangle.Bottom - rectangle.Top);
            long area = width * height;
            if (area > largestArea)
            {
                largestArea = area;
                found = handle;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
'@
}

function Wait-ForEvent {
    param(
        [int]$ProcessId,
        [string]$EventName,
        [int]$TimeoutSeconds = 20
    )
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $log = Get-ChildItem -LiteralPath $caseDirectory -Filter "application-*-$ProcessId.csv" -ErrorAction SilentlyContinue |
            Select-Object -Last 1
        if ($null -ne $log) {
            $records = @(Import-Csv -LiteralPath $log.FullName)
            if (@($records | Where-Object event_name -eq $EventName).Count -gt 0) {
                return $log.FullName
            }
        }
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Application process $ProcessId did not log $EventName."
}

function Save-WindowCapture {
    param(
        [string]$Path,
        [long]$WindowHandle,
        [int]$X,
        [int]$Y,
        [int]$Width,
        [int]$Height
    )
    $handle = [IntPtr]$WindowHandle
    $bitmap = New-Object System.Drawing.Bitmap($Width, $Height)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $deviceContext = $graphics.GetHdc()
            try {
                $captured = [M4DpiCaptureNativeMethods]::PrintWindow($handle, $deviceContext, 2)
            }
            finally {
                $graphics.ReleaseHdc($deviceContext)
            }
            if (-not $captured) {
                [M4DpiCaptureNativeMethods]::SetForegroundWindow($handle) | Out-Null
                Start-Sleep -Milliseconds 250
                $graphics.CopyFromScreen($X, $Y, 0, 0, [System.Drawing.Size]::new($Width, $Height))
            }
        }
        finally {
            $graphics.Dispose()
        }
        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        $bitmap.Dispose()
    }
}

function Read-WindowSnapshot {
    param([int]$ProcessId)
    $perMonitorAwareV2 = [IntPtr](-4)
    $previousContext = [M4DpiCaptureNativeMethods]::SetThreadDpiAwarenessContext($perMonitorAwareV2)
    $handle = [M4DpiCaptureNativeMethods]::FindLargestVisibleWindow([uint32]$ProcessId)
    try {
        if ($handle -eq [IntPtr]::Zero) { throw "No visible application window for process $ProcessId." }
        $rectangle = New-Object M4DpiCaptureNativeMethods+RECT
        if (-not [M4DpiCaptureNativeMethods]::GetWindowRect($handle, [ref]$rectangle)) {
            throw 'GetWindowRect failed.'
        }
        [ordered]@{
            handle = $handle.ToInt64()
            x = $rectangle.Left
            y = $rectangle.Top
            width = $rectangle.Right - $rectangle.Left
            height = $rectangle.Bottom - $rectangle.Top
            dpi = [int][M4DpiCaptureNativeMethods]::GetDpiForWindow($handle)
        }
    }
    finally {
        if ($previousContext -ne [IntPtr]::Zero) {
            [M4DpiCaptureNativeMethods]::SetThreadDpiAwarenessContext($previousContext) | Out-Null
        }
    }
}

$application = $null
try {
    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '3500',
        '--smoke-auto-close-ms', '8000',
        '--log-dir', $caseDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru

    $applicationLog = Wait-ForEvent -ProcessId $application.Id -EventName 'configuration_shown'
    Start-Sleep -Milliseconds 600
    $configurationWindow = Read-WindowSnapshot -ProcessId $application.Id
    $configurationWorkingAreaRectangle = [System.Windows.Forms.Screen]::FromHandle(
        [IntPtr]$configurationWindow.handle
    ).WorkingArea
    $configurationWorkingArea = [ordered]@{
        x = $configurationWorkingAreaRectangle.X
        y = $configurationWorkingAreaRectangle.Y
        width = $configurationWorkingAreaRectangle.Width
        height = $configurationWorkingAreaRectangle.Height
    }
    $configurationFitsWorkingArea =
        $configurationWindow.x -ge $configurationWorkingArea.x -and
        $configurationWindow.y -ge $configurationWorkingArea.y -and
        ($configurationWindow.x + $configurationWindow.width) -le ($configurationWorkingArea.x + $configurationWorkingArea.width) -and
        ($configurationWindow.y + $configurationWindow.height) -le ($configurationWorkingArea.y + $configurationWorkingArea.height)
    Save-WindowCapture -Path (Join-Path $caseDirectory 'configuration.png') `
        -WindowHandle $configurationWindow.handle -X $configurationWindow.x -Y $configurationWindow.y `
        -Width $configurationWindow.width -Height $configurationWindow.height

    Wait-ForEvent -ProcessId $application.Id -EventName 'window_shown' | Out-Null
    Start-Sleep -Milliseconds 600
    $overlayWindow = Read-WindowSnapshot -ProcessId $application.Id
    Save-WindowCapture -Path (Join-Path $caseDirectory 'cleaning.png') `
        -WindowHandle $overlayWindow.handle -X $overlayWindow.x -Y $overlayWindow.y `
        -Width $overlayWindow.width -Height $overlayWindow.height

    $application.WaitForExit(15000) | Out-Null
    if (-not $application.HasExited) {
        $application.CloseMainWindow() | Out-Null
        $application.WaitForExit(5000) | Out-Null
    }
    if (-not $application.HasExited) { throw 'Application did not close normally after the DPI case.' }

    $records = @(Import-Csv -LiteralPath $applicationLog)
    $shown = $records | Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=shown' } | Select-Object -Last 1
    $closed = $records | Where-Object event_name -eq 'window_closed' | Select-Object -Last 1
    $configurationShown = $records | Where-Object event_name -eq 'configuration_shown' | Select-Object -Last 1
    $protectionFailures = @($records | Where-Object event_name -eq 'protection_failed').Count
    $expectedDpi = [int][Math]::Round(96 * $Scale / 100.0)
    $dpiTolerance = 1
    $themeVerified = $null -ne $configurationShown -and
        $configurationShown.details -match ("default=Black/Medium/{0};effective_theme={1}" -f $ApplicationTheme, $expectedEffectiveTheme)
    $configurationHorizontalScrollFree = $null -ne $configurationShown -and
        $configurationShown.details -match '(?:^|;)scroll=False/(?:True|False)(?:;|$)'
    $passed = $null -ne $shown -and
        $null -ne $closed -and
        $protectionFailures -eq 0 -and
        $themeVerified -and
        $configurationFitsWorkingArea -and
        $configurationHorizontalScrollFree -and
        [Math]::Abs($configurationWindow.dpi - $expectedDpi) -le $dpiTolerance -and
        [Math]::Abs($overlayWindow.dpi - $expectedDpi) -le $dpiTolerance -and
        $overlayWindow.width -gt 0 -and
        $overlayWindow.height -gt 0

    $result = [ordered]@{
        scale_percent = $Scale
        expected_dpi = $expectedDpi
        application_theme = $ApplicationTheme
        expected_effective_theme = $expectedEffectiveTheme
        theme_verified = $themeVerified
        configuration_fits_working_area = $configurationFitsWorkingArea
        configuration_horizontal_scroll_free = $configurationHorizontalScrollFree
        result = if ($passed) { 'PASS' } else { 'FAIL' }
        configuration_window = $configurationWindow
        configuration_working_area = $configurationWorkingArea
        overlay_window = $overlayWindow
        shown_details = if ($null -eq $shown) { $null } else { $shown.details }
        close_details = if ($null -eq $closed) { $null } else { $closed.details }
        protection_failure_count = $protectionFailures
        configuration_screenshot = 'configuration.png'
        cleaning_screenshot = 'cleaning.png'
    }
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $caseDirectory 'result.json') -Encoding utf8

    $markdown = @"
# M4 DPI Case $Scale%

| Field | Value |
| --- | --- |
| Result | $($result.result) |
| Expected DPI | $expectedDpi |
| Application theme | $ApplicationTheme |
| Expected effective theme | $expectedEffectiveTheme |
| Theme verified | $themeVerified |
| Configuration fits working area | $configurationFitsWorkingArea |
| Configuration horizontal scroll free | $configurationHorizontalScrollFree |
| Configuration working area | $($configurationWorkingArea.x),$($configurationWorkingArea.y),$($configurationWorkingArea.width)x$($configurationWorkingArea.height) |
| Configuration window | $($configurationWindow.width)x$($configurationWindow.height), DPI $($configurationWindow.dpi) |
| Overlay window | $($overlayWindow.width)x$($overlayWindow.height), DPI $($overlayWindow.dpi) |
| Protection failures | $protectionFailures |
| Shown log | $($result.shown_details) |
| Close log | $($result.close_details) |
"@
    $markdown | Set-Content -LiteralPath (Join-Path $caseDirectory 'result.md') -Encoding utf8
    if (-not $passed) { throw "DPI case $Scale% failed. See $caseDirectory" }
    $result | ConvertTo-Json -Depth 6
}
finally {
    if ($null -ne $application) {
        try {
            if (-not $application.HasExited) {
                $application.CloseMainWindow() | Out-Null
                $application.WaitForExit(5000) | Out-Null
            }
        }
        catch {}
    }
}
