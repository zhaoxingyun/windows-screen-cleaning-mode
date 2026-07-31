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
if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build-m5-installer.ps1') -Configuration $Configuration -Platform $Platform
}

$builtInstaller = Join-Path $root "artifacts\build\installer\$Platform\$Configuration\ScreenCleaningWizard.Setup.exe"
$builtApplication = Join-Path $root "artifacts\build\bin\$Platform\$Configuration\ScreenCleaningWizard.exe"
foreach ($required in @($builtInstaller, $builtApplication)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required PRE-RC artifact is missing: $required" }
}

$version = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($builtInstaller).FileVersion
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$evidenceDirectory = Join-Path $root "artifacts\M5\installer-pre-rc\$timestamp"
New-Item -ItemType Directory -Force -Path $evidenceDirectory | Out-Null
Set-Content -LiteralPath (Join-Path (Split-Path -Parent $evidenceDirectory) 'active-session.txt') -Value $evidenceDirectory -Encoding UTF8

$installerName = "screen-cleaning-wizard-$version-pre-rc-$architectureLabel-setup.exe"
$installerPath = Join-Path $evidenceDirectory $installerName
Copy-Item -LiteralPath $builtInstaller -Destination $installerPath -Force
$installerHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash
"$installerHash  $installerName" | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'SHA256SUMS.txt') -Encoding ASCII
$lifecycleEvidence = $null
$lifecyclePointer = Join-Path $root 'artifacts\M5\install-lifecycle\active-session.txt'
if (Test-Path -LiteralPath $lifecyclePointer -PathType Leaf) {
    $lifecyclePath = (Get-Content -LiteralPath $lifecyclePointer -Raw).Trim()
    if ($lifecyclePath.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
        $lifecycleEvidence = $lifecyclePath.Substring($root.Length).TrimStart('\').Replace('\', '/')
    }
}

$readme = @"
屏幕清洁模式 $version PRE-RC 安装器
====================================

状态：NOT FOR RELEASE

双击安装到当前 Windows 用户；不请求管理员权限，不安装驱动或服务。
安装位置：%LOCALAPPDATA%\Programs\ScreenCleaningWizard
卸载入口：Windows 设置 > 应用 > 已安装的应用 > 屏幕清洁模式

当前限制：
- PD-010 已确认正式中文名“屏幕清洁模式”及随包图标。
- 首版暂不进行代码签名，已由产品确认。
- 三类真实触屏设备发布矩阵未完成。
- 本机底层零误触和 10 次强杀恢复已通过；其余两台设备、20 次强杀恢复和正式发布评审尚未完成。
- 外接显示器专项按当前计划暂缓，不能宣称通过。
- Windows 保留手势可能短暂显示信息栏、多任务界面或桌面，动作结束后清洁层恢复。

SHA-256：$installerHash
"@
$readme | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'README-PRE-RC.txt') -Encoding UTF8

$result = [ordered]@{
    result = 'PASS'
    status = 'PRE_RC_NOT_FOR_RELEASE'
    version = $version
    platform = $Platform
    installer = $installerPath
    installer_bytes = (Get-Item -LiteralPath $installerPath).Length
    installer_sha256 = $installerHash
    embedded_application_sha256 = (Get-FileHash -LiteralPath $builtApplication -Algorithm SHA256).Hash
    install_scope = 'per-user'
    administrator_required = $false
    signed = $false
    lifecycle_evidence = $lifecycleEvidence
    known_system_gesture_limitations = $true
}
$result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $evidenceDirectory 'result.json') -Encoding UTF8
Set-Content -LiteralPath (Join-Path $evidenceDirectory 'complete.txt') -Value (Get-Date).ToString('O') -Encoding UTF8

Write-Output "M5 installer PRE-RC package: PASS (NOT FOR RELEASE, $Platform)"
Write-Output "Installer: $installerPath"
Write-Output "SHA256: $installerHash"
Write-Output "Evidence: $evidenceDirectory"
