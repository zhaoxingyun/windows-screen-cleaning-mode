param(
    [Parameter(Mandatory = $true)]
    [string]$SessionDirectory,
    [Parameter(Mandatory = $true)]
    [int]$ApplicationProcessId,
    [Parameter(Mandatory = $true)]
    [int]$RecorderProcessId,
    [int]$PostOverlayWaitSeconds = 0,
    [string]$SummaryScriptPath = ''
)

$ErrorActionPreference = 'Stop'
$deadline = [DateTime]::UtcNow.AddMinutes(60)
$overlayWasShown = $false
$recorderResetSent = $false
$completionReason = 'timeout'

if (-not ('M2AcceptanceWatcherNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class M2AcceptanceWatcherNativeMethods
{
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool PostMessage(IntPtr windowHandle, uint message, IntPtr wParam, IntPtr lParam);
}
'@
}

function Close-Gracefully {
    param([int]$ProcessId)
    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if ($null -eq $process) { return }
    $process.CloseMainWindow() | Out-Null
    $process.WaitForExit(5000) | Out-Null
}

try {
    do {
        Start-Sleep -Milliseconds 150
        $applicationLog = Get-ChildItem -LiteralPath $SessionDirectory -Filter "application-*-$ApplicationProcessId.csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($null -ne $applicationLog) {
            $content = Get-Content -LiteralPath $applicationLog.FullName -Raw
            if ($content -match ',overlay,window_shown,') {
                $overlayWasShown = $true
                if (-not $recorderResetSent) {
                    $recorderProcess = Get-Process -Id $RecorderProcessId -ErrorAction Stop
                    if ($recorderProcess.MainWindowHandle -eq [IntPtr]::Zero) {
                        throw 'Recorder main window is unavailable for synchronized reset.'
                    }

                    if (-not [M2AcceptanceWatcherNativeMethods]::PostMessage(
                        $recorderProcess.MainWindowHandle,
                        0x8001,
                        [IntPtr]::Zero,
                        [IntPtr]::Zero)) {
                        throw 'Failed to request synchronized recorder reset.'
                    }

                    $recorderResetSent = $true
                    Set-Content -LiteralPath (Join-Path $SessionDirectory 'recorder-reset-ready.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
                }
            }
            if ($overlayWasShown -and $content -match ',overlay,window_closed,') {
                $completionReason = 'overlay_closed'
                if ($PostOverlayWaitSeconds -gt 0) {
                    Start-Sleep -Seconds $PostOverlayWaitSeconds
                }
                break
            }
        }

        if ($null -eq (Get-Process -Id $ApplicationProcessId -ErrorAction SilentlyContinue)) {
            $completionReason = 'application_exited'
            break
        }
    } while ([DateTime]::UtcNow -lt $deadline)
}
finally {
    Close-Gracefully -ProcessId $RecorderProcessId
    Close-Gracefully -ProcessId $ApplicationProcessId
    Start-Sleep -Milliseconds 300

    $brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
    [ordered]@{
        completed_at = (Get-Date).ToString('O')
        completion_reason = $completionReason
        overlay_was_shown = $overlayWasShown
        recorder_reset_sent = $recorderResetSent
        post_overlay_wait_seconds = $PostOverlayWaitSeconds
        brightness_after = $brightnessAfter
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $SessionDirectory 'completion.json') -Encoding UTF8

    $summaryScript = if ([string]::IsNullOrWhiteSpace($SummaryScriptPath)) {
        Join-Path $PSScriptRoot 'summarize-m2-touch-acceptance.ps1'
    } else {
        $SummaryScriptPath
    }
    & $summaryScript -SessionDirectory $SessionDirectory
    Set-Content -LiteralPath (Join-Path $SessionDirectory 'watcher-complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8
}
