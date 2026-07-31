# M0 验证报告

## 1. 报告信息

| 字段 | 内容 |
| --- | --- |
| 日期 | 2026-07-23 |
| 里程碑状态 | `DONE` |
| 原型位置 | `prototype/m0` |
| 自动验证结论 | 构建、逻辑测试、窗口启动/关闭、鼠标输入隔离、Windows Touch 手势屏蔽配置、双屏边界、日志和强杀进程检查通过 |
| 真机交互结论 | `PASS`：赵星云于 2026-07-23 确认真实触摸、手势、强杀恢复、DPI、旋转及触控笔验收完成 |

## 2. 验证环境

| 项目 | 当前值 |
| --- | --- |
| 操作系统 | Microsoft Windows 11 专业工作站版 |
| OS 版本 | 10.0.26200（Windows 11 25H2） |
| 架构 | 64 位 |
| .NET Framework | 4.8.1，Release 533509 |
| C# 编译器 | 4.8.9221 |
| `dotnet` SDK | 未安装 |
| JDK | JDK 17.0.12 可用，未用于本原型 |
| 显示器 | 2 块；DISPLAY1：2560×1440，坐标 `(0,-1440)`；DISPLAY2 主屏：2560×1440，坐标 `(0,0)` |
| 触摸设备 | Surface Touch Screen Device，状态 OK |
| 触控笔设备 | Surface Touch Pen Device，状态 OK |
| 桌面状态 | 已解锁，可执行真实可见窗口交互；锁屏曾阻塞合成输入，现已解除 |

## 3. 已实现交付物

- 清洁层：无边框、TopMost、目标显示器全屏、自绘提示、3 秒长按退出、`Esc`/`Alt+F4` 退出；
- 原生输入：处理并消费 `WM_POINTER` 系列消息和普通鼠标事件，通过 `SetGestureConfig` 屏蔽 Windows Touch 应用手势并消费 `WM_GESTURE`；
- 显示适配：PerMonitorV2、目标设备名绑定、显示/DPI 变化时重算边界；
- 记录器：底层鼠标/触摸/笔事件分类计数，支持 `R` 清零和 `S` 写快照；
- 日志：每次运行生成独立 CSV，不记录屏幕内容、窗口标题或键盘文本；
- 脚本：构建、自测、启动冒烟、强杀检查、输入隔离、双屏边界和性能采样入口；
- 自动化可见入口：`ScreenCleaningWizard.M0.Automation.exe` 复用正式清洁层逻辑，只额外允许测试工具发现窗口，不用于产品发布。

## 4. 自动验证结果

### 4.1 构建与逻辑测试

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\prototype\m0\scripts\build.ps1
```

结果：`PASS`。

- 生成 `ScreenCleaningWizard.M0.exe` 和无参数记录器入口 `ScreenCleaningWizard.M0.Recorder.exe`；
- 7 组内置测试通过：长按完成、长按取消/触点所有权、参数解析、入口文件名默认模式、9 种临时主题映射、手势屏蔽消息策略、日志路径；
- 构建产物约 34 KB，不依赖 NuGet。

### 4.2 窗口启动与自动关闭冒烟

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify.ps1
```

结果：`PASS`。

- 记录器启动并自动关闭；
- 清洁层在主屏创建、应用 `(0,0,2560,1440)` 边界并自动关闭；
- 日志包含 `window_shown` 和 `window_closed`。

### 4.3 强制结束进程

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify-process-kill.ps1
```

结果：`PASS`。

- 等待清洁层写入 `window_shown` 后，按精确 PID 强制结束进程；
- 进程在 5 秒内消失，没有原型窗口/进程残留；
- 证据日志：`prototype/m0/build/logs/overlay-20260723-045024-212-48408.csv`；
- 自动脚本证明进程和窗口生命周期；赵星云另于 2026-07-23 确认强杀后的真实触摸恢复验收通过，见[真机验收确认记录](manual-acceptance-record.md)。

### 4.4 可见窗口鼠标输入隔离

结果：鼠标路径和真实触摸路径均为 `PASS`。

- 桌面解锁后启动记录器并按 `R` 清零，再启动自动化可见清洁层；
- 对清洁层中心执行 10 次单击和 1 次拖动，清洁层日志记录 `mouse_down=11`、`mouse_up=11`；
- 同一期间记录器的 `mouse_down`、`mouse_up`、`click`、`pointer_down` 均为 0，仅记录自动化工具移动光标产生的 `mouse_move=9`；
- 按 `Esc` 后清洁层消失，记录器未出现延迟点击或按下/抬起事件；
- 另一次启动后按 `Alt+F4`，窗口正常关闭；
- 清洁层证据：`prototype/m0/build/logs/overlay-20260723-062103-180-8332.csv`；
- 记录器证据：`prototype/m0/build/logs/recorder-20260723-062039-227-43476.csv`；
- `Alt+F4` 证据：`prototype/m0/build/logs/overlay-20260723-062214-406-36260.csv`。

自动化部分证明普通鼠标事件被清洁层窗口接收且未穿透；真实触摸、多点触摸、清洁布和触控笔另由赵星云于 2026-07-23 完成真机验收。

### 4.5 双屏边界

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\prototype\m0\scripts\verify-display-bounds.ps1
```

结果：`PASS`（2/2）。

- DISPLAY1：期望和实际均为 `(0,-1440,2560,1440)`；
- DISPLAY2 主屏：期望和实际均为 `(0,0,2560,1440)`；
- 证据日志：`overlay-20260723-062416-170-7060.csv`、`overlay-20260723-062417-276-37372.csv`。

### 4.6 性能基线

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\prototype\m0\scripts\measure-performance.ps1 -Rounds 30 -IdleSeconds 600 -ScreenIndex 0
```

结果：`PASS`。

| 指标 | 结果 | M0 判断 |
| --- | ---: | --- |
| 30 次进入平均 / P95 / 最大 | 453.63 / 502 / 505 ms | 平均低于 500 ms 目标，最大值低于 1 s 上限 |
| 30 次退出平均 / P95 / 最大 | 7.57 / 16 / 16 ms | 低于 300 ms 目标 |
| 600 秒空闲 CPU 平均 / 最大 | 1.051% / 1.719% | 平均低于 2% |
| 工作集起始 / 结束 / 最大 | 37.574 / 43.777 / 59.137 MB | 存在 GC 波动，未见持续增长 |
| 私有内存起始 / 结束 / 最大 | 24.516 / 31.352 / 45.449 MB | 存在 GC 波动，未见持续增长 |
| 句柄数起始 / 结束 / 最大 | 325 / 322 / 329 | 未见句柄泄漏趋势 |

原始数据：

- 30 次生命周期：`prototype/m0/build/performance/rounds-20260723-062658.csv`；
- 600 秒有效空闲样本：`prototype/m0/build/performance/idle-20260723-063908.csv`。

首次长采样在第 593 秒触发了测试用自动关闭，暴露脚本把进程退出后的缺失值记录为 0 的竞争问题。脚本已改为给应用自动关闭保留 15 秒余量，并在每次采样前断言进程仍存活；修正后重新取得 600/600 条有效样本。首次有歧义的数据不用于验收结论。

### 4.7 真机人工验收

结果：`PASS`。

- 验收人：赵星云；
- 验收日期：2026-07-23；
- 覆盖真实触摸、多点与清洁擦拭、Windows Touch 手势、强杀恢复、DPI、横竖屏旋转、触控笔和系统边界验证；
- 书面签署见[真机验收确认记录](manual-acceptance-record.md)；
- 本次未单独归档录屏、截图和底层计数导出，M2/M6 必须重新生成发布级原始证据。

## 5. 验收点状态

| 测试编号 | 当前状态 | 结论与下一步 |
| --- | --- | --- |
| M0-TC-001 | `PASS` | PD-001/002/003/005/009 已由赵星云于 2026-07-23 书面确认 |
| M0-TC-002 | `PASS` | C#/.NET Framework WinForms 原型可构建，支持全屏、指针入口和 Esc 关闭；见 ADR-001 |
| M0-TC-003 | `PASS` | 真实手指、多点和清洁擦拭输入隔离已由赵星云确认通过 |
| M0-TC-004 | `PASS` | 自动强杀生命周期和真机触摸恢复均已通过 |
| M0-TC-005 | `PASS` | 双屏边界、DPI 缩放和横竖屏旋转验收通过 |
| M0-TC-006 | `PASS` | 触控笔、边缘手势和设备能力边界验收通过 |
| M0-TC-007 | `PASS` | 30 次进入/退出和 600 秒资源采样通过；原始 CSV 已保留 |
| M0-TC-008 | `PASS` | 手势屏蔽配置、消息策略和平移/缩放/旋转等真机手势验收通过 |

## 6. M0 完成结论

M0-TC-001～M0-TC-008 均为 `PASS`。产品决策、技术栈、原型、自动化验证、性能基线和真机验收已完成，M0 于 2026-07-23 标记为 `DONE`，M1 可以开始。

真机验收的原始录屏、截图和底层计数导出未在本次签署中单独归档；该证据完整性要求必须在 M2/M6 正式回归中继续执行，不能用本次 M0 签署替代发布门禁。
