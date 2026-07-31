$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$sourceRoot = Join-Path $prototypeRoot 'src'
$buildRoot = Join-Path $prototypeRoot 'build'
$executablePath = Join-Path $buildRoot 'ScreenCleaningWizard.M0.exe'
$compilerPath = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'

if (-not (Test-Path -LiteralPath $compilerPath)) {
    throw "The .NET Framework C# compiler was not found: $compilerPath"
}

New-Item -ItemType Directory -Force -Path $buildRoot | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $buildRoot 'logs') | Out-Null

$sources = Get-ChildItem -LiteralPath $sourceRoot -Filter '*.cs' | Sort-Object Name
if ($sources.Count -eq 0) {
    throw "No C# source files were found: $sourceRoot"
}

$compilerArguments = @(
    '/nologo',
    '/target:winexe',
    '/platform:anycpu',
    '/optimize+',
    '/debug:pdbonly',
    '/warn:4',
    "/out:$executablePath",
    "/win32manifest:$(Join-Path $prototypeRoot 'app.manifest')",
    '/reference:System.dll',
    '/reference:System.Core.dll',
    '/reference:System.Drawing.dll',
    '/reference:System.Windows.Forms.dll'
)
$compilerArguments += $sources.FullName

& $compilerPath $compilerArguments
if ($LASTEXITCODE -ne 0) {
    throw "Compilation failed with exit code $LASTEXITCODE"
}

Copy-Item -LiteralPath (Join-Path $prototypeRoot 'app.config') -Destination "$executablePath.config" -Force
$recorderExecutablePath = Join-Path $buildRoot 'ScreenCleaningWizard.M0.Recorder.exe'
Copy-Item -LiteralPath $executablePath -Destination $recorderExecutablePath -Force
Copy-Item -LiteralPath "$executablePath.config" -Destination "$recorderExecutablePath.config" -Force
$automationExecutablePath = Join-Path $buildRoot 'ScreenCleaningWizard.M0.Automation.exe'
Copy-Item -LiteralPath $executablePath -Destination $automationExecutablePath -Force
Copy-Item -LiteralPath "$executablePath.config" -Destination "$automationExecutablePath.config" -Force

$selfTest = Start-Process -FilePath $executablePath -ArgumentList @('--mode','self-test','--log-dir',(Join-Path $buildRoot 'logs')) -Wait -PassThru
if ($selfTest.ExitCode -ne 0) {
    throw "Self-tests failed with exit code $($selfTest.ExitCode)"
}

Write-Output "Build succeeded: $executablePath"
Write-Output "Recorder entry point: $recorderExecutablePath"
Write-Output "Automation entry point: $automationExecutablePath"
Write-Output 'Self-tests: PASS'
