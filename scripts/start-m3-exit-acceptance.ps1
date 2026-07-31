param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor'
)

$ErrorActionPreference = 'Stop'
$summaryScript = Join-Path $PSScriptRoot 'summarize-m3-exit-acceptance.ps1'
& (Join-Path $PSScriptRoot 'start-m2-touch-acceptance.ps1') `
    -Configuration $Configuration `
    -ScreenSelector $ScreenSelector `
    -ArtifactRelativePath 'M3\exit-acceptance' `
    -PostOverlayWaitSeconds 5 `
    -SummaryScriptPath $summaryScript `
    -SessionLabel 'M3 normal-exit and no-replay acceptance session'
