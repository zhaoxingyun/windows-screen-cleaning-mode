param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$buildScript = Join-Path $PSScriptRoot 'build.ps1'
$installerBuildScript = Join-Path $PSScriptRoot 'build-m5-installer.ps1'
$results = @()

foreach ($platform in @('x86', 'x64', 'ARM', 'ARM64')) {
    Write-Output "Building $Configuration|$platform..."
    & $buildScript -Configuration $Configuration -Platform $platform
    if ($LASTEXITCODE -ne 0) {
        throw "$Configuration|$platform build failed with exit code $LASTEXITCODE."
    }
    & $installerBuildScript -Configuration $Configuration -Platform $platform -SkipApplicationBuild
    if ($LASTEXITCODE -ne 0) {
        throw "$Configuration|$platform installer build failed with exit code $LASTEXITCODE."
    }

    $results += [ordered]@{
        platform = $platform
        configuration = $Configuration
        application = Join-Path (Split-Path -Parent $PSScriptRoot) "artifacts\build\bin\$platform\$Configuration\ScreenCleaningWizard.exe"
        installer = Join-Path (Split-Path -Parent $PSScriptRoot) "artifacts\build\installer\$platform\$Configuration\ScreenCleaningWizard.Setup.exe"
        status = 'PASS'
    }
}

Write-Output ''
Write-Output 'Platform matrix: PASS (4/4 applications, tests, and installers)'
$results | ForEach-Object {
    Write-Output ("{0}|{1} application: {2}" -f $_.configuration, $_.platform, $_.application)
    Write-Output ("{0}|{1} installer: {2}" -f $_.configuration, $_.platform, $_.installer)
}
