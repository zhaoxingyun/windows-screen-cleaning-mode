# M0 Windows 技术原型

本原型用于验证以下 M0 假设：

- 无边框、DPI 感知、单目标显示器全屏置顶窗口；
- 清洁层作为触摸/鼠标/笔输入目标，消费 `WM_POINTER`，并屏蔽 Windows Touch 应用手势，不使用驱动级禁用；
- 右上角连续按住 3 秒退出，以及 `Esc` / `Alt+F4` 兜底退出；
- 底层输入事件记录器用于验证清洁期间事件计数为 0；
- 进程结束时窗口自然销毁，不留下触摸禁用状态；
- 本地 CSV 日志记录进入/退出耗时、窗口边界和输入计数。

该目录是技术原型，不是正式产品工程。配置页、安装包、签名、多屏正式支持和最终视觉不在 M0 范围。

## 环境

- Windows 11；
- .NET Framework 4.8/4.8.1 运行时；
- Windows 自带 `csc.exe`，默认路径：`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`；
- 不需要 NuGet、管理员权限或联网下载依赖。

## 构建

```powershell
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\build.ps1
```

构建产物：`prototype\m0\build\ScreenCleaningWizard.M0.exe`。

同时生成无参数记录器入口：`prototype\m0\build\ScreenCleaningWizard.M0.Recorder.exe`。它与主程序使用同一套代码，仅用于不支持传递命令行参数的 GUI 验证工具。

同时生成可枚举清洁层入口：`prototype\m0\build\ScreenCleaningWizard.M0.Automation.exe`。它只把 `ShowInTaskbar` 打开，便于 Windows GUI 自动验收工具定位窗口；输入处理、全屏、置顶和退出逻辑与主程序一致，不作为正式交付入口。

## 运行底层事件记录器

```powershell
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\run-recorder.ps1
```

记录器会全屏显示输入计数。按 `R` 清零，按 `Esc` 关闭。启动清洁层前先保持记录器运行。

## 运行清洁层

```powershell
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\run-overlay.ps1
```

默认使用“黑色 + 中亮度”，覆盖鼠标光标所在显示器。连续按住右上角退出区域 3 秒、按 `Esc` 或按 `Alt+F4` 均可退出。

可选参数：

```text
--mode overlay|recorder|self-test
--color black|white|gray
--brightness low|medium|high
--screen cursor|primary|0|1|...
--auto-close-ms 1500
--log-dir <目录>
```

示例：

```powershell
.\prototype\m0\build\ScreenCleaningWizard.M0.exe --mode overlay --color gray --brightness high --screen primary
```

## 自动检查

```powershell
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify.ps1
```

该脚本执行：重新构建、内置逻辑测试、记录器启动冒烟、清洁层自动关闭冒烟，并断言 Windows Touch 手势屏蔽配置成功。它不会生成真实触摸输入，因此不能替代 M0-TC-003、M0-TC-004、M0-TC-005、M0-TC-008 的真机验收。

其他验证入口：

```powershell
# 逐块显示器核对窗口边界
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify-display-bounds.ps1

# 强制结束进程并确认进程/窗口退出
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify-process-kill.ps1

# 解锁桌面后执行鼠标输入隔离验证
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify-mouse-isolation.ps1

# 30 轮进入/退出和 30 秒空闲资源采样；完整基线将 IdleSeconds 改为 600
powershell -ExecutionPolicy Bypass -File .\prototype\m0\scripts\measure-performance.ps1 -Rounds 30 -IdleSeconds 30 -ScreenIndex 0
```

## 日志

默认写入 `prototype\m0\build\logs`。每次运行生成独立 CSV，字段包括：

```text
utc_time,elapsed_ms,source,event_name,pointer_id,pointer_type,x,y,details
```

日志不记录屏幕内容、窗口标题、键盘文本或其他应用数据。

## 安全边界

- 原型不调用 `RegisterPointerInputTarget`，不做全局指针重定向；
- 原型不修改设备管理器、触摸驱动或系统显示亮度；
- Windows 安全桌面、系统保留组合键和部分系统级边缘手势不在普通应用控制范围；
- `--auto-close-ms` 只用于自动冒烟验证，正式清洁交互不得依赖自动退出。
