# 屏幕清洁模式

Windows 11 屏幕清洁模式应用。正式工程位于 `src/ScreenCleaningWizard`，M0 技术原型保留在 `prototype/m0`，两者互不混用。

## 环境

- Windows 11 24H2（Build 26100）或更高版本的 64 位系统；
- 目标进程架构：x86、x64、ARM（Arm32）、ARM64；
- .NET Framework 4.8.1；
- Visual Studio Build Tools 与 .NET Framework 4.8.1 targeting pack；若 targeting pack 缺失，脚本自动使用支持目标架构的 Roslyn C# 编译器回退构建。

当前构建脚本会自动查找：

```text
C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\MSBuild\Current\Bin\MSBuild.exe
```

## 构建和测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1 -Configuration Release -Platform x64
```

`-Platform` 可取 `x86`、`x64`、`ARM`、`ARM64`。一次构建会编译正式应用和独立测试工程，并校验两个 EXE 的 PE 机器类型；宿主能够执行该目标架构时运行全部 30 项自动化测试，否则明确记录为交叉编译通过、运行测试待目标设备执行。各架构产物分别位于 `artifacts/build/bin/<平台>/<配置>` 和 `artifacts/build/tests/<平台>/<配置>`。

执行完整四架构构建矩阵：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-platform-matrix.ps1 -Configuration Release
```

一次生成 x86、x64、ARM、ARM64 四个独立安装包：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\package-platform-installers.ps1 -Configuration Release
```

安装包默认输出到 `artifacts/packages/installers-<时间戳>`，同时生成 `installers-manifest.json` 和 `SHA256SUMS.txt`。可通过 `-OutputDirectory` 指定一个新的或空的输出目录。

Windows 11 on Arm 可模拟运行 x86 和 x64 版本；ARM64 版本用于原生运行。ARM 表示 Arm32 目标，是否可运行取决于具体 Windows on Arm 版本，必须在对应设备上单独验收。现有 `artifacts/M1`～`artifacts/M6` 中带 x64 名称的证据是历史 x64 发布证据，不代表其他架构已经完成真机认证。

## 启动

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run.ps1 -Configuration Release -Platform x64
```

应用启动后只显示配置页，不会自动进入清洁模式。点击“开始清洁”后，清洁层覆盖光标所在显示器；可长按右上角退出区域 3 秒，或按 `Esc`、`Alt+F4` 安全返回配置页。

配置页采用 Windows 11 风格，支持“跟随系统、明亮、暗黑”三种应用主题，默认跟随系统。主题只改变应用界面，不改变白/黑/灰清洁背景或 Windows 系统主题。执行 M5 主题自动化验证：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m5-theme.ps1 -Configuration Release
```

## M6 发布基线（历史脚本保留 M5 命名）

Windows 11 视觉与主题里程碑插入为 M5 后，原发布验收顺延为 M6。以下脚本和 `artifacts/M5` 路径为保证已有哈希、报告和自动化入口可追溯而不改名；其产物生成于主题改造之前，只能作为历史基线，不能直接作为 M6 正式候选。

构建当前用户安装器：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-m5-installer.ps1 -Configuration Release -Platform x64
```

执行首次安装、安装后启动、覆盖安装、配置保留与卸载验收：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-m5-install-lifecycle.ps1 -Configuration Release -SkipBuild
```

生成带版本号和 SHA-256 的 PRE-RC 安装器：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\package-m5-installer-pre-rc.ps1 -Configuration Release -Platform x64 -SkipBuild
```

当前安装器已使用正式产品身份；首版暂不签名的方案已确认。三设备矩阵和剩余发布门禁关闭前不得对外作为正式版本分发。

完成安装生命周期测试并重启 Windows 后，可执行只读复核：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m5-post-reboot.ps1
```

执行发布候选受控静置性能回归（默认 10 分钟，脚本保留历史名称）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-m5-performance.ps1 -Configuration Release -SkipBuild
```

测试期间不要触摸屏幕或使用触控笔、手势，也不要主动锁屏；脚本会阻止自动锁屏，并把输入消息和会话切换计数作为验收门禁。

在真实触屏设备上执行冻结候选的触摸与底层零事件验收（脚本保留历史名称）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\start-m5-device-touch-acceptance.ps1 -Configuration Release
```

该入口不会重新编译应用，会先校验当前 EXE 与最新 PRE-RC 清单哈希一致。进入清洁层后需完成至少 100 次点击、100 次滑动、连续 2 分钟多点擦拭，并使用右上角长按 3 秒退出；结果保存在 `artifacts/M5/device-touch-acceptance`。

## M1 冒烟验证

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m1.ps1 -Configuration Release
```

该命令验证构建、测试、配置页启动、自动关闭、结构化日志、系统亮度前后不变，以及未发生未经用户操作的清洁启动请求。

M1 验收状态和证据见 `doc/development_plan/M1-app-shell-and-configuration/verification-report.md`。M1 已完成；M1-TC-008 的 100%、150%、200% 显示缩放真机证据已批准转入最终质量优化。

## M2 冒烟验证

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m2.ps1 -Configuration Release
```

该命令验证正式清洁层的创建耗时、目标显示器完整边界、Windows Touch 手势屏蔽配置、关闭清理、系统亮度不变及禁止全局重定向/设备禁用策略。真实触摸、多点、手势和触控笔仍需按 M2 验收点在设备上执行。

M2 验收结果见 `doc/development_plan/M2-cleaning-overlay-and-input-isolation/verification-report.md`。

## 目录

- `src/ScreenCleaningWizard`：正式 WinForms 应用；
- `src/ScreenCleaningWizard.Setup`：无管理员权限的当前用户 PRE-RC 安装/卸载程序；
- `tests/ScreenCleaningWizard.Tests`：无外部测试包依赖的 M1 测试运行器；
- `prototype/m0`：M0 输入隔离技术原型；
- `doc/development_plan`：里程碑与验收点。

当前新增里程碑为 `doc/development_plan/M5-windows11-visual-and-theme`，原发布验收位于 `doc/development_plan/M6-release-acceptance`。
