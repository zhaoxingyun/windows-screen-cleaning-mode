param(
    [Parameter(Mandatory = $true)]
    [string]$CandidateManifest
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$manifestPath = (Resolve-Path -LiteralPath $CandidateManifest).Path
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
if ($manifest.package_status -ne 'RC_CANDIDATE_NOT_APPROVED') {
    throw "Unsupported candidate status: $($manifest.package_status)"
}
$applicationFile = @($manifest.files | Where-Object { $_.name -eq 'ScreenCleaningWizard.exe' })
if ($applicationFile.Count -ne 1) {
    throw 'Candidate manifest must contain exactly one ScreenCleaningWizard.exe entry.'
}
$applicationExecutable = [string]$manifest.application_executable
if (-not (Test-Path -LiteralPath $applicationExecutable -PathType Leaf)) {
    throw "Candidate executable is missing: $applicationExecutable"
}
$actualHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
if ($actualHash -ne [string]$applicationFile[0].sha256) {
    throw "Candidate executable hash mismatch: expected=$($applicationFile[0].sha256) actual=$actualHash"
}

Add-Type @'
using System;
using System.Runtime.InteropServices;

public static class M6ExternalDisplayDpiAwareness
{
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
}
'@
if (-not [M6ExternalDisplayDpiAwareness]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
    throw "Unable to enable Per-Monitor V2 DPI awareness for display enumeration; Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
}
Add-Type -AssemblyName System.Windows.Forms
$screensBefore = @([System.Windows.Forms.Screen]::AllScreens)
if ($screensBefore.Count -lt 2) {
    throw "External-display acceptance requires at least two active screens; found $($screensBefore.Count)."
}
$originalCursor = [System.Windows.Forms.Cursor]::Position
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$activeMonitorIds = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorID -ErrorAction SilentlyContinue | Where-Object { $_.Active } | ForEach-Object {
    [ordered]@{
        instance_name = $_.InstanceName
        manufacturer = [Text.Encoding]::ASCII.GetString([byte[]]($_.ManufacturerName | Where-Object { $_ -ne 0 }))
        product = [Text.Encoding]::ASCII.GetString([byte[]]($_.ProductCodeID | Where-Object { $_ -ne 0 }))
        serial = [Text.Encoding]::ASCII.GetString([byte[]]($_.SerialNumberID | Where-Object { $_ -ne 0 }))
    }
})

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M6\external-display\$timestamp"
New-Item -ItemType Directory -Force -Path $evidenceDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8
$screenResults = @()

try {
    foreach ($screen in $screensBefore) {
        $safeName = $screen.DeviceName.Replace('\\.\', '').Replace('\', '-').Replace('.', '-')
        $caseDirectory = Join-Path $evidenceDirectory $safeName
        $logDirectory = Join-Path $caseDirectory 'logs'
        $stateDirectory = Join-Path $caseDirectory 'state'
        New-Item -ItemType Directory -Force -Path $logDirectory, $stateDirectory | Out-Null

        $center = New-Object Drawing.Point(
            ($screen.Bounds.Left + [int]($screen.Bounds.Width / 2)),
            ($screen.Bounds.Top + [int]($screen.Bounds.Height / 2)))
        [System.Windows.Forms.Cursor]::Position = $center
        Start-Sleep -Milliseconds 250

        $process = Start-Process -FilePath $applicationExecutable -ArgumentList @(
            '--acceptance-auto-start-ms', '500',
            '--acceptance-max-touch-points', '10',
            '--smoke-auto-close-ms', '2600',
            '--log-dir', $logDirectory,
            '--state-dir', $stateDirectory
        ) -Wait -PassThru
        if ($process.ExitCode -ne 0) {
            throw "Candidate exited with code $($process.ExitCode) on $($screen.DeviceName)."
        }
        $log = Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
        if ($null -eq $log) {
            throw "Candidate log is missing for $($screen.DeviceName)."
        }
        $records = @(Import-Csv -LiteralPath $log.FullName)
        foreach ($requiredEvent in @('window_shown', 'window_closed', 'input_summary', 'cleaning_marker_cleared', 'app_closed')) {
            if (@($records | Where-Object { $_.event_name -eq $requiredEvent }).Count -ne 1) {
                throw "$($screen.DeviceName) expected exactly one '$requiredEvent' event."
            }
        }
        if (@($records | Where-Object { $_.event_name -in @('protection_failed', 'start_failed', 'cleaning_marker_clear_failed') }).Count -ne 0) {
            throw "$($screen.DeviceName) recorded a failure event."
        }
        $shown = $records | Where-Object { $_.event_name -eq 'window_shown' } | Select-Object -Last 1
        if ($shown.details -notmatch 'elapsed_ms=(\d+);screen=([^;]+);bounds=(-?\d+),(-?\d+),(\d+),(\d+)') {
            throw "$($screen.DeviceName) window_shown details are invalid: $($shown.details)"
        }
        $elapsed = [int]$Matches[1]
        $loggedScreen = $Matches[2]
        $loggedBounds = @([int]$Matches[3], [int]$Matches[4], [int]$Matches[5], [int]$Matches[6])
        $expectedBounds = @($screen.Bounds.X, $screen.Bounds.Y, $screen.Bounds.Width, $screen.Bounds.Height)
        if ($loggedScreen -ne $screen.DeviceName) {
            throw "Target display mismatch: expected=$($screen.DeviceName) actual=$loggedScreen"
        }
        if (($loggedBounds -join ',') -ne ($expectedBounds -join ',')) {
            throw "Overlay bounds mismatch on $($screen.DeviceName): expected=$($expectedBounds -join ',') actual=$($loggedBounds -join ',')"
        }
        if ($elapsed -gt 1000) {
            throw "Overlay took $elapsed ms on $($screen.DeviceName); expected no more than 1000 ms."
        }
        $screenResults += [ordered]@{
            device_name = $screen.DeviceName
            primary = $screen.Primary
            bounds = $expectedBounds -join ','
            elapsed_ms = $elapsed
            log = $log.FullName
            result = 'PASS'
        }
    }
}
finally {
    [System.Windows.Forms.Cursor]::Position = $originalCursor
}

$screensAfter = @([System.Windows.Forms.Screen]::AllScreens)
$topologyBefore = @($screensBefore | ForEach-Object { "$($_.DeviceName)|$($_.Primary)|$($_.Bounds.X),$($_.Bounds.Y),$($_.Bounds.Width),$($_.Bounds.Height)" })
$topologyAfter = @($screensAfter | ForEach-Object { "$($_.DeviceName)|$($_.Primary)|$($_.Bounds.X),$($_.Bounds.Y),$($_.Bounds.Width),$($_.Bounds.Height)" })
if (($topologyBefore -join ';') -ne ($topologyAfter -join ';')) {
    throw 'Display topology changed during attached-display validation.'
}
$brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
if (($brightnessBefore -join ',') -ne ($brightnessAfter -join ',')) {
    throw "System brightness changed: before=$($brightnessBefore -join ',') after=$($brightnessAfter -join ',')"
}
$residual = @(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -eq $applicationExecutable })
if ($residual.Count -ne 0) {
    throw 'External-display validation left candidate processes running.'
}

$result = [ordered]@{
    result = 'PASS_ATTACHED_STATE'
    executed_at = (Get-Date).ToString('O')
    candidate_id = $manifest.candidate_id
    candidate_manifest = $manifestPath
    application_sha256 = $actualHash
    screen_count = $screensBefore.Count
    active_monitor_ids = $activeMonitorIds
    screens = $screenResults
    topology_unchanged = $true
    brightness_before = $brightnessBefore
    brightness_after = $brightnessAfter
    screenshot_capture_used = $false
    disconnect_reconnect_tested = $false
}
$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8

$rows = @($screenResults | ForEach-Object { "| $($_.device_name) | $($_.primary) | $($_.bounds) | $($_.elapsed_ms) ms | PASS |" }) -join "`r`n"
$monitorRows = @($activeMonitorIds | ForEach-Object { "- $($_.manufacturer) $($_.product), serial $($_.serial), $($_.instance_name)" }) -join "`r`n"
$markdown = @"
# M6 external-display attached-state verification

| Display | Primary | Bounds | Overlay entry | Result |
| --- | --- | --- | --- | --- |
$rows

Active monitor identities:

$monitorRows

- Candidate: $($manifest.candidate_id)
- Candidate SHA-256: $actualHash
- Display topology unchanged: PASS
- System brightness unchanged: $($brightnessBefore -join ',')
- Screenshot capture: not used
- Disconnect/reconnect: not tested in this session

This evidence proves target selection and full-screen overlay bounds on both currently attached displays. It does not prove physical cable disconnect/reconnect recovery or touch routing on the external display.
"@
$markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8

Write-Output 'M6 external-display attached-state verification: PASS'
foreach ($screenResult in $screenResults) {
    Write-Output "$($screenResult.device_name): bounds=$($screenResult.bounds); elapsed_ms=$($screenResult.elapsed_ms)"
}
Write-Output "Display topology unchanged: $($screensBefore.Count) screens"
Write-Output "System brightness unchanged: $($brightnessBefore -join ',')"
Write-Output 'Boundary: physical disconnect/reconnect and external-display touch routing were not tested.'
Write-Output "Evidence: $evidenceDirectory"
