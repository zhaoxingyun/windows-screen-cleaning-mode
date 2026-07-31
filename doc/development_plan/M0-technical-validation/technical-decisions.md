# M0 产品决策记录

## 1. 状态说明

PD-001、PD-002、PD-003、PD-005、PD-009 已由赵星云于 2026-07-23 确认。真实触屏、手势、异常恢复、DPI、旋转和触控笔验收也已于同日确认通过，M0 已标记为 `DONE`。

## 2. 决策表

| 决策编号 | 最终结论 | 状态 | 原型落实 | 后续约束 |
| --- | --- | --- | --- | --- |
| PD-001 | 使用全屏置顶清洁层成为输入目标并消费事件；不禁用驱动、不做全局重定向 | `CONFIRMED` | 处理 `WM_POINTER`、Windows Touch 手势与鼠标消息；进程退出后窗口自然销毁 | 接受普通桌面应用无法覆盖安全桌面及部分系统保留手势的边界 |
| PD-002 | 背景亮度仅代表应用背景视觉明暗，不修改显示器背光 | `CONFIRMED` | 白/黑/灰各提供低、中、高三档 RGB 映射 | 正式视觉值可在 M1/M4 校准，但不得改成系统背光控制 |
| PD-003 | 右上角连续按住 3 秒退出；中断清零；`Esc` 和 `Alt+F4` 兜底 | `CONFIRMED` | 已实现计时器、进度、中断与键盘退出 | 后续视觉调整不得改变位置、3 秒时长和备用退出契约 |
| PD-005 | MVP 仅保护一个目标显示器；默认选择光标所在屏幕，也支持显式主屏/索引参数 | `CONFIRMED` | 清洁层记录并保持目标设备名；显示变化时重新应用边界 | 不得宣称同时保护多块触摸屏；扩展多屏需另立需求 |
| PD-009 | 技术最低 Windows 11 24H2（Build 26100）的 64 位系统；提供 x86、x64、ARM（Arm32）、ARM64 目标；首发完整认证 Windows 11 25H2（Build 26200）；仅支持仍处于 Microsoft 服务期内的版本类型 | `CONFIRMED` | 正式工程目标为 .NET Framework 4.8.1；四架构独立产物必须通过 PE 校验，运行验收按宿主能力分别执行 | 既有 x64 证据不得替代 ARM/ARM64 真机测试；ARM（Arm32）可用性取决于具体 Windows on Arm 版本 |

## 3. 结论依据

### 3.1 输入隔离

- Microsoft 文档说明，指针接触客户区时会向目标窗口发送 `WM_POINTERDOWN/UPDATE/UP`，接触期间该指针被隐式捕获。因此全屏窗口可自然接收落在其区域内的普通触摸输入：[WM_POINTERDOWN](https://learn.microsoft.com/en-us/windows/win32/inputmsg/wm-pointerdown)、[Pointer messages](https://learn.microsoft.com/en-us/windows/win32/inputmsg/messages)。
- `RegisterPointerInputTarget` 会把指定类型的全部指针输入全局重定向到目标窗口，并要求 UIAccess 权限。这超出普通用户权限和 MVP 风险边界，因此明确不使用：[RegisterPointerInputTarget](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registerpointerinputtarget)。
- 原型只创建普通用户权限窗口，应用清单为 `asInvoker`、`uiAccess=false`。

### 3.2 DPI

- 指针坐标可能受 DPI 虚拟化影响，桌面应用必须显式声明 DPI 感知。
- 原型通过 manifest 和 WinForms 配置声明 `PerMonitorV2`，在显示变化和 `WM_DPICHANGED` 时重新计算目标边界。依据：[Windows DPI awareness](https://learn.microsoft.com/en-us/windows/win32/hidpi/setting-the-default-dpi-awareness-for-a-process)、[Windows Forms high DPI support](https://learn.microsoft.com/en-us/dotnet/desktop/winforms/high-dpi-support-in-windows-forms)。

### 3.3 Windows 版本

- 当前验证机 OS Build 26200，对应 Windows 11 25H2。
- 截至 2026-07-23，Microsoft 列出的 Windows 11 25H2 Home/Pro 服务截止时间为 2027-10-12；24H2 Home/Pro 将于 2026-10-13 结束服务。为了避免首版发布即接近系统生命周期末期，暂建议以 25H2 为最低版本：[Windows 11 release information](https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information)、[Windows 11 Home and Pro lifecycle](https://learn.microsoft.com/en-gb/lifecycle/products/windows-11-home-and-pro)。

## 4. 产品确认记录

| 决策编号 | 最终结论 | 确认人 | 确认日期 | 受影响文档/实现 |
| --- | --- | --- | --- | --- |
| PD-001 | 全屏清洁层拦截，不禁用驱动或做全局重定向 | 赵星云 | 2026-07-23 | PRD、M0、M2、M3、M6 |
| PD-002 | 仅调整应用背景视觉明暗，不修改系统背光 | 赵星云 | 2026-07-23 | PRD、M1、M4、M5、M6 |
| PD-003 | 右上角长按 3 秒退出，保留 `Esc` 和 `Alt+F4` | 赵星云 | 2026-07-23 | PRD、M3、M6 |
| PD-005 | MVP 仅保护光标所在的单个目标显示器 | 赵星云 | 2026-07-23 | PRD、M2、M4、M6 |
| PD-009 | 技术最低 24H2 64 位系统；x86、x64、ARM、ARM64 四目标；首发认证 25H2，仅支持仍在服务期内的版本类型 | 赵星云 | 2026-07-31 | PRD、M0、M1、M6、构建与发布脚本 |
| PD-011 | 使用 Windows 11 设计语言，支持跟随系统、明亮、暗黑主题，默认跟随系统 | 用户确认 | 2026-07-26 | PRD、M5、M6 |

2026-07-24 正式 M2 Release 真机复现右边缘内滑和四指上下系统手势后，赵星云再次确认 PD-001 保持不变：MVP 不修改 Windows 全局触摸策略，不使用驱动级禁用；Windows 系统保留手势作为已知限制记录，不阻塞应用级输入隔离验收。

2026-07-26 最终冻结候选再次复现右边缘信息栏、三指多任务界面和四指桌面切换；动作结束后清洁层恢复，底层业务操作事件为 0。赵星云确认不调整系统权限，继续维持 PD-001，并确认当前实现已满足基本功能要求。
