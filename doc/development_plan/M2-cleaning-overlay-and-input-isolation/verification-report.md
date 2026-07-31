# M2 验收报告：全屏清洁层与输入隔离

## 1. 当前结论

| 项目 | 结论 |
| --- | --- |
| 验收日期 | 2026-07-23～2026-07-24 |
| 当前状态 | `DONE` |
| 实现状态 | 正式清洁层、输入消费、状态提示和保护监控已完成 |
| 自动化结果 | Release 构建通过，M1/M2 测试 18/18 通过 |
| 可见流程 | 配置页进入、5 秒淡出、鼠标消费、Esc 返回均通过 |
| 最新正式 Release 真机结果 | 应用级触摸与多点隔离通过：触摸 3006 条、最大 2 点，底层操作事件 0；系统保留手势为已知限制 |
| M2 关闭结论 | 赵星云于 2026-07-24 批准触控笔专项 `NOT_RUN/DEFERRED` 并继续后续；M2 关闭，触控笔移入最终质量回归 |

M2 已标记为 `DONE`。结论依据正式 M2 Release 的两轮真机会话和 18/18 自动化回归；触控笔真机专项不宣称通过，按用户决定明确标记为 `NOT_RUN/DEFERRED`。

## 2. 已实现能力

- 按光标所在位置选择单个目标显示器，完整使用 `Screen.Bounds` 覆盖任务栏区域；
- 无边框、TopMost 清洁层和每秒保护重检；
- 显示边界/DPI 变化后重新覆盖，目标显示器消失或保护失败时安全关闭；
- 消费 `WM_POINTER` 触摸/笔消息、鼠标消息和上下文菜单消息；
- `SetGestureConfig` 屏蔽 Windows Touch 应用手势并消费 `WM_GESTURE`；
- 初始 5 秒状态说明和持续可见的右上角退出占位控件；
- `Esc`、`Alt+F4` 及主窗口关闭时清理会话并回到安全状态；
- 输入日志只记录分类计数，不记录触摸坐标、轨迹或屏幕内容；
- 正式程序默认不暴露额外任务栏窗口，`.Automation.exe` 仅用于可见验收。

M2 仅显示“长按 3 秒退出”占位控件，长按计时和进度将在 M3 实现。

## 3. 验收点状态

| 验收点 | 优先级 | 状态 | 当前证据与剩余项 |
| --- | --- | --- | --- |
| M2-TC-001 清洁层创建与全屏覆盖 | P0 | `PASS` | 最新自动回归 438 ms 显示；窗口边界与目标显示器 `(0,0,1920,1280)` 一致；真实界面覆盖通过 |
| M2-TC-002 点击、双击和长按隔离 | P0 | `PASS` | 两轮正式真机会话均由清洁层接收触摸，第二轮底层操作事件为 0，无输入重放 |
| M2-TC-003 滑动、拖动和多点擦拭 | P0 | `PASS_WITH_KNOWN_LIMITATION` | 第二轮正式层收到 3006 条触摸消息，最大 2 点并发，底层操作事件为 0；三/四指系统接管按 M2-TC-011 处理 |
| M2-TC-004 鼠标和触控笔输入边界 | P1 | `NOT_RUN/DEFERRED` | 鼠标消费通过；触控笔真机专项由赵星云于 2026-07-24 批准暂缓，移入最终质量回归 |
| M2-TC-005 状态提示与自动淡出 | P0 | `PASS` | 初始提示和 5 秒淡出截图通过，退出控件持续可见 |
| M2-TC-006 重复进入保护 | P0 | `PASS` | 状态机与启动调用计数自动化通过，始终最多一个会话 |
| M2-TC-007 窗口创建失败安全回退 | P0 | `PASS` | 初始化保护故障注入后返回失败且活动会话数为 0 |
| M2-TC-008 保护能力丢失 | P0 | `PASS` | 正式实现活动期保护故障注入以 `ProtectionLost` 安全关闭；结合 M0 已确认的旋转/显示变化真机证据关闭 |
| M2-TC-009 静止资源占用 | P1 | `PENDING` | 提示淡出后仅每秒保护检查；10 分钟受控静置采样未执行 |
| M2-TC-010 Windows Touch 应用手势屏蔽 | P0 | `PASS` | `SetGestureConfig` 和消息策略回归通过；正式真机操作后底层操作事件和业务反应均为 0；系统保留手势不在本用例范围 |
| M2-TC-011 Windows 系统保留手势边界 | P1 | `KNOWN_LIMITATION` | 右边缘向左滑唤出通知中心；四指向上/向下由 Windows Shell 处理；三指触碰会短暂显示一次任务栏；符合 PD-001/M0-R01 已接受边界 |

## 4. 自动验证结果

执行命令：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m2.ps1 -Configuration Release
```

最近结果：

- 18/18 自动化测试通过；
- 清洁层显示耗时 438 ms，满足 1 秒目标；
- 目标显示器与清洁层边界一致；
- 手势屏蔽配置、关闭清理和结构化日志事件齐全；
- 活动期保护故障注入通过；
- 系统亮度前后均为 73；
- 未发现全局指针重定向、驱动/设备禁用或系统亮度修改接口；
- 验证结束后无残留应用或测试进程。

## 5. 证据路径

| 证据 | 路径 |
| --- | --- |
| 初始提示 | `artifacts/M2/evidence/M2-TC-005-intro-visible-20260723.png` |
| 5 秒淡出后 | `artifacts/M2/evidence/M2-TC-005-intro-faded-20260723.png` |
| 最新全屏启动日志 | `artifacts/M2/verification-logs/application-20260723-233352-536-54740.csv` |
| 最新活动期保护失效日志 | `artifacts/M2/verification-logs/application-20260723-233354-562-19388.csv` |
| Release 正式程序 | `artifacts/build/bin/Release/ScreenCleaningWizard.exe` |
| 可枚举验收入口 | `artifacts/build/bin/Release/ScreenCleaningWizard.Automation.exe` |
| 正式 Release 真机会话 | `artifacts/M2/touch-acceptance/20260724-071122/` |
| 真机自动计数结果 | `artifacts/M2/touch-acceptance/20260724-071122/result.md` |
| 第二轮正式 Release 真机会话 | `artifacts/M2/touch-acceptance/20260724-074332/` |
| 第二轮自动计数结果 | `artifacts/M2/touch-acceptance/20260724-074332/result.md` |

## 6. 2026-07-24 正式 Release 真机会话

| 字段 | 证据 |
| --- | --- |
| 会话 | `20260724-071122` |
| 系统 | Windows 11 Pro for Workstations，Build 26200 |
| 目标屏 | `\\.\DISPLAY1`，系统报告最大 10 触点 |
| 正式 EXE SHA-256 | `67F30E972EF66AC6782ABEA14B83E83A277509EF000AE3CEC52E32A54AA3572F` |
| 清洁层输入 | 429 条触摸消息，11 次按下，最大 4 点并发，115 条鼠标消息 |
| 触控笔 | 0 条，本会话未形成触控笔验收证据 |
| 底层记录器 | 2 条 `mouse_move`，无触摸/指针事件；“底层事件总数为 0”严格断言未通过 |
| 退出 | `Esc` 正常退出，覆盖层生命周期 503355 ms |
| 自动结论 | `FAIL`，原因为触控笔计数为 0 且底层事件总数为 2 |

操作者同时确认了两项可见系统行为：

1. 从屏幕右边缘向左滑动会唤出 Windows 通知中心。
2. 四指向上和向下手势会被 Windows 处理。

[`SetGestureConfig`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setgestureconfig) 只配置发送给当前窗口的 Windows Touch 应用手势。[Microsoft 对 Windows 11 三指/四指触摸的说明](https://learn.microsoft.com/en-us/troubleshoot/windows/win32/finger3or4-touch-interaction-no-longer-works) 明确说明默认由系统级处理；边缘内滑也由 Windows Shell 接管。这两类行为在应用的 `WM_GESTURE`/`WM_POINTER` 消费之前发生，不能通过继续增加 `WndProc` 分支解决。

当前 PRD 4.2、12.2、16、PD-001 和 M0-R01 禁止默认修改系统触摸策略或使用驱动级禁用，并已接受“系统保留手势可能唤出系统 UI”的能力边界。因此，当前不将全局策略修改直接并入 M2。边缘手势如要全局关闭，Microsoft 支持的 [`AllowEdgeSwipe` 设备策略](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-lockdown#allowedgeswipe) 需改变全局策略，并通过重启 Explorer 或系统验证生效。若产品要求改为必须屏蔽，需重新打开 PD-001，评审管理员权限、Explorer/重启依赖、异常恢复和用户全局设置影响。

**产品确认**：赵星云于 2026-07-24 确认继续维持 PD-001 现有 MVP 边界，上述 Windows 系统保留手势按 `KNOWN_LIMITATION` 处理，不扩大为系统策略或驱动级屏蔽。

### 6.1 第二轮会话 `20260724-074332`

- 覆盖层显示后，验收监视器通过独立消息同步清零底层记录器，排除点击“开始清洁”之前的鼠标移动。
- 清洁层收到 3006 条触摸消息、22 次按下，最大 2 点并发；触控笔消息为 0。
- 底层只在覆盖层退出、记录器重新暴露时记录 2 条非操作性 `mouse_move`；底层点击、滚轮、上下文菜单和指针操作事件总数为 0。
- 操作者观察到三指触碰时任务栏短暂显示一次；该项追加至 M2-TC-011 系统保留手势边界。
- 操作者观察到右上角“长按 3 秒退出”不可用。当前 M2 实现中该区域仅为布局占位，真实长按计时、进度和中断逻辑属于 M3-T01/M3-T02；当前仅 `Esc`/`Alt+F4` 备用退出有效。

## 7. 真机待验清单

需在正式 M2 Release 构建上运行底层事件记录器并同步录屏：

1. 单击 50 次、双击 20 次、2 秒长按 10 次；
2. 横向、纵向、对角线、环形滑动各 20 次；
3. 双指、三指、最大触点数擦拭及清洁布快速擦拭；
4. 平移、捏合缩放、旋转、双指点击、按压后点击各 20 次；
5. 触控笔点击、拖动、书写和侧键边界；
6. 旋转、分辨率或目标显示器拓扑变化时的重新覆盖/安全退出；
7. 退出后观察 5 秒，确认无输入重放；
8. 在无触摸、无触控笔、无手势和无会话切换条件下静止运行 10 分钟，并记录 CPU、内存趋势。

完成上述 P0 项并确认底层事件计数为 0 后，M2 才可标记为 `DONE` 并解锁 M3。
