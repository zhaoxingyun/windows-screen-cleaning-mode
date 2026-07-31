# M0 风险与能力边界

| 风险编号 | 风险 | 等级 | 当前证据 | 缓解措施 | 状态 |
| --- | --- | --- | --- | --- | --- |
| M0-R01 | 普通置顶窗口无法覆盖 Windows 安全桌面或保证屏蔽全部系统级边缘手势 | 高 | 2026-07-24 在正式 M2 Release 上复现：右边缘内滑唤出通知中心，四指上下滑由 Windows Shell 处理，三指触碰会短暂显示一次任务栏；普通 Windows Touch 应用手势仍由清洁层消费 | 已接受产品边界；公共终端另评估 kiosk/系统策略；若改为必须屏蔽，重新打开 PD-001 评审 | `ACCEPTED_REPRODUCED` |
| M0-R02 | 使用全局指针重定向需要 UIAccess，权限和锁死风险高 | 高 | `RegisterPointerInputTarget` 官方文档 | 明确禁止该 API；保持 `asInvoker`、`uiAccess=false` | `MITIGATED` |
| M0-R03 | 指针坐标受 DPI 虚拟化影响，可能导致退出热区错位 | 高 | PerMonitorV2、屏幕坐标转换和 DPI 真机验收已通过 | 在 M4/M5/M6 继续覆盖目标缩放组合 | `MITIGATED_IN_M0` |
| M0-R04 | 双显示器、负坐标和显示器拓扑变化可能导致覆盖错误或露底 | 高 | 双屏正/负坐标、旋转和显示适配验收通过；PD-005 已确认 MVP 仅保护单个目标屏幕 | 绑定目标 DeviceName；变化时重新计算；不得宣称同时保护多屏 | `MITIGATED_IN_M0` |
| M0-R05 | 普通应用 TopMost 可能被其他 TopMost 窗口覆盖 | 高 | 原型仅能周期性执行 `SetWindowPos(HWND_TOPMOST)` | 运行中检测并恢复；无法恢复则安全退出；真机验证冲突窗口 | `OPEN` |
| M0-R06 | 清洁布在退出控件停留满 3 秒仍可能误退出 | 中 | 产品交互固有限制；清洁擦拭真机验收已通过 | 保留长按中断清零、进度反馈和边角布局；M3/M6 回归 | `ACCEPTED` |
| M0-R07 | .NET Framework 方案长期维护能力弱于现代 .NET | 中 | 当前环境无 dotnet SDK，但 Framework 4.8.1 可用 | M1 前复审 ADR；M0 代码隔离在 prototype 目录 | `ACCEPTED_FOR_M0` |
| M0-R08 | 锁屏桌面无法执行合成输入和可见窗口交互验收 | 中 | 桌面已解锁；实际可见窗口完成 10 次单击、1 次拖动、Esc 和 Alt+F4 验证 | 保留锁屏检测；锁屏时报告 `BLOCKED`，解锁后再执行用例 | `MITIGATED` |
| M0-R09 | 鼠标成功不代表触摸、多点和触控笔成功 | 高 | 真实触摸、多点、手势和触控笔验收已由赵星云确认通过 | M2/M6 继续保留真机证据，禁止用 Mock 或鼠标替代 | `MITIGATED_IN_M0` |
| M0-R10 | 自动关闭参数可能掩盖真实退出问题 | 中 | `--auto-close-ms` 仅用于冒烟 | 正式测试分别执行长按、Esc、Alt+F4 和强杀；产品构建不暴露自动关闭 | `MITIGATED_IN_M0` |

## 禁止性技术约束

后续开发不得在未重新进行产品与安全评审的情况下：

- 调用 `RegisterPointerInputTarget` 做全局触摸/笔重定向；
- 通过设备管理器、PowerShell、devcon 或驱动停用触摸设备；
- 修改系统显示亮度后依赖应用退出时恢复；
- 以隐藏、移除或弱化退出入口换取更强的输入隔离；
- 用鼠标模拟、Mock、编译成功或窗口截图替代真实触摸/多点验收。
