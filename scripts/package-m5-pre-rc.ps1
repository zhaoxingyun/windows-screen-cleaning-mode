param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Release',
    [ValidateSet('x86', 'x64', 'ARM', 'ARM64')]
    [string]$Platform = 'x64',
    [switch]$SkipBuild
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
if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Configuration $Configuration -Platform $Platform
}

$applicationExecutable = Join-Path $root "artifacts\build\bin\$Platform\$Configuration\ScreenCleaningWizard.exe"
$applicationConfiguration = "$applicationExecutable.config"
foreach ($required in @($applicationExecutable, $applicationConfiguration)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required release file is missing: $required" }
}

$assemblyInfoPath = Join-Path $root 'src\ScreenCleaningWizard\Properties\AssemblyInfo.cs'
$assemblyInfo = Get-Content -Raw -LiteralPath $assemblyInfoPath
$versionMatch = [regex]::Match($assemblyInfo, 'AssemblyFileVersion\("([^"]+)"\)')
if (-not $versionMatch.Success) { throw 'AssemblyFileVersion could not be read.' }
$version = $versionMatch.Groups[1].Value

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5\pre-rc\$timestamp"
$packageName = "screen-cleaning-wizard-$version-pre-rc-$architectureLabel"
$stageDirectory = Join-Path $evidenceDirectory $packageName
New-Item -ItemType Directory -Force -Path $stageDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

Copy-Item -LiteralPath $applicationExecutable -Destination (Join-Path $stageDirectory 'ScreenCleaningWizard.exe') -Force
Copy-Item -LiteralPath $applicationConfiguration -Destination (Join-Path $stageDirectory 'ScreenCleaningWizard.exe.config') -Force

$readme = @"
屏幕清洁模式 $version PRE-RC
==============================

状态：NOT FOR RELEASE（不得作为正式发布版本分发）

运行条件：
- Windows 11 24H2（Build 26100）或更高版本，$Platform 目标架构。
- 首发完整认证目标为 Windows 11 25H2（Build 26200）。
- 系统需要 .NET Framework 4.8.1（Windows 11 24H2 内置组件）。

启动：双击 ScreenCleaningWizard.exe。
退出清洁模式：长按右上角退出区域 3 秒；也可使用 Esc 或 Alt+F4。

隐私：应用不上传遥测，不截屏，不修改触摸驱动或系统亮度；本地只保存配置、异常恢复标记和不含触摸坐标的结构化日志。

本包仍受以下发布阻断项限制：
1. 三类真实触屏设备的完整发布矩阵尚未执行。
2. 本机底层零误触和 10 次强杀恢复已通过；其余两台设备及 20 次强杀恢复尚未执行。
3. 外接显示器专项按当前计划暂缓，不能宣称通过。
4. 产品、开发、测试的正式发布评审尚未完成。

已知系统边界：Windows 保留手势可能短暂显示系统界面，包括右边缘信息栏、三指多任务界面和四指桌面切换；动作结束后清洁层恢复。普通触摸不得传递到底层业务应用。

本包是便携式预发布验证包，不是安装包，不写注册表、不注册服务、不安装驱动。删除本目录即可移除程序文件；用户配置和日志位于本地应用数据目录 ScreenCleaningWizard 下。
"@
$readme | Set-Content -LiteralPath (Join-Path $stageDirectory 'README-PRE-RC.txt') -Encoding UTF8

$files = Get-ChildItem -LiteralPath $stageDirectory -File | Sort-Object Name
$fileManifest = @($files | ForEach-Object {
    [ordered]@{
        name = $_.Name
        bytes = $_.Length
        sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }
})
$manifest = [ordered]@{
    product_name = '屏幕清洁模式'
    package_status = 'PRE-RC_NOT_FOR_RELEASE'
    version = $version
    configuration = $Configuration
    architecture_policy = "Windows 11 $Platform"
    created_at = (Get-Date).ToString('O')
    release_blockers = @(
        'three-device real-touch release matrix not run',
        'two additional devices still require zero-mistouch and 20 strong-kill recovery cycles',
        'external-display acceptance deferred',
        'formal release review not complete'
    )
    known_limitations = @(
        'Windows-reserved edge and three/four-finger gestures may temporarily show system UI before the cleaning overlay returns.'
    )
    manifest_hash_scope = 'runtime files and README; manifest itself is covered by the package SHA-256'
    files = $fileManifest
}
$manifestPath = Join-Path $stageDirectory 'release-manifest.json'
$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

$zipPath = Join-Path $evidenceDirectory "$packageName.zip"
Compress-Archive -LiteralPath $stageDirectory -DestinationPath $zipPath -CompressionLevel Optimal -Force
$zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
"$zipHash  $(Split-Path -Leaf $zipPath)" | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'SHA256SUMS.txt') -Encoding ASCII

$smokeDirectory = Join-Path $evidenceDirectory 'portable-smoke'
$smokeExtractDirectory = Join-Path $smokeDirectory 'package'
$smokeLogDirectory = Join-Path $smokeDirectory 'logs'
$smokeStateDirectory = Join-Path $smokeDirectory 'state'
Expand-Archive -LiteralPath $zipPath -DestinationPath $smokeExtractDirectory -Force
$smokeExecutable = Join-Path $smokeExtractDirectory "$packageName\ScreenCleaningWizard.exe"
$extractedHash = (Get-FileHash -LiteralPath $smokeExecutable -Algorithm SHA256).Hash
$sourceHash = (Get-FileHash -LiteralPath $applicationExecutable -Algorithm SHA256).Hash
if ($extractedHash -ne $sourceHash) { throw 'The executable hash changed after packaging and extraction.' }
$smokeStatus = 'SKIPPED_CROSS_ARCH'
$smokeLogPath = $null
if (Test-CanRunTarget $Platform) {
    $smokeProcess = Start-Process -FilePath $smokeExecutable -ArgumentList @(
        '--acceptance-auto-start-ms', '300',
        '--smoke-auto-close-ms', '1500',
        '--log-dir', $smokeLogDirectory,
        '--state-dir', $smokeStateDirectory
    ) -Wait -PassThru
    if ($smokeProcess.ExitCode -ne 0) { throw "Packaged executable smoke test failed with exit code $($smokeProcess.ExitCode)." }
    $smokeLog = Get-ChildItem -LiteralPath $smokeLogDirectory -Filter 'application-*.csv' | Select-Object -Last 1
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

$result = [ordered]@{
    result = 'PASS'
    package_status = 'PRE-RC_NOT_FOR_RELEASE'
    product_name_status = 'CONFIRMED_PD_010'
    version = $version
    configuration = $Configuration
    platform = $Platform
    package = $zipPath
    package_bytes = (Get-Item -LiteralPath $zipPath).Length
    package_sha256 = $zipHash
    extracted_executable_sha256_matches_source = $true
    packaged_executable_smoke = $smokeStatus
    packaged_executable_smoke_log = $smokeLogPath
    portable_package = $true
    installer_package = $false
    formal_release_ready = $false
    known_system_gesture_limitations = $true
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8

$markdown = @"
# M5 PRE-RC Package Result

| Field | Value |
| --- | --- |
| Result | PASS |
| Status | PRE-RC / NOT FOR RELEASE |
| Product name | 屏幕清洁模式 |
| Version | $version |
| Configuration | $Configuration |
| Package | $(Split-Path -Leaf $zipPath) |
| SHA-256 | $zipHash |
| Extracted executable hash | MATCH |
| Platform | $Platform |
| Packaged executable smoke | $smokeStatus |
| Installer | No; portable validation package |

The package is reproducible and checksummed, but it is not a formal release candidate. The three-device matrix and final release review remain blocking.
"@
$markdown | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.md') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8

Write-Output "M5 PRE-RC portable package: PASS (NOT FOR RELEASE, $Platform)"
Write-Output "Package: $zipPath"
Write-Output "SHA256: $zipHash"
Write-Output "Evidence: $evidenceDirectory"
