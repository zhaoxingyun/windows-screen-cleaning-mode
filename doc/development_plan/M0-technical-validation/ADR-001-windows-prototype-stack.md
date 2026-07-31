# ADR-001：M0 Windows 技术原型栈

| 字段 | 内容 |
| --- | --- |
| 状态 | 已采纳（仅 M0 原型） |
| 日期 | 2026-07-23 |
| 决策 | C# + .NET Framework 4.8 WinForms + Win32 P/Invoke |
| 适用范围 | `prototype/m0` 技术验证 |

## 1. 上下文

M0 需要验证无边框全屏置顶、Windows 原生触摸/笔指针消息、DPI 感知、进程异常结束后窗口自动销毁，以及底层输入事件计数。当前开发机没有 `dotnet` SDK、Visual Studio 或 C++ 编译工具链，但具备：

- Windows 11 25H2，OS Build 26200，64 位；
- .NET Framework 4.8.1 运行时，Release 533509；
- `csc.exe` 4.8.9221；
- JDK 17；
- Surface 触摸屏和触控笔设备；
- 两块 2560×1440 显示器。

## 2. 候选方案

| 方案 | 原生指针能力 | 当前可构建 | 部署/权限 | 结论 |
| --- | --- | --- | --- | --- |
| .NET Framework 4.8 WinForms + P/Invoke | 可直接处理 `WM_POINTER`、窗口消息和 Win32 API | 是 | Windows 11 自带运行时；普通用户权限 | 采纳为 M0 原型 |
| 现代 .NET WPF/WinUI | 可通过消息钩子或 Windows App SDK 实现 | 否，本机无 `dotnet` SDK/VS | 需补充 SDK 和发布运行时策略 | M1 前重新评估，不阻塞 M0 |
| Java Swing/AWT | 基础全屏和鼠标可用；多点触摸/笔需要额外原生桥接 | 是，JDK 17 | 跨平台能力对本产品价值有限 | 不采纳 |
| C++ Win32 | 原生能力最直接 | 否，本机无 MSVC/Windows SDK 编译工具链 | 开发和维护成本更高 | 不采纳 |

## 3. 决策

M0 使用 C#/.NET Framework 4.8 WinForms：

1. 自绘 `OverlayForm` 创建无边框、置顶、DPI 感知清洁层。
2. 在 `WndProc` 中处理并消费 `WM_POINTERDOWN/UPDATE/UP/LEAVE/CAPTURECHANGED`。
3. 不调用全局重定向 API，不停用设备，不修改系统亮度。
4. 使用 `Screen` 和 `GetDpiForWindow` 计算目标边界。
5. 使用独立 `InputRecorderForm` 统计底层鼠标与指针事件。
6. 使用 CSV 日志记录窗口生命周期、输入事件、坐标、指针类型和耗时。
7. 构建使用本机 `csc.exe`，不依赖 NuGet 或联网下载。

## 4. 结果与约束

### 正面结果

- M0 能在当前环境直接构建和运行；
- 原型具备真实 Win32 窗口和指针消息入口；
- 进程强制结束不会留下驱动级状态；
- 依赖面小，便于验证核心安全假设。

### 约束

- .NET Framework WinForms 不是最终视觉技术结论；M1 前应结合交付周期、SDK 安装权限和维护年限重新确认是否迁移到现代 .NET。
- 普通 TopMost 窗口不是安全桌面或 kiosk，不能保证压制所有系统级 UI。
- 当前自动验证运行在锁屏桌面，无法产生真实交互输入；触摸与多点能力必须解锁后人工执行。
- M0 原型用自绘界面，UI Automation 语义不代表 M1 的无障碍完成度。

## 5. 复审触发条件

出现以下任一情况时，在 M1 前复审本 ADR：

- 产品要求 Microsoft Store、MSIX 或 Windows App SDK 特定能力；
- 最低 Windows 版本或企业部署策略改变；
- WinForms 无法满足真实触摸、多点、DPI 或无障碍 P0 门槛；
- 正式交付环境允许安装现代 .NET SDK，且维护收益明显高于迁移成本。
