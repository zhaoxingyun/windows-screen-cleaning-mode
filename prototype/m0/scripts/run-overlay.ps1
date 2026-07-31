$ErrorActionPreference = 'Stop'

$prototypeRoot = Split-Path -Parent $PSScriptRoot
$executablePath = Join-Path $prototypeRoot 'build\ScreenCleaningWizard.M0.exe'
$logDirectory = Join-Path $prototypeRoot 'build\logs'

if (-not (Test-Path -LiteralPath $executablePath)) {
    & (Join-Path $PSScriptRoot 'build.ps1')
}

& $executablePath --mode overlay --color black --brightness medium --screen cursor --log-dir $logDirectory
