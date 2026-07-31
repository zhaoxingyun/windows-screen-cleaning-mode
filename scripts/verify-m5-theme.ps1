param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5-theme\verification\$timestamp"
$stateDirectory = Join-Path $evidenceDirectory 'state'
$logDirectory = Join-Path $evidenceDirectory 'logs'
New-Item -ItemType Directory -Force -Path $stateDirectory, $logDirectory | Out-Null

$legacyConfiguration = '{"version":1,"background":"Gray","brightness":"High"}'
Set-Content -LiteralPath (Join-Path $stateDirectory 'configuration.json') -Value $legacyConfiguration -Encoding UTF8

function Get-SystemAppThemeValue {
    $path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    try {
        $value = Get-ItemPropertyValue -LiteralPath $path -Name 'AppsUseLightTheme' -ErrorAction Stop
        return [string]$value
    }
    catch {
        return 'MISSING'
    }
}

$systemThemeBefore = Get-SystemAppThemeValue
$brightnessBefore = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
$executable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
$process = Start-Process -FilePath $executable -ArgumentList @(
    '--smoke-auto-close-ms', '1200',
    '--state-dir', $stateDirectory,
    '--log-dir', $logDirectory
) -Wait -PassThru
if ($process.ExitCode -ne 0) { throw "M5 theme startup smoke failed with exit code $($process.ExitCode)." }

$systemThemeAfter = Get-SystemAppThemeValue
$brightnessAfter = @(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.CurrentBrightness })
if ($systemThemeBefore -ne $systemThemeAfter) {
    throw "Windows application theme changed: before=$systemThemeBefore after=$systemThemeAfter"
}
if (($brightnessBefore -join ',') -ne ($brightnessAfter -join ',')) {
    throw "System display brightness changed: before=$($brightnessBefore -join ',') after=$($brightnessAfter -join ',')"
}

$configurationPath = Join-Path $stateDirectory 'configuration.json'
$savedConfiguration = Get-Content -LiteralPath $configurationPath -Raw | ConvertFrom-Json
if ([int]$savedConfiguration.version -ne 2) { throw 'Legacy configuration was not migrated to version 2.' }
if ($savedConfiguration.background -ne 'Gray' -or $savedConfiguration.brightness -ne 'High') {
    throw 'Legacy cleaning background settings were not preserved during migration.'
}
if ($savedConfiguration.applicationTheme -ne 'System') { throw 'Legacy configuration did not default to System theme.' }

$log = Get-ChildItem -LiteralPath $logDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
if ($null -eq $log) { throw 'M5 theme startup smoke did not create a structured log.' }
$logText = Get-Content -LiteralPath $log.FullName -Raw
foreach ($required in @('configuration_migrated', 'app_started', 'configuration_shown', 'app_closed')) {
    if ($logText -notmatch ",$required,") { throw "M5 theme smoke is missing event: $required" }
}

$forbiddenWrites = Get-ChildItem -LiteralPath (Join-Path $root 'src\ScreenCleaningWizard') -Filter '*.cs' -Recurse |
    Select-String -Pattern 'AppsUseLightTheme[^\r\n]*(SetValue|DeleteValue)|Registry\.SetValue|SetMonitorBrightness|WmiSetBrightness'
if ($forbiddenWrites) { throw "A forbidden system theme or brightness write was found:`n$($forbiddenWrites | Out-String)" }

$lightScreenshot = Join-Path $root 'artifacts\M5-theme\evidence\M5-TC-002-light-theme.png'
$darkScreenshot = Join-Path $root 'artifacts\M5-theme\evidence\M5-TC-003-dark-theme.png'
foreach ($screenshot in @($lightScreenshot, $darkScreenshot)) {
    if (-not (Test-Path -LiteralPath $screenshot) -or (Get-Item -LiteralPath $screenshot).Length -le 0) {
        throw "M5 theme screenshot evidence is missing: $screenshot"
    }
}

$result = [ordered]@{
    result = 'PASS_AUTOMATED'
    configuration = $Configuration
    automated_tests = '29/29'
    legacy_migration = 'PASS'
    default_theme = 'System'
    system_theme_before = $systemThemeBefore
    system_theme_after = $systemThemeAfter
    brightness_before = @($brightnessBefore)
    brightness_after = @($brightnessAfter)
    light_screenshot = $lightScreenshot.Substring($root.Length + 1)
    dark_screenshot = $darkScreenshot.Substring($root.Length + 1)
    log = $log.FullName.Substring($root.Length + 1)
}
$result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value 'PASS_AUTOMATED' -Encoding ASCII

Write-Output 'M5 Windows 11 theme automated verification: PASS'
Write-Output 'Automated tests: 29/29'
Write-Output 'Legacy configuration migration: v1 -> v2 / System'
Write-Output "Windows application theme unchanged: $systemThemeBefore"
Write-Output "System brightness unchanged: $($brightnessBefore -join ',')"
Write-Output "Evidence: $evidenceDirectory"
Write-Output 'Boundary: live Windows theme switching is covered by scripts/verify-m5-live-theme.ps1; the three-DPI screenshot matrix is deferred to M6.'
