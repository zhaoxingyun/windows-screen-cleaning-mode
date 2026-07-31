# M5 Windows 11 视觉与主题验收报告

## 1. 当前结论

| 字段 | 结论 |
| --- | --- |
| 执行日期 | 2026-07-26～2026-07-27 |
| 当前状态 | `DONE` |
| 实现结论 | 三态主题、配置 v2 迁移、系统主题只读检测与监听、Windows 11 风格配置页已实现 |
| 自动化结论 | `PASS 29/29` |
| M5 专项脚本 | `PASS`，`scripts/verify-m5-theme.ps1`、`scripts/verify-m5-live-theme.ps1` |
| 尚未完成 | 无 M5 阻断项 |
| 已批准转入 M6 | 100%/150%/200% 缩放下的明亮与暗黑正式截图矩阵，作为最终质量优化执行，不阻断 M5 |

M5 可以标记为 `DONE`。Release 构建与 29/29 自动化通过；真实 Windows 应用主题完成暗→明→暗运行时联动，显式明亮在系统切为暗黑时保持明亮，清洁会话中的系统主题变化未中断或重建清洁层，系统主题值最终恢复为原始值 `0`。解锁状态下清洁层进入耗时为 373 ms，通过不超过 1000 ms 的门禁。100%/150%/200% 正式截图沿用用户此前决定，转入 M6 最终质量优化。

## 2. 实现范围

- 新增 `ApplicationThemePreference.System/Light/Dark` 和有效主题解析器；
- 配置文件升级到 v2，v1 配置保留背景色和亮度并迁移为默认 `System`；
- 未知或缺失主题值回退 `System`，读取系统主题失败回退 `Light`；
- 主题选择立即保存，但不会顺带保存尚未成功使用的背景色和亮度；
- 只读读取 `AppsUseLightTheme`，通过 `SystemEvents.UserPreferenceChanged` 响应变化；
- 配置页采用明暗视觉令牌、圆角卡片、三态选择控件和主按钮；
- 暗黑主题接入 Windows 11 沉浸式暗色标题栏；
- 应用主题与清洁背景完全独立，不写入 Windows 主题、系统亮度或触摸设置。

## 3. 验收点状态

| 用例 | 状态 | 结论与证据 |
| --- | --- | --- |
| M5-TC-001 首次启动和旧配置默认跟随系统 | `PASS_AUTOMATED` | v1 → v2 迁移通过；Gray/High 保留，主题为 System |
| M5-TC-002 明亮主题视觉与交互状态 | `PASS_OFFSCREEN` | `artifacts/M5-theme/evidence/M5-TC-002-light-theme.png`，布局、层级、选中态和主按钮可读 |
| M5-TC-003 暗黑主题视觉与对比度 | `PASS_OFFSCREEN` | `artifacts/M5-theme/evidence/M5-TC-003-dark-theme.png`；正文与主按钮对比度自动断言 ≥ 4.5:1 |
| M5-TC-004 跟随系统初始主题 | `PASS_LIVE` | 真实系统值为暗黑（0），应用启动日志记录 `effective_theme=Dark` |
| M5-TC-005 跟随系统运行时切换 | `PASS_LIVE` | 真实 Windows 应用主题暗→明→暗，运行中两次即时响应 |
| M5-TC-006 显式主题不受系统变化影响 | `PASS_LIVE` | 显式 Light 启动后将 Windows 切为 Dark，应用保持 Light 且偏好未改变 |
| M5-TC-007 主题持久化与损坏配置回退 | `PASS_AUTOMATED` | v2 往返、v1 迁移、未知主题、非法 JSON 和不支持版本分支通过 |
| M5-TC-008 主题与清洁背景、清洁会话相互独立 | `PASS_LIVE` | 主题切换不改变清洁预览；清洁中真实切换系统主题，清洁层未中断、未重建并正常退出 |
| M5-TC-009 Windows 11 布局、键盘和 DPI 视觉回归 | `DEFERRED_TO_M6_BY_USER` | 当前环境明暗截图通过；100%/150%/200% 正式矩阵按用户决定转入 M6 最终质量优化 |
| M5-TC-010 权限、隐私与核心功能回归 | `PASS` | 29/29、启动冒烟、主题恢复、系统亮度不变和保护丢失通过；解锁状态清洁层进入耗时 373 ms |

## 4. 自动化证据

最新 M5 专项会话：`artifacts/M5-theme/verification/20260726-230227-076`

| 检查 | 结果 |
| --- | --- |
| Release 编译 | `PASS`，使用 Windows .NET Framework 4.8 C# 编译器回退路径 |
| 自动化测试 | `PASS 29/29` |
| v1 配置迁移 | `PASS`，迁移到 v2 / System |
| Windows 应用主题值 | 前后均为 `0`，未修改 |
| 系统亮度 | 前后均为 `22`，未修改 |
| 明亮/暗黑截图 | 均已生成并完成离屏视觉检查 |
| 启动冒烟 | `PASS`，包含 `configuration_migrated`、`app_started`、`configuration_shown`、`app_closed` |

## 5. 真实主题与清洁层证据

最新真实主题会话：`artifacts/M5-theme/live-verification/20260727-070335-413`

| 检查 | 结果 |
| --- | --- |
| 跟随系统 | `PASS`，Dark → Light → Dark |
| 显式主题 | `PASS`，显式 Light 在 Windows 切为 Dark 时保持 Light |
| 清洁中主题变化 | `PASS`，清洁层未中断、未重建，随后正常退出 |
| 系统主题恢复 | `PASS`，`AppsUseLightTheme` 恢复为原始值 `0` |
| 自动化测试 | `PASS 29/29` |

解锁状态清洁层性能证据：`artifacts/M2/verification-logs/application-20260726-230230-653-20920.csv`

- 清洁层创建成功，进入耗时 373 ms，满足不超过 1000 ms 的门禁；
- 目标为 `DISPLAY1`，边界为 1920×1280；
- 系统亮度前后均为 69；
- 保护丢失冒烟通过，证据为 `artifacts/M2/verification-logs/application-20260726-230232-514-20052.csv`。

## 6. 历史锁屏样本说明

- 第一次：清洁层功能冒烟成功，进入耗时 1045 ms，性能门禁失败；证据 `artifacts/M2/verification-logs/application-20260726-150055-600-18580.csv`。
- 第二次：清洁层功能冒烟成功，进入耗时 1060 ms，性能门禁失败；证据 `artifacts/M2/verification-logs/application-20260726-150113-888-11540.csv`。
- 两次结果均发生在锁屏环境，只保留为无效环境样本，不用于放宽门禁或替代本次解锁状态的 373 ms 有效结果。

## 7. M5 结论与 M6 转移项

M5 所有当前范围内 P0 项已通过，可以关闭并解除 M6 前置阻断。

100%、150%、200% 六张正式截图按用户决定在 M6 最终质量优化阶段执行；外接显示器和触控笔专项继续沿用既有暂缓结论，不在本报告中宣称通过。
