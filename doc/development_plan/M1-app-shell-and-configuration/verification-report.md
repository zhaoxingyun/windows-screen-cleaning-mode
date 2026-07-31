# M1 验收报告：应用骨架与配置页

## 1. 验收结论

| 项目 | 结论 |
| --- | --- |
| 验收日期 | 2026-07-23 |
| 当前状态 | `DONE` |
| P0 结论 | M1-TC-001～M1-TC-007 全部 `PASS` |
| P1 结论 | M1-TC-008 已于 2026-07-24 在 M4 完成五档缩放回归，`PASS_IN_M4` |
| 自动化结果 | Release 构建通过，11/11 测试通过 |
| 下一里程碑 | M2 已解锁 |

M1 的正式应用骨架、配置页和所有 P0 能力已经实现并通过自动化及真实 Windows 界面验证。2026-07-23，产品方确认 100%、150%、200% 三档缩放验证作为最终质量优化的一部分后置执行；该项不再阻塞 M1 和 M2。

## 2. 实现范围

- 正式 .NET Framework 4.8 WinForms 应用与独立测试工程；
- 默认“黑色 + 中亮度”配置和 3 × 3 背景视觉映射；
- 配置预览、键盘选择、选中标记和无障碍名称；
- 核心状态机、重复进入防护和进入失败安全回退；
- CSV 结构化日志；
- Windows 11 x64 Build 26100 技术最低版本检查；
- 统一构建、运行和 M1 冒烟验证脚本。

M1 不创建正式清洁遮罩。点击“开始清洁”会通过接口尝试进入，并按 M1 约定安全回到配置页；正式清洁层由 M2 接入。

## 3. 验收点状态

| 验收点 | 优先级 | 状态 | 证据摘要 |
| --- | --- | --- | --- |
| M1-TC-001 干净环境构建与启动 | P0 | `PASS` | Release 构建、11/11 测试、真实配置页启动均通过 |
| M1-TC-002 首次启动默认配置 | P0 | `PASS` | 首屏为黑色 + 中亮度，未自动进入清洁模式 |
| M1-TC-003 背景色互斥选择 | P0 | `PASS` | 组件测试通过；真实界面键盘由黑色切换到白色 |
| M1-TC-004 背景亮度互斥选择 | P0 | `PASS` | 9 种映射测试与视觉图通过；系统亮度 72 → 72 |
| M1-TC-005 必须由用户主动开始 | P0 | `PASS` | 冒烟日志无 `start_requested`；控制器调用计数测试通过 |
| M1-TC-006 进入失败回退 | P0 | `PASS` | 显示指定错误文案，状态回到配置中，无残留窗口 |
| M1-TC-007 状态机拒绝非法转换 | P0 | `PASS` | 合法和非法转换自动化测试通过 |
| M1-TC-008 缩放与基础无障碍 | P1 | `PASS_IN_M4` | 100/125/150/175/200% 配置页与清洁页均通过；高 DPI 文字裁剪已修复 |

## 4. 可追溯证据

| 证据 | 路径 |
| --- | --- |
| 默认配置首屏 | `artifacts/M1/evidence/M1-TC-002-default-configuration-20260723.png` |
| 9 种背景视觉映射 | `artifacts/M1/evidence/M1-TC-004-palette-matrix-20260723.png` |
| 进入失败安全回退 | `artifacts/M1/evidence/M1-TC-006-entry-failure-20260723.png` |
| 最近一次自动冒烟日志 | `artifacts/M1/verification-logs/application-20260723-074121-126-40748.csv` |
| Release 应用 | `artifacts/M1/bin/Release/ScreenCleaningWizard.exe` |

正式身份更新后，窗口无障碍名称同步为“屏幕清洁模式配置页”；颜色、亮度、预览、状态、错误信息和主按钮均可由无障碍树识别。

## 5. 复现命令

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1 -Configuration Release
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-m1.ps1 -Configuration Release
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\run.ps1 -Configuration Release
```

## 6. 后置验收完成记录

在真实 Windows 11 设备上依次切换 100%、150%、200% 显示缩放，每档重新打开应用并保存配置页截图，确认：

1. 标题、说明、选项、预览、状态和按钮不截断、不重叠；
2. 键盘焦点顺序与视觉顺序一致；
3. 颜色和亮度选中状态仍可由无障碍接口读取。

上述后置项已于 2026-07-24 在 M4 执行完成，证据位于 `artifacts/M4/dpi-acceptance/20260724-132437/`。五档缩放均重新打开应用并保存配置页/清洁页截图；系统最终恢复为 125% / 2400×1600。
