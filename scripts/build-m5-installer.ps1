param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateSet('x86', 'x64', 'ARM', 'ARM64')]
    [string]$Platform = 'x64',
    [switch]$SkipApplicationBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$Platform = @{ x86 = 'x86'; x64 = 'x64'; arm = 'ARM'; arm64 = 'ARM64' }[$Platform.ToLowerInvariant()]
if (-not $SkipApplicationBuild) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration -Platform $Platform
}

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Platform\$Configuration\ScreenCleaningWizard.exe"
$applicationConfiguration = "$applicationExecutable.config"
foreach ($required in @($applicationExecutable, $applicationConfiguration)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Installer payload is missing: $required" }
}

$compilerCandidates = @(
    'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\Roslyn\csc.exe',
    'C:\Program Files\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\Roslyn\csc.exe',
    'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
)
$compiler = $compilerCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $compiler) {
    throw 'A compatible C# compiler was not found.'
}
if ($Platform -eq 'ARM64' -and ((& $compiler -help 2>&1) -join "`n") -notmatch '(?i)arm64') {
    throw "The selected C# compiler does not support ARM64: $compiler"
}

$sourceDirectory = Join-Path $root 'src\ScreenCleaningWizard.Setup'
$outputDirectory = Join-Path $root "artifacts\build\installer\$Platform\$Configuration"
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null
$installerExecutable = Join-Path $outputDirectory 'ScreenCleaningWizard.Setup.exe'
$arguments = @(
    '/nologo',
    '/target:winexe',
    "/platform:$($Platform.ToLowerInvariant())",
    '/langversion:7.3',
    '/warn:4',
    $(if ($Configuration -eq 'Release') { '/optimize+' } else { '/optimize-' }),
    "/out:$installerExecutable",
    "/win32manifest:$(Join-Path $sourceDirectory 'app.manifest')",
    "/win32icon:$(Join-Path $root 'src\ScreenCleaningWizard\Assets\app-icon.ico')",
    "/resource:$applicationExecutable,ScreenCleaningWizard.Payload.exe",
    "/resource:$applicationConfiguration,ScreenCleaningWizard.Payload.config",
    '/reference:System.dll',
    '/reference:System.Core.dll',
    '/reference:System.Windows.Forms.dll',
    '/reference:System.Xml.dll',
    (Join-Path $sourceDirectory 'Program.cs'),
    (Join-Path $sourceDirectory 'Properties\AssemblyInfo.cs')
)
& $compiler $arguments
if ($LASTEXITCODE -ne 0) { throw "Installer compilation failed with exit code $LASTEXITCODE." }

$expectedMachines = @{ x86 = 0x014c; x64 = 0x8664; ARM = 0x01c4; ARM64 = 0xaa64 }
$stream = [System.IO.File]::OpenRead($installerExecutable)
$reader = New-Object System.IO.BinaryReader($stream)
try {
    $stream.Position = 0x3c
    $peOffset = $reader.ReadInt32()
    $stream.Position = $peOffset + 4
    $actualMachine = $reader.ReadUInt16()
}
finally {
    $reader.Dispose()
    $stream.Dispose()
}
if ($actualMachine -ne $expectedMachines[$Platform]) {
    throw ('Installer PE architecture mismatch: expected {0} (0x{1:X4}), actual 0x{2:X4}.' -f $Platform, $expectedMachines[$Platform], $actualMachine)
}
if ($Platform -eq 'x64') {
    $legacyOutputDirectory = Join-Path $root "artifacts\build\installer\$Configuration"
    New-Item -ItemType Directory -Force -Path $legacyOutputDirectory | Out-Null
    Copy-Item -LiteralPath $installerExecutable -Destination (Join-Path $legacyOutputDirectory 'ScreenCleaningWizard.Setup.exe') -Force
}

$manifest = Get-Content -Raw -LiteralPath (Join-Path $sourceDirectory 'app.manifest')
if ($manifest -notmatch 'requestedExecutionLevel level="asInvoker" uiAccess="false"') {
    throw 'Installer manifest must remain asInvoker with uiAccess=false.'
}

$result = [ordered]@{
    result = 'PASS'
    status = 'PRE_RC_NOT_FOR_RELEASE'
    installer = $installerExecutable
    installer_sha256 = (Get-FileHash -LiteralPath $installerExecutable -Algorithm SHA256).Hash
    embedded_application_sha256 = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
    configuration = $Configuration
    platform = $Platform
    per_user = $true
    administrator_required = $false
    driver_or_service_install = $false
}
$result | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $outputDirectory 'installer-build.json') -Encoding UTF8

Write-Output "M5 PRE-RC installer build: PASS ($Configuration|$Platform)"
Write-Output "Installer: $installerExecutable"
Write-Output "SHA256: $($result.installer_sha256)"
