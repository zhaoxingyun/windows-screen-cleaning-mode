param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5-theme\live-verification\$timestamp"
$systemLogDirectory = Join-Path $evidenceDirectory 'system-follow\logs'
$systemStateDirectory = Join-Path $evidenceDirectory 'system-follow\state'
$explicitLogDirectory = Join-Path $evidenceDirectory 'explicit-light\logs'
$explicitStateDirectory = Join-Path $evidenceDirectory 'explicit-light\state'
$cleaningLogDirectory = Join-Path $evidenceDirectory 'cleaning-follow\logs'
$cleaningStateDirectory = Join-Path $evidenceDirectory 'cleaning-follow\state'
New-Item -ItemType Directory -Force -Path $systemLogDirectory, $systemStateDirectory, $explicitLogDirectory, $explicitStateDirectory, $cleaningLogDirectory, $cleaningStateDirectory | Out-Null

& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration
$executable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
    throw "Application executable is missing: $executable"
}

Add-Type @'
using System;
using System.Runtime.InteropServices;

public static class M5LiveThemeNativeMethods
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd,
        uint message,
        UIntPtr wParam,
        string lParam,
        uint flags,
        uint timeout,
        out UIntPtr result);
}
'@

$personalizePath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$valueName = 'AppsUseLightTheme'
$originalExists = $false
$originalValue = 1
try {
    $originalValue = [int](Get-ItemPropertyValue -LiteralPath $personalizePath -Name $valueName -ErrorAction Stop)
    $originalExists = $true
}
catch [System.Management.Automation.PSArgumentException], [System.Management.Automation.ItemNotFoundException] {
    $originalExists = $false
}

function Set-WindowsApplicationThemeValue {
    param([Parameter(Mandatory = $true)][ValidateSet(0, 1)][int]$Value)

    New-Item -Path $personalizePath -Force | Out-Null
    Set-ItemProperty -LiteralPath $personalizePath -Name $valueName -Value $Value -Type DWord
    $broadcastResult = [UIntPtr]::Zero
    $sendResult = [M5LiveThemeNativeMethods]::SendMessageTimeout(
        [IntPtr]0xffff,
        0x001A,
        [UIntPtr]::Zero,
        'ImmersiveColorSet',
        0x0002,
        1000,
        [ref]$broadcastResult)
    if ($sendResult -eq [IntPtr]::Zero) {
        throw "WM_SETTINGCHANGE broadcast failed with Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())."
    }
}

function Restore-WindowsApplicationThemeValue {
    if ($originalExists) {
        Set-WindowsApplicationThemeValue -Value $originalValue
        return
    }

    Remove-ItemProperty -LiteralPath $personalizePath -Name $valueName -ErrorAction SilentlyContinue
    $broadcastResult = [UIntPtr]::Zero
    [M5LiveThemeNativeMethods]::SendMessageTimeout(
        [IntPtr]0xffff,
        0x001A,
        [UIntPtr]::Zero,
        'ImmersiveColorSet',
        0x0002,
        1000,
        [ref]$broadcastResult) | Out-Null
}

function Write-TestConfiguration {
    param(
        [Parameter(Mandatory = $true)][string]$StateDirectory,
        [Parameter(Mandatory = $true)][ValidateSet('System', 'Light', 'Dark')][string]$ApplicationTheme
    )

    $payload = [ordered]@{
        version = 2
        background = 'Black'
        brightness = 'Medium'
        applicationTheme = $ApplicationTheme
    }
    $payload | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $StateDirectory 'configuration.json') -Encoding UTF8
}

function Wait-ForApplicationLog {
    param(
        [Parameter(Mandatory = $true)][string]$LogDirectory,
        [Parameter(Mandatory = $true)][int]$ProcessId,
        [Parameter(Mandatory = $true)][string]$EventName,
        [string]$DetailsPattern,
        [int]$MinimumCount = 1,
        [int]$TimeoutMilliseconds = 8000
    )

    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMilliseconds)
    do {
        $log = Get-ChildItem -LiteralPath $LogDirectory -Filter "application-*-$ProcessId.csv" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime |
            Select-Object -Last 1
        if ($null -ne $log) {
            $records = @(Import-Csv -LiteralPath $log.FullName)
            $matches = @($records | Where-Object {
                $_.event_name -eq $EventName -and
                ([string]::IsNullOrEmpty($DetailsPattern) -or $_.details -match $DetailsPattern)
            })
            if ($matches.Count -ge $MinimumCount) {
                return $log.FullName
            }
        }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)

    throw "Timed out waiting for event '$EventName' (details '$DetailsPattern', count $MinimumCount) from process $ProcessId."
}

function Stop-TestProcess {
    param([System.Diagnostics.Process]$Process)

    if ($null -eq $Process -or $Process.HasExited) { return }
    if ($Process.CloseMainWindow()) {
        $Process.WaitForExit(2000) | Out-Null
    }
    if (-not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force
        $Process.WaitForExit(2000) | Out-Null
    }
}

$systemProcess = $null
$explicitProcess = $null
$cleaningProcess = $null
$systemLog = $null
$explicitLog = $null
$cleaningLog = $null
$oppositeValue = if ($originalValue -eq 0) { 1 } else { 0 }
$oppositeTheme = if ($oppositeValue -eq 0) { 'Dark' } else { 'Light' }
$originalTheme = if ($originalValue -eq 0) { 'Dark' } else { 'Light' }

try {
    Restore-WindowsApplicationThemeValue
    Write-TestConfiguration -StateDirectory $systemStateDirectory -ApplicationTheme System
    $systemProcess = Start-Process -FilePath $executable -ArgumentList @(
        '--smoke-auto-close-ms', '20000',
        '--log-dir', $systemLogDirectory,
        '--state-dir', $systemStateDirectory
    ) -PassThru
    $systemLog = Wait-ForApplicationLog -LogDirectory $systemLogDirectory -ProcessId $systemProcess.Id `
        -EventName 'configuration_shown' -DetailsPattern "effective_theme=$originalTheme"

    Set-WindowsApplicationThemeValue -Value $oppositeValue
    $systemLog = Wait-ForApplicationLog -LogDirectory $systemLogDirectory -ProcessId $systemProcess.Id `
        -EventName 'system_theme_changed' -DetailsPattern "effective_theme=$oppositeTheme"

    Set-WindowsApplicationThemeValue -Value $originalValue
    $systemLog = Wait-ForApplicationLog -LogDirectory $systemLogDirectory -ProcessId $systemProcess.Id `
        -EventName 'system_theme_changed' -DetailsPattern "effective_theme=$originalTheme" -MinimumCount 1
    Stop-TestProcess -Process $systemProcess

    Set-WindowsApplicationThemeValue -Value 1
    Write-TestConfiguration -StateDirectory $explicitStateDirectory -ApplicationTheme Light
    $explicitProcess = Start-Process -FilePath $executable -ArgumentList @(
        '--smoke-auto-close-ms', '20000',
        '--log-dir', $explicitLogDirectory,
        '--state-dir', $explicitStateDirectory
    ) -PassThru
    $explicitLog = Wait-ForApplicationLog -LogDirectory $explicitLogDirectory -ProcessId $explicitProcess.Id `
        -EventName 'configuration_shown' -DetailsPattern 'default=Black/Medium/Light;effective_theme=Light'

    Set-WindowsApplicationThemeValue -Value 0
    Start-Sleep -Milliseconds 1200
    if ($explicitProcess.HasExited) {
        throw 'Explicit-theme application exited unexpectedly during the live system change.'
    }
    $explicitRecords = @(Import-Csv -LiteralPath $explicitLog)
    if (@($explicitRecords | Where-Object { $_.event_name -eq 'system_theme_changed' }).Count -ne 0) {
        throw 'Explicit Light preference incorrectly followed the live Windows theme change.'
    }
    $savedExplicit = Get-Content -LiteralPath (Join-Path $explicitStateDirectory 'configuration.json') -Raw | ConvertFrom-Json
    if ($savedExplicit.applicationTheme -ne 'Light') {
        throw "Explicit theme changed unexpectedly: $($savedExplicit.applicationTheme)"
    }
    Stop-TestProcess -Process $explicitProcess

    Restore-WindowsApplicationThemeValue
    Write-TestConfiguration -StateDirectory $cleaningStateDirectory -ApplicationTheme System
    $cleaningProcess = Start-Process -FilePath $executable -ArgumentList @(
        '--acceptance-auto-start-ms', '500',
        '--acceptance-max-touch-points', '10',
        '--smoke-auto-close-ms', '6000',
        '--log-dir', $cleaningLogDirectory,
        '--state-dir', $cleaningStateDirectory
    ) -PassThru
    $cleaningLog = Wait-ForApplicationLog -LogDirectory $cleaningLogDirectory -ProcessId $cleaningProcess.Id `
        -EventName 'window_shown'

    Set-WindowsApplicationThemeValue -Value $oppositeValue
    $cleaningLog = Wait-ForApplicationLog -LogDirectory $cleaningLogDirectory -ProcessId $cleaningProcess.Id `
        -EventName 'system_theme_changed' -DetailsPattern "effective_theme=$oppositeTheme"
    Start-Sleep -Milliseconds 500
    if ($cleaningProcess.HasExited) {
        throw 'Cleaning session exited unexpectedly after the live system theme change.'
    }
    $activeCleaningRecords = @(Import-Csv -LiteralPath $cleaningLog)
    if (@($activeCleaningRecords | Where-Object { $_.event_name -eq 'window_shown' }).Count -ne 1) {
        throw 'Live theme change recreated the cleaning overlay.'
    }
    if (@($activeCleaningRecords | Where-Object { $_.event_name -eq 'window_closed' }).Count -ne 0) {
        throw 'Live theme change interrupted the cleaning overlay.'
    }

    Set-WindowsApplicationThemeValue -Value $originalValue
    $cleaningLog = Wait-ForApplicationLog -LogDirectory $cleaningLogDirectory -ProcessId $cleaningProcess.Id `
        -EventName 'system_theme_changed' -DetailsPattern "effective_theme=$originalTheme"
    if (-not $cleaningProcess.WaitForExit(10000)) {
        throw 'Cleaning-session theme verification did not close within the controlled timeout.'
    }
    $cleaningRecords = @(Import-Csv -LiteralPath $cleaningLog)
    foreach ($requiredEvent in @('window_shown', 'window_closed', 'app_closed')) {
        if (@($cleaningRecords | Where-Object { $_.event_name -eq $requiredEvent }).Count -ne 1) {
            throw "Cleaning-session theme verification expected exactly one '$requiredEvent' event."
        }
    }
    if (@($cleaningRecords | Where-Object { $_.event_name -in @('protection_failed', 'start_failed') }).Count -ne 0) {
        throw 'Cleaning-session theme verification recorded a failure event.'
    }
}
finally {
    Stop-TestProcess -Process $cleaningProcess
    Stop-TestProcess -Process $explicitProcess
    Stop-TestProcess -Process $systemProcess
    Restore-WindowsApplicationThemeValue
}

$restoredValue = if ($originalExists) {
    [int](Get-ItemPropertyValue -LiteralPath $personalizePath -Name $valueName -ErrorAction Stop)
} else {
    $null
}
if ($originalExists -and $restoredValue -ne $originalValue) {
    throw "Windows application theme was not restored: expected=$originalValue actual=$restoredValue"
}

$result = [ordered]@{
    executed_at = (Get-Date).ToString('o')
    configuration = $Configuration
    original_value_existed = $originalExists
    original_value = if ($originalExists) { $originalValue } else { $null }
    restored_value = $restoredValue
    system_follow_initial = $originalTheme
    system_follow_changed_to = $oppositeTheme
    system_follow_restored_to = $originalTheme
    explicit_preference = 'Light'
    explicit_system_changed_to = 'Dark'
    explicit_preference_remained = 'Light'
    cleaning_session_live_theme_change = 'PASS_WITHOUT_INTERRUPTION_OR_RECREATION'
    system_follow_result = 'PASS'
    explicit_override_result = 'PASS'
    system_log = $systemLog
    explicit_log = $explicitLog
    cleaning_log = $cleaningLog
}
$result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8

$markdown = @"
# M5 live Windows theme verification

| Check | Result |
| --- | --- |
| System preference initial theme | $originalTheme |
| System preference live change | PASS: $originalTheme -> $oppositeTheme -> $originalTheme |
| Explicit Light while Windows changes to Dark | PASS: remained Light |
| System change during cleaning | PASS: overlay was not interrupted or recreated |
| Registry value restored | PASS: $restoredValue |
| System-follow log | $systemLog |
| Explicit-theme log | $explicitLog |
| Cleaning-session log | $cleaningLog |

The script restores the original `AppsUseLightTheme` value and closes both test processes in a `finally` block.
"@
$markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8

Write-Output 'M5 live Windows theme verification: PASS'
Write-Output "System follow: $originalTheme -> $oppositeTheme -> $originalTheme"
Write-Output 'Explicit Light remained Light while Windows changed to Dark'
Write-Output 'Cleaning session remained active and was not recreated during the live theme change'
Write-Output "Windows application theme restored: $restoredValue"
Write-Output "Evidence: $evidenceDirectory"
