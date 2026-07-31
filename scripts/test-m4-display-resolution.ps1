param(
    [Parameter(Mandatory = $true)]
    [string]$EvidenceRoot,

    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',

    [ValidateRange(2, 10)]
    [int]$SettleSeconds = 3
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$evidenceRootPath = [IO.Path]::GetFullPath($EvidenceRoot)
if (-not $evidenceRootPath.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Evidence root must be inside the workspace: $evidenceRootPath"
}

$sessionDirectory = Join-Path $evidenceRootPath (Get-Date -Format 'yyyyMMdd-HHmmss')
$stateDirectory = Join-Path $sessionDirectory 'state'
New-Item -ItemType Directory -Path $sessionDirectory -Force | Out-Null
New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $applicationExecutable)) {
    throw "Application build not found: $applicationExecutable"
}
if (@(Get-Process -Name 'ScreenCleaningWizard' -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'ScreenCleaningWizard is already running.'
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class M4ResolutionModeInterop
{
    public const int ENUM_CURRENT_SETTINGS = -1;
    public const int DISP_CHANGE_SUCCESSFUL = 0;
    public const int DM_PELSWIDTH = 0x00080000;
    public const int DM_PELSHEIGHT = 0x00100000;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int ChangeDisplaySettings(ref DEVMODE devMode, int flags);

    public static DEVMODE ReadCurrent()
    {
        DEVMODE mode = NewMode();
        if (!EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref mode))
            throw new InvalidOperationException("EnumDisplaySettings current mode failed.");
        return mode;
    }

    public static DEVMODE[] ReadAll()
    {
        var modes = new List<DEVMODE>();
        for (int index = 0; ; index++)
        {
            DEVMODE mode = NewMode();
            if (!EnumDisplaySettings(null, index, ref mode)) break;
            modes.Add(mode);
        }
        return modes.ToArray();
    }

    public static int Apply(int width, int height)
    {
        DEVMODE mode = ReadCurrent();
        mode.dmPelsWidth = width;
        mode.dmPelsHeight = height;
        mode.dmFields |= DM_PELSWIDTH | DM_PELSHEIGHT;
        return ChangeDisplaySettings(ref mode, 0);
    }

    private static DEVMODE NewMode()
    {
        DEVMODE mode = new DEVMODE();
        mode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        return mode;
    }
}
'@

function Get-ModeSnapshot {
    $mode = [M4ResolutionModeInterop]::ReadCurrent()
    [ordered]@{
        orientation = [int]$mode.dmDisplayOrientation
        width = [int]$mode.dmPelsWidth
        height = [int]$mode.dmPelsHeight
        bits_per_pixel = [int]$mode.dmBitsPerPel
        frequency = [int]$mode.dmDisplayFrequency
    }
}

function Get-BoundsFromDetails([string]$Details) {
    $match = [regex]::Match($Details, 'bounds=(-?\d+),(-?\d+),(\d+),(\d+)')
    if (-not $match.Success) { return $null }
    [ordered]@{
        x = [int]$match.Groups[1].Value
        y = [int]$match.Groups[2].Value
        width = [int]$match.Groups[3].Value
        height = [int]$match.Groups[4].Value
    }
}

function Wait-ForLogEvent {
    param(
        [int]$ProcessId,
        [string]$EventName,
        [int]$TimeoutSeconds = 20
    )
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $log = Get-ChildItem -LiteralPath $sessionDirectory -Filter "application-*-$ProcessId.csv" -ErrorAction SilentlyContinue |
            Select-Object -Last 1
        if ($null -ne $log) {
            $records = @(Import-Csv -LiteralPath $log.FullName)
            if (@($records | Where-Object event_name -eq $EventName).Count -gt 0) { return $log.FullName }
        }
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Application process $ProcessId did not log $EventName."
}

function Wait-ForMode([int]$Width, [int]$Height, [int]$TimeoutSeconds = 10) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $mode = Get-ModeSnapshot
        if ($mode.width -eq $Width -and $mode.height -eq $Height) { return $mode }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Display mode did not become ${Width}x${Height}."
}

function Wait-ForChangedBounds {
    param(
        [string]$LogPath,
        [int]$PreviousCount,
        [int]$Width,
        [int]$Height
    )
    $deadline = [DateTime]::UtcNow.AddSeconds(12)
    do {
        $changes = @(Import-Csv -LiteralPath $LogPath | Where-Object {
            $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=display_change'
        })
        if ($changes.Count -gt $PreviousCount) {
            $bounds = Get-BoundsFromDetails $changes[-1].details
            if ($null -ne $bounds -and $bounds.width -eq $Width -and $bounds.height -eq $Height) {
                return [ordered]@{ bounds = $bounds; count = $changes.Count; details = $changes[-1].details }
            }
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Overlay did not apply ${Width}x${Height} bounds after the display change."
}

function Save-PrimaryScreenCapture([string]$Path) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try { $graphics.CopyFromScreen($bounds.X, $bounds.Y, 0, 0, $bounds.Size) }
        finally { $graphics.Dispose() }
        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally { $bitmap.Dispose() }
}

$originalMode = Get-ModeSnapshot
$supportedModes = @([M4ResolutionModeInterop]::ReadAll() | Where-Object {
    $_.dmDisplayOrientation -eq $originalMode.orientation -and
    $_.dmBitsPerPel -eq $originalMode.bits_per_pixel -and
    $_.dmDisplayFrequency -eq $originalMode.frequency -and
    $_.dmPelsWidth -le $originalMode.width -and
    $_.dmPelsHeight -le $originalMode.height -and
    ($_.dmPelsWidth -ne $originalMode.width -or $_.dmPelsHeight -ne $originalMode.height)
} | ForEach-Object {
    [pscustomobject]@{ width = [int]$_.dmPelsWidth; height = [int]$_.dmPelsHeight }
} | Sort-Object width, height -Unique)

$preferred = @('1920x1280', '1920x1200', '1600x1200', '1600x900', '1280x800', '1280x720')
$targets = [System.Collections.Generic.List[object]]::new()
foreach ($value in $preferred) {
    $parts = $value -split 'x'
    $candidate = $supportedModes | Where-Object { $_.width -eq [int]$parts[0] -and $_.height -eq [int]$parts[1] } | Select-Object -First 1
    if ($null -ne $candidate -and $targets.Count -lt 2) { $targets.Add($candidate) }
}
if ($targets.Count -lt 2) {
    foreach ($candidate in @($supportedModes | Sort-Object @{ Expression = { $_.width * $_.height }; Descending = $true })) {
        if ($candidate.width -ge 1024 -and $candidate.height -ge 720 -and
            -not ($targets | Where-Object { $_.width -eq $candidate.width -and $_.height -eq $candidate.height })) {
            $targets.Add($candidate)
            if ($targets.Count -eq 2) { break }
        }
    }
}
if ($targets.Count -lt 2) { throw 'Fewer than two suitable lower supported resolutions were found.' }

$application = $null
$applicationLog = $null
$caseResults = [System.Collections.Generic.List[object]]::new()
$restoredMode = $null
$restoreApiResult = $null
$failure = $null
try {
    $application = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '500',
        '--smoke-auto-close-ms', '60000',
        '--log-dir', $sessionDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru
    $applicationLog = Wait-ForLogEvent -ProcessId $application.Id -EventName 'window_shown'
    $records = @(Import-Csv -LiteralPath $applicationLog)
    $shown = $records | Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=shown' } | Select-Object -Last 1
    $originalBounds = Get-BoundsFromDetails $shown.details
    if ($originalBounds.width -ne $originalMode.width -or $originalBounds.height -ne $originalMode.height) {
        throw 'Initial overlay bounds do not match the original display mode.'
    }

    $changeCount = @($records | Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=display_change' }).Count
    foreach ($target in $targets) {
        $apiResult = [M4ResolutionModeInterop]::Apply($target.width, $target.height)
        if ($apiResult -ne [M4ResolutionModeInterop]::DISP_CHANGE_SUCCESSFUL) {
            throw "ChangeDisplaySettings failed for $($target.width)x$($target.height): result=$apiResult"
        }
        $mode = Wait-ForMode -Width $target.width -Height $target.height
        Start-Sleep -Seconds $SettleSeconds
        $observed = Wait-ForChangedBounds -LogPath $applicationLog -PreviousCount $changeCount -Width $target.width -Height $target.height
        $changeCount = $observed.count
        $screenshot = "resolution-$($target.width)x$($target.height).png"
        Save-PrimaryScreenCapture -Path (Join-Path $sessionDirectory $screenshot)
        $caseResults.Add([ordered]@{
            requested = "$($target.width)x$($target.height)"
            api_result = $apiResult
            native_mode = $mode
            overlay_bounds = $observed.bounds
            log_details = $observed.details
            screenshot = $screenshot
            result = 'PASS'
        })
    }
}
catch {
    $failure = $_.Exception.Message
}
finally {
    $restoreApiResult = [M4ResolutionModeInterop]::Apply($originalMode.width, $originalMode.height)
    try { $restoredMode = Wait-ForMode -Width $originalMode.width -Height $originalMode.height }
    catch { if ([string]::IsNullOrEmpty($failure)) { $failure = $_.Exception.Message } }
    Start-Sleep -Seconds $SettleSeconds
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

if ($restoreApiResult -ne [M4ResolutionModeInterop]::DISP_CHANGE_SUCCESSFUL -or
    $null -eq $restoredMode -or
    $restoredMode.width -ne $originalMode.width -or
    $restoredMode.height -ne $originalMode.height) {
    throw "CRITICAL: original resolution was not restored. Expected $($originalMode.width)x$($originalMode.height)."
}

$recordsAfter = if ($null -ne $applicationLog) { @(Import-Csv -LiteralPath $applicationLog) } else { @() }
$protectionFailureCount = @($recordsAfter | Where-Object event_name -eq 'protection_failed').Count
$restoreRecord = $recordsAfter | Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=display_change' } | Select-Object -Last 1
$restoredBounds = if ($null -eq $restoreRecord) { $null } else { Get-BoundsFromDetails $restoreRecord.details }
$restoredBoundsPass = $null -ne $restoredBounds -and $restoredBounds.width -eq $originalMode.width -and $restoredBounds.height -eq $originalMode.height
$passed = [string]::IsNullOrEmpty($failure) -and $caseResults.Count -eq 2 -and $protectionFailureCount -eq 0 -and $restoredBoundsPass

$result = [ordered]@{
    session_id = Split-Path -Leaf $sessionDirectory
    result = if ($passed) { 'PASS' } else { 'FAIL' }
    original_mode = $originalMode
    selected_supported_resolutions = @($targets | ForEach-Object { "$($_.width)x$($_.height)" })
    cases = $caseResults
    restored_mode = $restoredMode
    restored_overlay_bounds = $restoredBounds
    restore_api_result = $restoreApiResult
    protection_failure_count = $protectionFailureCount
    failure = $failure
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $sessionDirectory 'result.json') -Encoding utf8

$caseRows = @($caseResults | ForEach-Object { "| $($_.requested) | $($_.result) | $($_.overlay_bounds.width)x$($_.overlay_bounds.height) | $($_.screenshot) |" }) -join "`r`n"
$markdown = @"
# M4 Display Resolution Regression

| Field | Value |
| --- | --- |
| Result | $($result.result) |
| Original mode | $($originalMode.width)x$($originalMode.height), $($originalMode.frequency) Hz |
| Restored mode | $($restoredMode.width)x$($restoredMode.height), $($restoredMode.frequency) Hz |
| Restored overlay bounds | $($restoredBounds.width)x$($restoredBounds.height) |
| Protection failures | $protectionFailureCount |
| Failure | $(if ([string]::IsNullOrEmpty($failure)) { 'none' } else { $failure }) |

| Resolution | Result | Overlay bounds | Screenshot |
| --- | --- | --- | --- |
$caseRows
"@
$markdown | Set-Content -LiteralPath (Join-Path $sessionDirectory 'result.md') -Encoding utf8
$sessionDirectory | Set-Content -LiteralPath (Join-Path $evidenceRootPath 'active-session.txt') -Encoding utf8

$result | ConvertTo-Json -Depth 8
if (-not $passed) { throw "M4 display resolution regression failed. See $sessionDirectory" }
