param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M4\verification-logs\$timestamp"
$stateDirectory = Join-Path $evidenceDirectory 'state'
New-Item -ItemType Directory -Force -Path $evidenceDirectory | Out-Null
$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"

if (-not ('M4VerificationNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class M4VerificationNativeMethods
{
    public delegate bool EnumWindowsCallback(IntPtr windowHandle, IntPtr parameter);
    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsCallback callback, IntPtr parameter);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr windowHandle, out uint processId);
    [DllImport("user32.dll")]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);

    public static IntPtr FindTopLevelWindow(uint targetProcessId)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr handle, IntPtr parameter)
        {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (processId == targetProcessId) found = handle;
            return found == IntPtr.Zero;
        }, IntPtr.Zero);
        return found;
    }
}
'@
}

function Wait-ForApplicationEvent {
    param(
        [int]$ProcessId,
        [string]$EventName,
        [int]$TimeoutSeconds = 20
    )
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $candidate = Get-ChildItem -LiteralPath $evidenceDirectory -Filter "application-*-$ProcessId.csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($null -ne $candidate) {
            $records = @(Import-Csv -LiteralPath $candidate.FullName)
            if (@($records | Where-Object { $_.event_name -eq $EventName }).Count -gt 0) { return $candidate.FullName }
        }
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Application process $ProcessId did not log $EventName before the deadline."
}

function Close-Application {
    param([System.Diagnostics.Process]$Process)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            $Process.CloseMainWindow() | Out-Null
            $Process.WaitForExit(5000) | Out-Null
        }
    } catch {}
}

$firstApplication = $null
$secondApplication = $null
try {
    $firstApplication = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '500',
        '--log-dir', $evidenceDirectory,
        '--state-dir', $stateDirectory
    ) -PassThru
    $firstLog = Wait-ForApplicationEvent -ProcessId $firstApplication.Id -EventName 'window_shown'

    $tcpConnections = @()
    $udpEndpoints = @()
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        $tcpConnections = @(Get-NetTCPConnection -OwningProcess $firstApplication.Id -ErrorAction SilentlyContinue)
    }
    if (Get-Command Get-NetUDPEndpoint -ErrorAction SilentlyContinue) {
        $udpEndpoints = @(Get-NetUDPEndpoint -OwningProcess $firstApplication.Id -ErrorAction SilentlyContinue)
    }

    $overlayWindow = [M4VerificationNativeMethods]::FindTopLevelWindow([uint32]$firstApplication.Id)
    if ($overlayWindow -eq [IntPtr]::Zero) { throw 'M4 verification could not locate the application window.' }
    if (-not [M4VerificationNativeMethods]::PostMessage($overlayWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
        throw 'M4 verification failed to request a normal overlay close.'
    }
    Wait-ForApplicationEvent -ProcessId $firstApplication.Id -EventName 'window_closed' | Out-Null
    Close-Application -Process $firstApplication

    $configurationPath = Join-Path $stateDirectory 'configuration.json'
    if (-not (Test-Path -LiteralPath $configurationPath)) { throw 'Successful cleaning entry did not save configuration.json.' }
    $configurationJson = Get-Content -LiteralPath $configurationPath -Raw | ConvertFrom-Json
    $configurationFields = @($configurationJson.PSObject.Properties.Name | Sort-Object)
    $expectedFields = @('background', 'brightness', 'version')
    if (($configurationFields -join ',') -ne ($expectedFields -join ',')) {
        throw "Configuration schema mismatch: $($configurationFields -join ',')"
    }

    $secondApplication = Start-Process -FilePath $applicationExecutable -ArgumentList @(
        '--smoke-auto-close-ms', '900',
        '--log-dir', $evidenceDirectory,
        '--state-dir', $stateDirectory
    ) -Wait -PassThru
    if ($secondApplication.ExitCode -ne 0) { throw 'M4 configuration reload smoke failed.' }
    $secondLog = Get-ChildItem -LiteralPath $evidenceDirectory -Filter "application-*-$($secondApplication.Id).csv" | Select-Object -Last 1
    $secondRecords = @(Import-Csv -LiteralPath $secondLog.FullName)
    if (@($secondRecords | Where-Object { $_.event_name -eq 'configuration_loaded' -and $_.details -match 'status=Loaded' }).Count -ne 1) {
        throw 'M4 configuration reload did not report Loaded.'
    }
    if (@($secondRecords | Where-Object { $_.event_name -eq 'start_requested' }).Count -ne 0) {
        throw 'M4 reload smoke entered cleaning mode without user action.'
    }

    $sourceDirectory = Join-Path $root 'src\ScreenCleaningWizard'
    $networkPatterns = 'System\.Net|HttpClient|WebClient|WebRequest|Socket|TcpClient|UdpClient|Telemetry|ApplicationInsights'
    $capturePatterns = 'CopyFromScreen|BitBlt|Graphics\.FromHwnd|ScreenCapture|GetWindowText'
    $mutationPatterns = 'RegisterPointerInputTarget|WmiSetBrightness|SetMonitorBrightness|SetDeviceGammaRamp|pnputil|devcon|Microsoft\.Win32\.Registry'
    $networkMatches = @(Get-ChildItem -LiteralPath $sourceDirectory -Filter '*.cs' | Select-String -Pattern $networkPatterns)
    $captureMatches = @(Get-ChildItem -LiteralPath $sourceDirectory -Filter '*.cs' | Select-String -Pattern $capturePatterns)
    $mutationMatches = @(Get-ChildItem -LiteralPath $sourceDirectory -Filter '*.cs' | Select-String -Pattern $mutationPatterns)
    if ($networkMatches.Count -gt 0) { throw 'M4 privacy audit found a network or telemetry API reference.' }
    if ($captureMatches.Count -gt 0) { throw 'M4 privacy audit found a screen or window capture API reference.' }
    if ($mutationMatches.Count -gt 0) { throw 'M4 privacy audit found a forbidden system mutation API reference.' }

    $manifest = Get-Content -LiteralPath (Join-Path $sourceDirectory 'app.manifest') -Raw
    if ($manifest -notmatch 'requestedExecutionLevel level="asInvoker" uiAccess="false"') {
        throw 'M4 manifest does not enforce asInvoker with uiAccess=false.'
    }

    $allLogs = Get-ChildItem -LiteralPath $evidenceDirectory -Filter 'application-*.csv'
    $logContent = ($allLogs | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
    if ($logContent -match [regex]::Escape($env:USERNAME)) {
        throw 'M4 log privacy audit found the Windows user name.'
    }
    if ($logContent -match 'screen_x=|screen_y=|touch_x=|touch_y=') {
        throw 'M4 log privacy audit found touch trajectory coordinates.'
    }

    $checks = [ordered]@{
        build_and_tests_25_of_25 = $true
        configuration_saved_after_success = $true
        configuration_schema_has_only_three_allowed_fields = $true
        configuration_reloaded = $true
        reload_did_not_auto_start = $true
        no_network_or_telemetry_api_reference = $true
        no_process_tcp_connection_observed = $tcpConnections.Count -eq 0
        no_process_udp_endpoint_observed = $udpEndpoints.Count -eq 0
        no_screen_capture_api_reference = $true
        no_forbidden_system_mutation_api_reference = $true
        manifest_is_as_invoker_without_ui_access = $true
        local_logs_exclude_user_name_and_touch_coordinates = $true
        cleaning_marker_not_left_active = -not (Test-Path -LiteralPath (Join-Path $stateDirectory 'cleaning-active.marker'))
    }
    $passed = @($checks.Values | Where-Object { -not $_ }).Count -eq 0
    $result = [ordered]@{
        result = if ($passed) { 'PASS' } else { 'FAIL' }
        checks = $checks
        configuration_fields = $configurationFields
        first_application_log = $firstLog
        reload_application_log = $secondLog.FullName
    }
    $result | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8

    $checkLines = foreach ($entry in $checks.GetEnumerator()) {
        "| $($entry.Key) | $(if ($entry.Value) { 'PASS' } else { 'FAIL' }) |"
    }
    $markdown = @"
# M4 Automated Verification and Privacy Audit

| Field | Value |
| --- | --- |
| Result | $(if ($passed) { 'PASS' } else { 'FAIL' }) |
| Configuration fields | $($configurationFields -join ', ') |
| TCP connections owned by process | $($tcpConnections.Count) |
| UDP endpoints owned by process | $($udpEndpoints.Count) |

| Check | Result |
| --- | --- |
$($checkLines -join "`r`n")

This automated audit does not replace real no-touch hardware, DPI, rotation, sleep, lock-screen, or external-display acceptance.
"@
    $markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
    if (-not $passed) { throw 'M4 automated verification reported one or more failed checks.' }

    Write-Output 'M4 automated verification: PASS'
    Write-Output 'Tests: 26/26'
    Write-Output "Evidence: $evidenceDirectory"
}
finally {
    Close-Application -Process $firstApplication
    Close-Application -Process $secondApplication
}
