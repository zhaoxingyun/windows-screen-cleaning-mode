$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'

if (-not (Test-Path -LiteralPath $executablePath)) {
    & (Join-Path $PSScriptRoot 'build.ps1')
}

if (Get-Process -Name 'LockApp' -ErrorAction SilentlyContinue) {
    throw 'BLOCKED: the interactive Windows desktop is locked. Unlock it before running input isolation tests.'
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class M0MouseInput
{
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll")]
    public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);

    public const uint LeftDown = 0x0002;
    public const uint LeftUp = 0x0004;
}
'@

$primary = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$targetX = $primary.X + [int]($primary.Width / 2)
$targetY = $primary.Y + [int]($primary.Height / 2)
$recorder = $null
$overlay = $null

function Wait-ForWindowLog {
    param(
        [string]$Prefix,
        [int]$ProcessId,
        [int]$TimeoutSeconds
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        Start-Sleep -Milliseconds 100
        $candidate = Get-ChildItem -LiteralPath $logDirectory -Filter "$Prefix-*-$ProcessId.csv" -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($null -ne $candidate -and (Get-Content -LiteralPath $candidate.FullName -Raw) -match 'window_shown') {
            return $candidate
        }
    } while ([DateTime]::UtcNow -lt $deadline)

    throw "$Prefix did not log window_shown before the readiness deadline."
}

try {
    $recorder = Start-Process -FilePath $executablePath -ArgumentList @('--mode','recorder','--screen','primary','--auto-close-ms','10000','--log-dir',$logDirectory) -PassThru
    $recorderLog = Wait-ForWindowLog -Prefix 'recorder' -ProcessId $recorder.Id -TimeoutSeconds 8
    $overlay = Start-Process -FilePath $executablePath -ArgumentList @('--mode','overlay','--screen','primary','--auto-close-ms','7000','--log-dir',$logDirectory) -PassThru
    $overlayLog = Wait-ForWindowLog -Prefix 'overlay' -ProcessId $overlay.Id -TimeoutSeconds 8

    [M0MouseInput]::SetCursorPos($targetX, $targetY) | Out-Null
    for ($index = 0; $index -lt 10; $index++) {
        [M0MouseInput]::mouse_event([M0MouseInput]::LeftDown, 0, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 25
        [M0MouseInput]::mouse_event([M0MouseInput]::LeftUp, 0, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 40
    }

    $overlay.WaitForExit(12000) | Out-Null
    $recorder.WaitForExit(12000) | Out-Null

    if (-not $overlay.HasExited -or -not $recorder.HasExited) {
        throw 'One or more isolation test processes did not exit on time.'
    }

    if ($null -eq $overlayLog -or $null -eq $recorderLog) {
        throw 'Isolation test logs were not found.'
    }

    $overlayContent = Get-Content -LiteralPath $overlayLog.FullName -Raw
    $recorderContent = Get-Content -LiteralPath $recorderLog.FullName -Raw
    $overlayDownCount = ([regex]::Matches($overlayContent, ',overlay,(mouse_down|pointer_down),')).Count
    $recorderClickCount = ([regex]::Matches($recorderContent, ',recorder,(mouse_(down|up|click|double_click)|pointer_(down|up)),')).Count

    if ($overlayDownCount -ne 10) {
        throw "The overlay received $overlayDownCount mouse-down events; expected 10."
    }

    if ($recorderClickCount -ne 0) {
        throw "The recorder received $recorderClickCount click-related events while covered; expected 0."
    }

    Write-Output 'Mouse isolation: PASS (10/10 events consumed by overlay, 0 reached recorder)'
    Write-Output "Overlay evidence: $($overlayLog.FullName)"
    Write-Output "Recorder evidence: $($recorderLog.FullName)"
    Write-Output 'This does not replace real touch or multi-touch testing.'
}
finally {
    foreach ($testProcess in @($overlay, $recorder)) {
        if ($null -ne $testProcess -and -not $testProcess.HasExited) {
            Stop-Process -Id $testProcess.Id -Force -ErrorAction SilentlyContinue
        }
    }
}
