param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory,

    [ValidateRange(2, 15)]
    [int]$SettleSeconds = 4
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$sessionPath = (Resolve-Path -LiteralPath $SessionDirectory).Path
$workspacePath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
if (-not $sessionPath.StartsWith($workspacePath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Session directory must be inside the workspace: $sessionPath"
}

$applicationLog = Get-ChildItem -LiteralPath $sessionPath -Filter 'application-*.csv' |
    Sort-Object LastWriteTime |
    Select-Object -Last 1
if ($null -eq $applicationLog) {
    throw "Application log not found in $sessionPath"
}

$processMetadata = Get-Content -Raw -LiteralPath (Join-Path $sessionPath 'processes.json') | ConvertFrom-Json
$applicationProcess = Get-Process -Id ([int]$processMetadata.application_process_id) -ErrorAction Stop

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class M4DisplayModeInterop
{
    public const int ENUM_CURRENT_SETTINGS = -1;
    public const int DISP_CHANGE_SUCCESSFUL = 0;
    public const int DM_DISPLAYORIENTATION = 0x00000080;
    public const int DM_PELSWIDTH = 0x00080000;
    public const int DM_PELSHEIGHT = 0x00100000;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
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
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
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
    public static extern bool EnumDisplaySettings(
        string deviceName,
        int modeNum,
        ref DEVMODE devMode);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int ChangeDisplaySettings(
        ref DEVMODE devMode,
        int flags);

    public static DEVMODE ReadCurrent()
    {
        DEVMODE mode = new DEVMODE();
        mode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref mode))
        {
            throw new InvalidOperationException("EnumDisplaySettings failed.");
        }

        return mode;
    }

    public static int Apply(int orientation, int width, int height)
    {
        DEVMODE mode = ReadCurrent();
        mode.dmDisplayOrientation = orientation;
        mode.dmPelsWidth = width;
        mode.dmPelsHeight = height;
        mode.dmFields |= DM_DISPLAYORIENTATION | DM_PELSWIDTH | DM_PELSHEIGHT;
        return ChangeDisplaySettings(ref mode, 0);
    }
}
'@

function Get-ModeSnapshot {
    $mode = [M4DisplayModeInterop]::ReadCurrent()
    [ordered]@{
        orientation = [int]$mode.dmDisplayOrientation
        width = [int]$mode.dmPelsWidth
        height = [int]$mode.dmPelsHeight
        frequency = [int]$mode.dmDisplayFrequency
    }
}

function Get-ApplicationRecords {
    @(Import-Csv -LiteralPath $applicationLog.FullName)
}

function Get-BoundsFromDetails([string]$details) {
    $match = [regex]::Match($details, 'bounds=(-?\d+),(-?\d+),(\d+),(\d+)')
    if (-not $match.Success) {
        return $null
    }

    [ordered]@{
        x = [int]$match.Groups[1].Value
        y = [int]$match.Groups[2].Value
        width = [int]$match.Groups[3].Value
        height = [int]$match.Groups[4].Value
    }
}

$startedAt = [DateTimeOffset]::UtcNow
$recordsBefore = Get-ApplicationRecords
$shownRecord = $recordsBefore |
    Where-Object { $_.event_name -eq 'bounds_applied' -and $_.details -match 'reason=shown' } |
    Select-Object -Last 1
if ($null -eq $shownRecord -or $shownRecord.state -ne 'Cleaning') {
    throw 'The application must already be in Cleaning state before rotation.'
}

$originalMode = Get-ModeSnapshot
$originalBounds = Get-BoundsFromDetails $shownRecord.details
if ($null -eq $originalBounds) {
    throw 'Unable to parse the original overlay bounds.'
}

$testOrientation = if ($originalMode.orientation -in @(0, 2)) { 1 } else { 0 }
$testWidth = $originalMode.height
$testHeight = $originalMode.width
$changedMode = $null
$restoredMode = $null
$changedBounds = $null
$restoredBounds = $null
$changeResult = $null
$restoreResult = $null
$failure = $null

try {
    $changeResult = [M4DisplayModeInterop]::Apply($testOrientation, $testWidth, $testHeight)
    if ($changeResult -ne [M4DisplayModeInterop]::DISP_CHANGE_SUCCESSFUL) {
        throw "ChangeDisplaySettings failed while rotating: result=$changeResult"
    }

    Start-Sleep -Seconds $SettleSeconds
    $changedMode = Get-ModeSnapshot
    if ($changedMode.orientation -ne $testOrientation -or
        $changedMode.width -ne $testWidth -or
        $changedMode.height -ne $testHeight) {
        throw "Rotated mode mismatch: expected orientation=$testOrientation ${testWidth}x${testHeight}; actual orientation=$($changedMode.orientation) $($changedMode.width)x$($changedMode.height)"
    }

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds(10)
    do {
        $displayChangeRecords = @(Get-ApplicationRecords | Where-Object {
            $_.event_name -eq 'bounds_applied' -and
            $_.details -match 'reason=display_change' -and
            [DateTimeOffset]::Parse($_.utc_time) -ge $startedAt
        })
        if ($displayChangeRecords.Count -gt 0) {
            $changedBounds = Get-BoundsFromDetails $displayChangeRecords[-1].details
            break
        }
        Start-Sleep -Milliseconds 250
    } while ([DateTimeOffset]::UtcNow -lt $deadline)

    if ($null -eq $changedBounds) {
        throw 'The overlay did not log bounds_applied(reason=display_change) after rotation.'
    }
    if ($changedBounds.width -ne $originalBounds.height -or
        $changedBounds.height -ne $originalBounds.width) {
        throw "Overlay bounds were not swapped after rotation: original=$($originalBounds.width)x$($originalBounds.height); changed=$($changedBounds.width)x$($changedBounds.height)"
    }
}
catch {
    $failure = $_.Exception.Message
}
finally {
    $restoreResult = [M4DisplayModeInterop]::Apply(
        $originalMode.orientation,
        $originalMode.width,
        $originalMode.height)
    Start-Sleep -Seconds $SettleSeconds
    $restoredMode = Get-ModeSnapshot
}

if ($restoreResult -ne [M4DisplayModeInterop]::DISP_CHANGE_SUCCESSFUL -or
    $restoredMode.orientation -ne $originalMode.orientation -or
    $restoredMode.width -ne $originalMode.width -or
    $restoredMode.height -ne $originalMode.height) {
    throw "CRITICAL: original display mode was not restored. Expected orientation=$($originalMode.orientation) $($originalMode.width)x$($originalMode.height); actual orientation=$($restoredMode.orientation) $($restoredMode.width)x$($restoredMode.height); result=$restoreResult"
}

$restoreDeadline = [DateTimeOffset]::UtcNow.AddSeconds(10)
do {
    $allDisplayChanges = @(Get-ApplicationRecords | Where-Object {
        $_.event_name -eq 'bounds_applied' -and
        $_.details -match 'reason=display_change' -and
        [DateTimeOffset]::Parse($_.utc_time) -ge $startedAt
    })
    if ($allDisplayChanges.Count -ge 2) {
        $restoredBounds = Get-BoundsFromDetails $allDisplayChanges[-1].details
        break
    }
    Start-Sleep -Milliseconds 250
} while ([DateTimeOffset]::UtcNow -lt $restoreDeadline)

$restoredBoundsPass = $null -ne $restoredBounds -and
    $restoredBounds.width -eq $originalBounds.width -and
    $restoredBounds.height -eq $originalBounds.height
$processAlive = $null -ne (Get-Process -Id $applicationProcess.Id -ErrorAction SilentlyContinue)
$recordsAfter = Get-ApplicationRecords
$protectionFailureCount = @($recordsAfter | Where-Object {
    $_.event_name -eq 'protection_failed' -and
    [DateTimeOffset]::Parse($_.utc_time) -ge $startedAt
}).Count

$passed = [string]::IsNullOrEmpty($failure) -and
    $restoredBoundsPass -and
    $processAlive -and
    $protectionFailureCount -eq 0

$result = [ordered]@{
    session_id = Split-Path -Leaf $sessionPath
    started_at = $startedAt.ToString('o')
    completed_at = [DateTimeOffset]::Now.ToString('o')
    result = if ($passed) { 'PASS' } else { 'FAIL' }
    failure = $failure
    original_mode = $originalMode
    changed_mode = $changedMode
    restored_mode = $restoredMode
    original_overlay_bounds = $originalBounds
    changed_overlay_bounds = $changedBounds
    restored_overlay_bounds = $restoredBounds
    change_api_result = $changeResult
    restore_api_result = $restoreResult
    application_process_alive = $processAlive
    protection_failure_count = $protectionFailureCount
}

$jsonPath = Join-Path $sessionPath 'rotation-automation-result.json'
$markdownPath = Join-Path $sessionPath 'rotation-automation-result.md'
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonPath -Encoding utf8

$changedModeText = if ($null -eq $changedMode) {
    'not observed'
} else {
    "orientation=$($changedMode.orientation), $($changedMode.width)x$($changedMode.height)"
}
$changedBoundsText = if ($null -eq $changedBounds) {
    'not observed'
} else {
    "$($changedBounds.width)x$($changedBounds.height)"
}
$restoredBoundsText = if ($null -eq $restoredBounds) {
    'not observed (overlay already closed)'
} else {
    "$($restoredBounds.width)x$($restoredBounds.height)"
}
$failureText = if ([string]::IsNullOrEmpty($failure)) { 'none' } else { $failure }

$markdown = @"
# M4 Display Rotation Automation Result

| Field | Value |
| --- | --- |
| Session | $($result.session_id) |
| Result | $($result.result) |
| Original native mode | orientation=$($originalMode.orientation), $($originalMode.width)x$($originalMode.height) |
| Rotated native mode | $changedModeText |
| Restored native mode | orientation=$($restoredMode.orientation), $($restoredMode.width)x$($restoredMode.height) |
| Original overlay bounds | $($originalBounds.width)x$($originalBounds.height) |
| Rotated overlay bounds | $changedBoundsText |
| Restored overlay bounds | $restoredBoundsText |
| Application still alive | $processAlive |
| Protection failures | $protectionFailureCount |
| Failure | $failureText |
"@
$markdown | Set-Content -LiteralPath $markdownPath -Encoding utf8

$result | ConvertTo-Json -Depth 6
if (-not $passed) {
    throw "M4 display rotation automation failed. See $markdownPath"
}
