param(
    [ValidateSet('Release')]
    [string]$Configuration = 'Release',
    [string]$ScreenSelector = 'cursor',
    [ValidateRange(1, 30)]
    [int]$Cycles = 10,
    [ValidateRange(30, 600)]
    [int]$RecoveredTouchTimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$manifest = Get-ChildItem -LiteralPath (Join-Path $root 'artifacts\M5\pre-rc') -Filter 'release-manifest.json' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notlike '*\portable-smoke\*' } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
if ($null -eq $manifest) { throw 'No frozen M5 PRE-RC manifest was found.' }

& (Join-Path $PSScriptRoot 'start-m3-force-kill-acceptance.ps1') `
    -Configuration $Configuration `
    -ScreenSelector $ScreenSelector `
    -Cycles $Cycles `
    -ArtifactRelativePath 'M5\force-kill-acceptance' `
    -SkipBuild `
    -CandidateManifest $manifest.FullName `
    -RecoveredTouchTimeoutSeconds $RecoveredTouchTimeoutSeconds `
    -EvidenceTitle 'M5 Frozen Candidate Force-Kill Recovery Acceptance Result'
