param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$installerBuildScript = Join-Path $PSScriptRoot 'build-m5-installer.ps1'
$platforms = @('x86', 'x64', 'ARM', 'ARM64')
$expectedMachines = @{
    x86 = 0x014c
    x64 = 0x8664
    ARM = 0x01c4
    ARM64 = 0xaa64
}

function Get-PeMachine([string]$Path) {
    $stream = [System.IO.File]::OpenRead($Path)
    $reader = New-Object System.IO.BinaryReader($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Not a valid PE file: $Path" }
        $stream.Position = 0x3c
        $peOffset = $reader.ReadInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { throw "PE signature is invalid: $Path" }
        return $reader.ReadUInt16()
    }
    finally {
        $reader.Dispose()
        $stream.Dispose()
    }
}

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $OutputDirectory = Join-Path $root "artifacts\packages\installers-$timestamp"
}
elseif (-not [System.IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory = Join-Path $root $OutputDirectory
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)

if (Test-Path -LiteralPath $OutputDirectory) {
    if (@(Get-ChildItem -LiteralPath $OutputDirectory -Force).Count -gt 0) {
        throw "OutputDirectory must be empty: $OutputDirectory"
    }
}
else {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$packages = @()
$checksumLines = @()
$version = $null

foreach ($platform in $platforms) {
    Write-Output "Building $Configuration|$platform application and installer..."
    & $installerBuildScript -Configuration $Configuration -Platform $platform
    if ($LASTEXITCODE -ne 0) {
        throw "$Configuration|$platform installer build failed with exit code $LASTEXITCODE."
    }

    $builtInstaller = Join-Path $root "artifacts\build\installer\$platform\$Configuration\ScreenCleaningWizard.Setup.exe"
    if (-not (Test-Path -LiteralPath $builtInstaller -PathType Leaf)) {
        throw "Installer was not produced: $builtInstaller"
    }

    $machine = Get-PeMachine $builtInstaller
    if ($machine -ne $expectedMachines[$platform]) {
        throw ('Installer PE architecture mismatch for {0}: expected 0x{1:X4}, actual 0x{2:X4}.' -f $platform, $expectedMachines[$platform], $machine)
    }

    $fileVersion = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($builtInstaller).FileVersion
    if ([string]::IsNullOrWhiteSpace($version)) { $version = $fileVersion }
    elseif ($fileVersion -ne $version) { throw "Installer version mismatch: expected $version, actual $fileVersion ($platform)." }

    $architectureLabel = $platform.ToLowerInvariant()
    $packageName = "screen-cleaning-mode-$version-$architectureLabel-setup.exe"
    $packagePath = Join-Path $OutputDirectory $packageName
    Copy-Item -LiteralPath $builtInstaller -Destination $packagePath
    $hash = (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash
    $checksumLines += "$hash  $packageName"
    $packages += [ordered]@{
        architecture = $platform
        pe_machine = ('0x{0:X4}' -f $machine)
        file = $packageName
        bytes = (Get-Item -LiteralPath $packagePath).Length
        sha256 = $hash
    }
}

$manifest = [ordered]@{
    product_name = '屏幕清洁模式'
    version = $version
    configuration = $Configuration
    created_at = (Get-Date).ToString('O')
    framework = '.NET Framework 4.8.1'
    platforms = $platforms
    signed = $false
    packages = $packages
}
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $OutputDirectory 'installers-manifest.json') -Encoding UTF8
$checksumLines | Set-Content -LiteralPath (Join-Path $OutputDirectory 'SHA256SUMS.txt') -Encoding ASCII

Write-Output ''
Write-Output 'Installer package matrix: PASS (4/4)'
Write-Output "Output: $OutputDirectory"
$packages | ForEach-Object { Write-Output ("{0}: {1}" -f $_.architecture, (Join-Path $OutputDirectory $_.file)) }
