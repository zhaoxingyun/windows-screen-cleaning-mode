param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor'
)

$ErrorActionPreference = 'Stop'
$summaryScript = Join-Path $PSScriptRoot 'summarize-m4-lifecycle-acceptance.ps1'
& (Join-Path $PSScriptRoot 'start-m2-touch-acceptance.ps1') `
    -Configuration $Configuration `
    -ScreenSelector $ScreenSelector `
    -ArtifactRelativePath 'M4\lifecycle-acceptance' `
    -PostOverlayWaitSeconds 5 `
    -SummaryScriptPath $summaryScript `
    -SessionLabel 'M4 lifecycle acceptance session'
