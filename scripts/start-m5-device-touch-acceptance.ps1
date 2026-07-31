param(
    [ValidateSet('Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$manifest = Get-ChildItem -LiteralPath (Join-Path $root 'artifacts\M5\pre-rc') -Filter 'release-manifest.json' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notlike '*\portable-smoke\*' } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
if ($null -eq $manifest) { throw 'No frozen M5 PRE-RC manifest was found.' }

& (Join-Path $PSScriptRoot 'start-m2-touch-acceptance.ps1') `
    -Configuration $Configuration `
    -ScreenSelector $ScreenSelector `
    -ArtifactRelativePath 'M5\device-touch-acceptance' `
    -SummaryScriptPath (Join-Path $PSScriptRoot 'summarize-m5-device-touch-acceptance.ps1') `
    -SessionLabel 'M5 frozen-candidate device touch acceptance' `
    -SkipBuild `
    -CandidateManifest $manifest.FullName

Write-Output 'Actions: start cleaning; perform 100 taps, 100 swipes, and at least 2 minutes of multi-touch wiping; verify system UI stays hidden; then use the top-right 3-second hold to exit.'
