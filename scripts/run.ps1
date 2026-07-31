param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateSet('x86', 'x64', 'ARM', 'ARM64')]
    [string]$Platform = 'x64'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$Platform = @{ x86 = 'x86'; x64 = 'x64'; arm = 'ARM'; arm64 = 'ARM64' }[$Platform.ToLowerInvariant()]
$executable = Join-Path $root "artifacts\build\bin\$Platform\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $executable)) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration -Platform $Platform
}
Start-Process -FilePath $executable
