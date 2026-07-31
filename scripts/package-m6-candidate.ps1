param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateSet('x86', 'x64', 'ARM', 'ARM64')]
    [string]$Platform = 'x64',
    [string]$CandidateLabel = 'rc1'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$Platform = @{ x86 = 'x86'; x64 = 'x64'; arm = 'ARM'; arm64 = 'ARM64' }[$Platform.ToLowerInvariant()]
$architectureLabel = $Platform.ToLowerInvariant()
function Test-CanRunTarget([string]$Architecture) {
    $nativeArchitecture = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($nativeArchitecture)) { $nativeArchitecture = $env:PROCESSOR_ARCHITECTURE }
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
if ($CandidateLabel -notmatch '^[a-z0-9][a-z0-9.-]*$') {
    throw 'CandidateLabel may contain only lowercase letters, numbers, periods, and hyphens.'
}

& (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration -Platform $Platform
& (Join-Path $PSScriptRoot 'build-m5-installer.ps1') -Configuration $Configuration -Platform $Platform -SkipApplicationBuild

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Platform\$Configuration\ScreenCleaningWizard.exe"
$applicationConfiguration = "$applicationExecutable.config"
$installerExecutable = Join-Path $root "artifacts\build\installer\$Platform\$Configuration\ScreenCleaningWizard.Setup.exe"
foreach ($required in @($applicationExecutable, $applicationConfiguration, $installerExecutable)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required candidate file is missing: $required"
    }
}

$version = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($applicationExecutable).FileVersion
$candidateId = "$version-$CandidateLabel"
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M6\candidates\$timestamp"
$packageName = "screen-cleaning-mode-$candidateId-$architectureLabel"
$stageDirectory = Join-Path $evidenceDirectory $packageName
$portableSmokeDirectory = Join-Path $evidenceDirectory 'portable-smoke'
New-Item -ItemType Directory -Force -Path $stageDirectory, $portableSmokeDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

Copy-Item -LiteralPath $applicationExecutable -Destination (Join-Path $stageDirectory 'ScreenCleaningWizard.exe') -Force
Copy-Item -LiteralPath $applicationConfiguration -Destination (Join-Path $stageDirectory 'ScreenCleaningWizard.exe.config') -Force

$readme = @"
屏幕清洁模式 $candidateId
==========================

状态：RC CANDIDATE / NOT APPROVED FOR RELEASE

本候选包含 Windows 11 风格配置页，以及“跟随系统、明亮、暗黑”三态主题。

运行条件：
- Windows 11 24H2（Build 26100）或更高版本，$Platform 目标架构。
- .NET Framework 4.8.1。

启动：双击 ScreenCleaningWizard.exe。
退出清洁模式：长按右上角退出区域 3 秒；也可使用 Esc 或 Alt+F4。

隐私与权限：应用不上传遥测、不截屏、不修改系统主题、系统亮度、触摸驱动或输入设置；不安装驱动或服务。

发布阻断项：
1. 三类真实触屏设备完整发布矩阵尚未全部完成。
2. 100%、150%、200% 正式主题截图矩阵尚未完成。
3. 外接显示器断开/重连专项和最终发布评审尚未完成。
4. Windows 保留手势可能短暂显示系统界面，动作结束后清洁层恢复。

首版候选按确认方案暂不签名。本文件夹为便携包，删除文件夹即可移除程序；用户配置和日志位于本地应用数据目录 ScreenCleaningWizard。
"@
$readme | Set-Content -LiteralPath (Join-Path $stageDirectory 'README-RC-CANDIDATE.txt') -Encoding UTF8

$runtimeFiles = Get-ChildItem -LiteralPath $stageDirectory -File | Sort-Object Name
$runtimeManifest = @($runtimeFiles | ForEach-Object {
    [ordered]@{
        name = $_.Name
        bytes = $_.Length
        sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }
})
$releaseManifest = [ordered]@{
    product_name = '屏幕清洁模式'
    package_status = 'RC_CANDIDATE_NOT_APPROVED'
    candidate_id = $candidateId
    version = $version
    configuration = $Configuration
    architecture_policy = "Windows 11 $Platform"
    created_at = (Get-Date).ToString('O')
    application_themes = @('System', 'Light', 'Dark')
    signed = $false
    release_blockers = @(
        'three-device real-touch release matrix not complete',
        '100/150/200-percent formal theme screenshot matrix not complete',
        'external-display disconnect and reconnect acceptance not complete',
        'formal release review not complete'
    )
    known_limitations = @(
        'Windows-reserved edge and three/four-finger gestures may temporarily show system UI before the cleaning overlay returns.'
    )
    files = $runtimeManifest
}
$releaseManifestPath = Join-Path $stageDirectory 'release-manifest.json'
$releaseManifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $releaseManifestPath -Encoding UTF8

$zipPath = Join-Path $evidenceDirectory "$packageName.zip"
Compress-Archive -LiteralPath $stageDirectory -DestinationPath $zipPath -CompressionLevel Optimal -Force
$zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
$installerName = "screen-cleaning-mode-$candidateId-$architectureLabel-setup.exe"
$installerPath = Join-Path $evidenceDirectory $installerName
Copy-Item -LiteralPath $installerExecutable -Destination $installerPath -Force
$installerHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash

$extractDirectory = Join-Path $portableSmokeDirectory 'package'
$smokeLogDirectory = Join-Path $portableSmokeDirectory 'logs'
$smokeStateDirectory = Join-Path $portableSmokeDirectory 'state'
Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDirectory -Force
$smokeExecutable = Join-Path $extractDirectory "$packageName\ScreenCleaningWizard.exe"
$sourceHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
$extractedHash = (Get-FileHash -LiteralPath $smokeExecutable -Algorithm SHA256).Hash
if ($extractedHash -ne $sourceHash) {
    throw 'The executable hash changed after packaging and extraction.'
}

$smokeStatus = 'SKIPPED_CROSS_ARCH'
$smokeLogPath = $null
if (Test-CanRunTarget $Platform) {
    $smokeProcess = Start-Process -FilePath $smokeExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '300',
        '--acceptance-max-touch-points', '10',
        '--smoke-auto-close-ms', '1800',
        '--log-dir', $smokeLogDirectory,
        '--state-dir', $smokeStateDirectory
    ) -Wait -PassThru
    if ($smokeProcess.ExitCode -ne 0) {
        throw "Packaged executable smoke test failed with exit code $($smokeProcess.ExitCode)."
    }
    $smokeLog = Get-ChildItem -LiteralPath $smokeLogDirectory -Filter 'application-*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1
    $smokeRecords = @(Import-Csv -LiteralPath $smokeLog.FullName)
    foreach ($requiredEvent in @('window_shown', 'window_closed', 'cleaning_marker_cleared', 'app_closed')) {
        if (@($smokeRecords | Where-Object { $_.event_name -eq $requiredEvent }).Count -ne 1) {
            throw "Packaged executable smoke test did not record exactly one $requiredEvent event."
        }
    }
    if (@($smokeRecords | Where-Object { $_.event_name -in @('protection_failed', 'start_failed', 'cleaning_marker_clear_failed') }).Count -ne 0) {
        throw 'Packaged executable smoke test recorded a failure event.'
    }
    $smokeStatus = 'PASS'
    $smokeLogPath = $smokeLog.FullName
}

$candidateManifest = [ordered]@{
    result = 'PASS'
    package_status = 'RC_CANDIDATE_NOT_APPROVED'
    candidate_id = $candidateId
    product_name = '屏幕清洁模式'
    version = $version
    configuration = $Configuration
    platform = $Platform
    created_at = (Get-Date).ToString('O')
    application_executable = $applicationExecutable
    files = @(
        [ordered]@{
            name = 'ScreenCleaningWizard.exe'
            bytes = (Get-Item -LiteralPath $applicationExecutable).Length
            sha256 = $sourceHash
        },
        [ordered]@{
            name = 'ScreenCleaningWizard.exe.config'
            bytes = (Get-Item -LiteralPath $applicationConfiguration).Length
            sha256 = (Get-FileHash -LiteralPath $applicationConfiguration -Algorithm SHA256).Hash
        }
    )
    portable_package = $zipPath
    portable_package_sha256 = $zipHash
    installer = $installerPath
    installer_sha256 = $installerHash
    signed = $false
    extracted_executable_sha256_matches_source = $true
    packaged_executable_smoke = $smokeStatus
    packaged_executable_smoke_log = $smokeLogPath
    formal_release_ready = $false
}
$candidateManifestPath = Join-Path $evidenceDirectory 'candidate-manifest.json'
$candidateManifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $candidateManifestPath -Encoding UTF8
Copy-Item -LiteralPath $releaseManifestPath -Destination (Join-Path $evidenceDirectory 'release-manifest.json') -Force

@(
    "$zipHash  $(Split-Path -Leaf $zipPath)",
    "$installerHash  $(Split-Path -Leaf $installerPath)"
) | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'SHA256SUMS.txt') -Encoding ASCII

$markdown = @"
# M6 candidate freeze result

| Field | Value |
| --- | --- |
| Result | PASS |
| Status | RC_CANDIDATE_NOT_APPROVED |
| Candidate | $candidateId |
| Product | 屏幕清洁模式 |
| Configuration | $Configuration |
| Platform | $Platform |
| Application SHA-256 | $sourceHash |
| Portable package | $(Split-Path -Leaf $zipPath) |
| Portable SHA-256 | $zipHash |
| Installer | $installerName |
| Installer SHA-256 | $installerHash |
| Portable smoke | $smokeStatus |
| Signed | No, by approved scope |

This candidate is frozen for M6 validation. It is not approved for public release until all M6 gates are closed.
"@
$markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8

Write-Output "M6 candidate freeze: PASS (NOT APPROVED FOR RELEASE, $Platform)"
Write-Output "Candidate: $candidateId"
Write-Output "Application SHA256: $sourceHash"
Write-Output "Portable SHA256: $zipHash"
Write-Output "Installer SHA256: $installerHash"
Write-Output "Manifest: $candidateManifestPath"
Write-Output "Evidence: $evidenceDirectory"
