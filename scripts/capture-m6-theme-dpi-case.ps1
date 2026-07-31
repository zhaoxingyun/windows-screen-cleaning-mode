param(
    [Parameter(Mandatory = $true)]
    [ValidateSet(100, 150, 200)]
    [int]$Scale,

    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',

    [string]$EvidenceRoot,

    [string]$CandidateManifest
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$artifactRoot = Join-Path $root 'artifacts\M6\dpi-theme'
New-Item -ItemType Directory -Path $artifactRoot -Force | Out-Null
$activeSessionPath = Join-Path $artifactRoot 'active-session.txt'

if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) {
    if (Test-Path -LiteralPath $activeSessionPath -PathType Leaf) {
        $activeCandidate = (Get-Content -Raw -LiteralPath $activeSessionPath).Trim()
        if (-not [string]::IsNullOrWhiteSpace($activeCandidate) -and
            (Test-Path -LiteralPath $activeCandidate -PathType Container)) {
            $EvidenceRoot = $activeCandidate
        }
    }
    if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) {
        $EvidenceRoot = Join-Path $artifactRoot (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
    }
}

$evidenceRootPath = [IO.Path]::GetFullPath($EvidenceRoot)
if (-not $evidenceRootPath.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Evidence root must be inside the workspace: $evidenceRootPath"
}
New-Item -ItemType Directory -Path $evidenceRootPath -Force | Out-Null
Set-Content -LiteralPath $activeSessionPath -Value $evidenceRootPath -Encoding UTF8

if ([string]::IsNullOrWhiteSpace($CandidateManifest)) {
    $manifestFile = Get-ChildItem -LiteralPath (Join-Path $root 'artifacts\M6\candidates') `
        -Filter 'candidate-manifest.json' -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($null -eq $manifestFile) { throw 'No frozen M6 candidate manifest was found.' }
    $CandidateManifest = $manifestFile.FullName
}
$candidateManifestPath = (Resolve-Path -LiteralPath $CandidateManifest).Path
$candidate = Get-Content -Raw -LiteralPath $candidateManifestPath | ConvertFrom-Json
$applicationExecutable = Join-Path $root "artifacts\build\bin\$Configuration\ScreenCleaningWizard.exe"
if (-not (Test-Path -LiteralPath $applicationExecutable -PathType Leaf)) {
    throw "Application build not found: $applicationExecutable"
}
$applicationHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
$manifestApplicationHash = [string]$candidate.files[0].sha256
if ($applicationHash -ne $manifestApplicationHash) {
    throw "Current Release hash does not match frozen candidate $($candidate.candidate_id)."
}

Add-Type -AssemblyName System.Windows.Forms
if (-not ('M6DpiProbeNativeMethods' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class M6DpiProbeNativeMethods
{
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    public static extern uint GetDpiForSystem();
}
'@
}

if (-not [M6DpiProbeNativeMethods]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
    throw 'Could not enable Per-Monitor V2 DPI awareness for the matrix runner.'
}
$actualDpi = [int][M6DpiProbeNativeMethods]::GetDpiForSystem()
$expectedDpi = [int][Math]::Round(96 * $Scale / 100.0)
if ([Math]::Abs($actualDpi - $expectedDpi) -gt 1) {
    $actualScale = [int][Math]::Round($actualDpi * 100.0 / 96.0)
    throw "Current primary-display scale is $actualScale% (DPI $actualDpi), but this case requires $Scale%. Change Windows scale and rerun."
}

$cursorBefore = [System.Windows.Forms.Cursor]::Position
$primaryBounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$results = [System.Collections.Generic.List[object]]::new()
try {
    [System.Windows.Forms.Cursor]::Position = [System.Drawing.Point]::new(
        $primaryBounds.X + [Math]::Floor($primaryBounds.Width / 2),
        $primaryBounds.Y + [Math]::Floor($primaryBounds.Height / 2))

    foreach ($theme in @('System', 'Light', 'Dark')) {
        & (Join-Path $PSScriptRoot 'capture-m4-dpi-case.ps1') `
            -Scale $Scale `
            -EvidenceRoot $evidenceRootPath `
            -Configuration $Configuration `
            -ApplicationTheme $theme | Out-Null
        $resultPath = Join-Path $evidenceRootPath ("scale-{0}-{1}\result.json" -f $Scale, $theme.ToLowerInvariant())
        $result = Get-Content -Raw -LiteralPath $resultPath | ConvertFrom-Json
        if ($result.result -ne 'PASS') { throw "Theme capture result failed for $Scale% / $theme." }
        $results.Add($result)
    }
}
finally {
    [System.Windows.Forms.Cursor]::Position = $cursorBefore
}

$allResultFiles = @(Get-ChildItem -LiteralPath $evidenceRootPath -Filter 'result.json' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.Directory.Name -match '^scale-(100|150|200)-(system|light|dark)$' })
$allResults = @($allResultFiles | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json })
$completedScales = @($allResults | Group-Object scale_percent | Where-Object {
    $_.Count -eq 3 -and @($_.Group | Where-Object result -ne 'PASS').Count -eq 0
} | ForEach-Object { [int]$_.Name } | Sort-Object)
$matrixComplete = @($completedScales).Count -eq 3

$aggregate = [ordered]@{
    result = if ($matrixComplete) { 'PASS' } else { 'PARTIAL' }
    candidate_id = [string]$candidate.candidate_id
    application_sha256 = $applicationHash
    evidence_root = $evidenceRootPath
    completed_scales = $completedScales
    required_scales = @(100, 150, 200)
    current_scale = $Scale
    current_scale_themes = @($results | ForEach-Object { $_.application_theme })
    total_cases_passed = @($allResults | Where-Object result -eq 'PASS').Count
    total_cases_required = 9
}
$aggregate | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $evidenceRootPath 'matrix-result.json') -Encoding UTF8

$rows = @($allResults | Sort-Object scale_percent, application_theme | ForEach-Object {
    "| $($_.scale_percent)% | $($_.application_theme) | $($_.expected_effective_theme) | $($_.configuration_window.width)x$($_.configuration_window.height) | $($_.overlay_window.width)x$($_.overlay_window.height) | $($_.result) |"
}) -join "`r`n"
$markdown = @"
# M6 Theme and DPI Screenshot Matrix

| Field | Value |
| --- | --- |
| Result | $($aggregate.result) |
| Candidate | $($candidate.candidate_id) |
| Application SHA-256 | $applicationHash |
| Completed scales | $($completedScales -join ', ') |
| Cases | $($aggregate.total_cases_passed)/9 |

| Scale | Preference | Effective theme | Configuration window | Overlay window | Result |
| --- | --- | --- | --- | --- | --- |
$rows

Each case contains `configuration.png`, `cleaning.png`, `result.json`, `result.md`, isolated configuration state, and the structured application log. The runner captures only the candidate windows and restores the original cursor position.
"@
$markdown | Set-Content -LiteralPath (Join-Path $evidenceRootPath 'matrix-result.md') -Encoding UTF8

Write-Output "M6 $($candidate.candidate_id) theme/DPI scale $Scale%: PASS (System, Light, Dark)"
Write-Output "Matrix: $($aggregate.total_cases_passed)/9; result=$($aggregate.result)"
Write-Output "Evidence: $evidenceRootPath"
