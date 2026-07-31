param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateSet('x86', 'x64', 'ARM', 'ARM64')]
    [string]$Platform = 'x64',
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$solution = Join-Path $root 'ScreenCleaningWizard.sln'
$platformNames = @{
    x86 = 'x86'
    x64 = 'x64'
    arm = 'ARM'
    arm64 = 'ARM64'
}
$Platform = $platformNames[$Platform.ToLowerInvariant()]
$compilerPlatform = $Platform.ToLowerInvariant()
$expectedMachines = @{
    x86 = 0x014c
    x64 = 0x8664
    ARM = 0x01c4
    ARM64 = 0xaa64
}

function Assert-PeMachine([string]$Path, [int]$ExpectedMachine, [string]$Architecture) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Build output was not produced: $Path"
    }

    $stream = [System.IO.File]::OpenRead($Path)
    $reader = New-Object System.IO.BinaryReader($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Not a valid PE file: $Path" }
        $stream.Position = 0x3c
        $peOffset = $reader.ReadInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { throw "PE signature is invalid: $Path" }
        $actualMachine = $reader.ReadUInt16()
    }
    finally {
        $reader.Dispose()
        $stream.Dispose()
    }

    if ($actualMachine -ne $ExpectedMachine) {
        throw ('PE architecture mismatch for {0}: expected {1} (0x{2:X4}), actual 0x{3:X4}.' -f $Path, $Architecture, $ExpectedMachine, $actualMachine)
    }
}

function Test-CanRunTarget([string]$Architecture) {
    $nativeArchitecture = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($nativeArchitecture)) {
        $nativeArchitecture = $env:PROCESSOR_ARCHITECTURE
    }
    if ($null -eq $nativeArchitecture) { $nativeArchitecture = '' }
    $nativeArchitecture = $nativeArchitecture.ToUpperInvariant()

    switch ($Architecture) {
        'x86' { return $nativeArchitecture -in @('X86', 'AMD64', 'ARM64') }
        'x64' { return $nativeArchitecture -in @('AMD64', 'ARM64') }
        'ARM' { return $nativeArchitecture -in @('ARM', 'ARM64') }
        'ARM64' { return $nativeArchitecture -eq 'ARM64' }
        default { return $false }
    }
}

$applicationOutput = Join-Path $root "artifacts\build\bin\$Platform\$Configuration"
$testOutput = Join-Path $root "artifacts\build\tests\$Platform\$Configuration"
$applicationExecutable = Join-Path $applicationOutput 'ScreenCleaningWizard.exe'
$testExecutable = Join-Path $testOutput 'ScreenCleaningWizard.Tests.exe'

$msbuildCandidates = @(
    'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\MSBuild.exe',
    'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\amd64\MSBuild.exe'
)
$msbuild = $msbuildCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $msbuild) {
    $command = Get-Command msbuild -ErrorAction SilentlyContinue
    if ($command) { $msbuild = $command.Source }
}

$targetingPack = 'C:\Program Files (x86)\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8.1'
if ($msbuild -and (Test-Path -LiteralPath $targetingPack)) {
    & $msbuild $solution /nologo /m /t:Build "/p:Configuration=$Configuration" "/p:Platform=$Platform" /v:minimal
    if ($LASTEXITCODE -ne 0) { throw "MSBuild failed with exit code $LASTEXITCODE." }
    Write-Output 'Compiler path: MSBuild with .NET Framework 4.8.1 targeting pack'
}
else {
    $compilerCandidates = @(
        'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\Roslyn\csc.exe',
        'C:\Program Files\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\Roslyn\csc.exe',
        'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    )
    $compiler = $compilerCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $compiler) {
        throw 'Neither the .NET Framework 4.8.1 targeting pack nor a compatible C# compiler was found.'
    }
    if ($Platform -eq 'ARM64') {
        $compilerHelp = (& $compiler -help 2>&1) -join "`n"
        if ($compilerHelp -notmatch '(?i)arm64') {
            throw "The selected C# compiler does not support ARM64: $compiler"
        }
    }

    New-Item -ItemType Directory -Force -Path $applicationOutput, $testOutput | Out-Null
    $applicationSources = @(Get-ChildItem -LiteralPath (Join-Path $root 'src\ScreenCleaningWizard') -Recurse -Filter '*.cs' | Sort-Object FullName | ForEach-Object { $_.FullName })
    $applicationArguments = @(
        '-nologo',
        '-target:winexe',
        "-platform:$compilerPlatform",
        '-langversion:7.3',
        $(if ($Configuration -eq 'Release') { '-optimize+' } else { '-optimize-' }),
        '-debug:pdbonly',
        '-warn:4',
        $(if ($Configuration -eq 'Debug') { '-define:DEBUG;TRACE' } else { '-define:TRACE' }),
        "-out:$applicationExecutable",
        ("-win32manifest:" + (Join-Path $root 'src\ScreenCleaningWizard\app.manifest')),
        ("-win32icon:" + (Join-Path $root 'src\ScreenCleaningWizard\Assets\app-icon.ico')),
        '-reference:System.dll',
        '-reference:System.Core.dll',
        '-reference:System.Drawing.dll',
        '-reference:System.Web.Extensions.dll',
        '-reference:System.Windows.Forms.dll'
    ) + $applicationSources
    & $compiler $applicationArguments
    if ($LASTEXITCODE -ne 0) { throw "Application compilation failed with exit code $LASTEXITCODE." }
    Copy-Item -LiteralPath (Join-Path $root 'src\ScreenCleaningWizard\App.config') -Destination "$applicationExecutable.config" -Force

    $testSources = @(Get-ChildItem -LiteralPath (Join-Path $root 'tests\ScreenCleaningWizard.Tests') -Recurse -Filter '*.cs' | Sort-Object FullName | ForEach-Object { $_.FullName })
    $testArguments = @(
        '-nologo',
        '-target:exe',
        "-platform:$compilerPlatform",
        '-langversion:7.3',
        $(if ($Configuration -eq 'Release') { '-optimize+' } else { '-optimize-' }),
        '-debug:pdbonly',
        '-warn:4',
        $(if ($Configuration -eq 'Debug') { '-define:DEBUG;TRACE' } else { '-define:TRACE' }),
        "-out:$testExecutable",
        '-reference:System.dll',
        '-reference:System.Core.dll',
        '-reference:System.Drawing.dll',
        '-reference:System.Web.Extensions.dll',
        '-reference:System.Windows.Forms.dll',
        "-reference:$applicationExecutable"
    ) + $testSources
    & $compiler $testArguments
    if ($LASTEXITCODE -ne 0) { throw "Test compilation failed with exit code $LASTEXITCODE." }
    Copy-Item -LiteralPath $applicationExecutable -Destination (Join-Path $testOutput 'ScreenCleaningWizard.exe') -Force
    Copy-Item -LiteralPath "$applicationExecutable.config" -Destination (Join-Path $testOutput 'ScreenCleaningWizard.exe.config') -Force
    Write-Output "Compiler path: direct C# compiler ($compiler)"
}

Assert-PeMachine $applicationExecutable $expectedMachines[$Platform] $Platform
Assert-PeMachine $testExecutable $expectedMachines[$Platform] $Platform

$automationExecutable = Join-Path $applicationOutput 'ScreenCleaningWizard.Automation.exe'
Copy-Item -LiteralPath $applicationExecutable -Destination $automationExecutable -Force
if (Test-Path -LiteralPath "$applicationExecutable.config") {
    Copy-Item -LiteralPath "$applicationExecutable.config" -Destination "$automationExecutable.config" -Force
}

# Keep the historical x64 artifact paths available to the existing M1-M6 acceptance scripts.
if ($Platform -eq 'x64') {
    $legacyApplicationOutput = Join-Path $root "artifacts\build\bin\$Configuration"
    $legacyTestOutput = Join-Path $root "artifacts\build\tests\$Configuration"
    New-Item -ItemType Directory -Force -Path $legacyApplicationOutput, $legacyTestOutput | Out-Null
    Get-ChildItem -LiteralPath $applicationOutput -File | Copy-Item -Destination $legacyApplicationOutput -Force
    Get-ChildItem -LiteralPath $testOutput -File | Copy-Item -Destination $legacyTestOutput -Force
}

$testStatus = 'COMPILE_ONLY'
if (-not $SkipTests -and (Test-CanRunTarget $Platform)) {
    & $testExecutable
    if ($LASTEXITCODE -ne 0) { throw "Automated tests failed with exit code $LASTEXITCODE." }
    $testStatus = 'RUNTIME_PASS'
}
elseif ($SkipTests) {
    Write-Output "Automated tests: SKIPPED by -SkipTests ($Platform)"
}
else {
    Write-Output "Automated tests: COMPILE PASS; runtime skipped because this host cannot execute $Platform binaries."
}

Write-Output "Application build: PASS ($Configuration|$Platform)"
Write-Output "PE architecture: PASS ($Platform)"
Write-Output "Application: $applicationExecutable"
Write-Output "Tests: $testExecutable ($testStatus)"
