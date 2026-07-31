using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace ScreenCleaningWizard.Tests
{
    internal static class Program
    {
        private static int passed;

        [STAThread]
        private static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            if (args.Length > 0 && args[0].Equals("--overlay-smoke", StringComparison.OrdinalIgnoreCase))
            {
                return RunOverlaySmoke(args, false);
            }

            if (args.Length > 0 && args[0].Equals("--protection-loss-smoke", StringComparison.OrdinalIgnoreCase))
            {
                return RunOverlaySmoke(args, true);
            }

            if (args.Length == 2 && args[0].Equals("--seed-run-marker", StringComparison.OrdinalIgnoreCase))
            {
                FileCleaningRunMarker marker = new FileCleaningRunMarker(Path.GetFullPath(args[1]));
                if (!marker.TryMarkActive()) return 1;
                Console.WriteLine("M3 run marker seeded: {0}", marker.FilePath);
                return 0;
            }

            try
            {
                Run("default_configuration", TestDefaultConfiguration);
                Run("configuration_store_roundtrip_and_fallback", TestConfigurationStoreRoundtripAndFallback);
                Run("configuration_persistence_timing", TestConfigurationPersistenceTiming);
                Run("application_theme_resolution_and_palette", TestApplicationThemeResolutionAndPalette);
                Run("application_theme_persistence_boundary", TestApplicationThemePersistenceBoundary);
                Run("no_touch_confirmation_policy", TestNoTouchConfirmationPolicy);
                Run("overlay_lifecycle_policy", TestOverlayLifecyclePolicy);
                Run("palette_matrix", TestPaletteMatrix);
                Run("palette_visual_evidence", TestPaletteVisualEvidence);
                Run("state_machine_legal_transitions", TestLegalStateTransitions);
                Run("state_machine_illegal_transitions", TestIllegalStateTransitions);
                Run("controller_user_start_and_duplicate_guard", TestUserStartAndDuplicateGuard);
                Run("controller_failure_and_retry", TestFailureAndRetry);
                Run("configuration_form_defaults_and_accessibility", TestConfigurationFormDefaultsAndAccessibility);
                Run("configuration_form_selection_and_failure_message", TestConfigurationFormSelectionAndFailureMessage);
                Run("configuration_form_theme_behavior", TestConfigurationFormThemeBehavior);
                Run("operating_system_policy", TestOperatingSystemPolicy);
                Run("startup_options", TestStartupOptions);
                Run("formal_product_identity_and_icon", TestFormalProductIdentityAndIcon);
                Run("display_target_selection", TestDisplayTargetSelection);
                Run("native_interop_layout", TestNativeInteropLayout);
                Run("input_message_policy", TestInputMessagePolicy);
                Run("input_aggregate_counters", TestInputAggregateCounters);
                Run("hold_to_exit_tracker", TestHoldToExitTracker);
                Run("cleaning_run_marker", TestCleaningRunMarker);
                Run("intro_presentation_timing", TestIntroPresentationTiming);
                Run("controller_session_close_lifecycle", TestControllerSessionCloseLifecycle);
                Run("overlay_form_contract", TestOverlayFormContract);
                Run("display_change_transient_recovery", TestDisplayChangeTransientRecovery);
                Run("launcher_failure_cleanup", TestLauncherFailureCleanup);
                Console.WriteLine("M1/M2/M3/M4/M5 tests: PASS ({0}/30)", passed);
                return 0;
            }
            catch (Exception exception)
            {
                Console.Error.WriteLine(exception.ToString());
                Console.Error.WriteLine("M1/M2/M3/M4/M5 tests: FAIL ({0}/30 passed)", passed);
                return 1;
            }
        }

        private static int RunOverlaySmoke(string[] args, bool injectProtectionLoss)
        {
            int durationMilliseconds = 1200;
            string logDirectory = CreateTestLogDirectory();
            for (int index = 1; index < args.Length; index += 2)
            {
                if (index + 1 >= args.Length) throw new ArgumentException("M2 冒烟参数缺少值：" + args[index]);
                if (args[index].Equals("--duration-ms", StringComparison.OrdinalIgnoreCase))
                {
                    if (!int.TryParse(args[index + 1], out durationMilliseconds) || durationMilliseconds < 300)
                    {
                        throw new ArgumentException("--duration-ms 必须是不小于 300 的整数。");
                    }
                }
                else if (args[index].Equals("--log-dir", StringComparison.OrdinalIgnoreCase))
                {
                    logDirectory = Path.GetFullPath(args[index + 1]);
                }
                else
                {
                    throw new ArgumentException("无法识别的 M2 冒烟参数：" + args[index]);
                }
            }

            Directory.CreateDirectory(logDirectory);
            using (StructuredLog log = new StructuredLog(logDirectory))
            {
                FileCleaningRunMarker marker = new FileCleaningRunMarker(Path.Combine(logDirectory, "state"));
                ICleaningSessionLauncher launcher = injectProtectionLoss
                    ? (ICleaningSessionLauncher)new WinFormsCleaningSessionLauncher(
                        log,
                        new WinFormsDisplayTargetService(),
                        new FailAfterFirstProtection(),
                        marker)
                    : new WinFormsCleaningSessionLauncher(
                        log,
                        new WinFormsDisplayTargetService(),
                        new Win32OverlayProtection(),
                        marker);
                CleaningStartResult result = launcher.StartAsync(CleaningConfiguration.Default).GetAwaiter().GetResult();
                if (!result.Succeeded || result.Session == null || !result.Session.IsActive)
                {
                    Console.Error.WriteLine("M2 overlay smoke: FAIL (overlay did not start)");
                    return 1;
                }

                ApplicationContext context = new ApplicationContext();
                CleaningSessionCloseReason observedReason = CleaningSessionCloseReason.Unexpected;
                System.Windows.Forms.Timer closeTimer = new System.Windows.Forms.Timer
                {
                    Interval = injectProtectionLoss ? Math.Max(2500, durationMilliseconds) : durationMilliseconds
                };
                result.Session.SessionClosed += delegate(object sender, CleaningSessionClosedEventArgs eventArgs)
                {
                    observedReason = eventArgs.Reason;
                    closeTimer.Stop();
                    context.ExitThread();
                };
                closeTimer.Tick += delegate
                {
                    closeTimer.Stop();
                    result.Session.Close();
                };
                closeTimer.Start();
                Application.Run(context);
                closeTimer.Dispose();
                if (injectProtectionLoss && observedReason != CleaningSessionCloseReason.ProtectionLost)
                {
                    Console.Error.WriteLine("M2 protection-loss smoke: FAIL (reason={0})", observedReason);
                    return 1;
                }

                Console.WriteLine(injectProtectionLoss ? "M2 protection-loss smoke: PASS" : "M2 overlay smoke: PASS");
                Console.WriteLine("Evidence: {0}", log.FilePath);
                return 0;
            }
        }

        private static void TestDefaultConfiguration()
        {
            CleaningConfiguration configuration = CleaningConfiguration.Default;
            Assert(configuration.Background == BackgroundColorOption.Black, "默认背景必须为黑色。");
            Assert(configuration.Brightness == BackgroundBrightnessOption.Medium, "默认亮度必须为中。");
            Assert(configuration.ApplicationTheme == ApplicationThemePreference.System, "默认应用主题必须跟随系统。");
        }

        private static void TestConfigurationStoreRoundtripAndFallback()
        {
            string stateDirectory = Path.Combine(Path.GetTempPath(), "ScreenCleaningWizard-M4-Configuration-Tests", Guid.NewGuid().ToString("N"));
            FileCleaningConfigurationStore store = new FileCleaningConfigurationStore(stateDirectory);

            ConfigurationLoadResult missing = store.Load();
            Assert(missing.Status == ConfigurationLoadStatus.Missing, "配置缺失状态不正确。");
            Assert(missing.Configuration.Equals(CleaningConfiguration.Default), "配置缺失必须回退默认值。");

            CleaningConfiguration expected = new CleaningConfiguration(
                BackgroundColorOption.Gray,
                BackgroundBrightnessOption.High,
                ApplicationThemePreference.Dark);
            Assert(store.TrySave(expected), "有效配置保存失败。");
            ConfigurationLoadResult loaded = store.Load();
            Assert(loaded.Status == ConfigurationLoadStatus.Loaded, "有效配置加载状态不正确。");
            Assert(loaded.Configuration.Equals(expected), "配置往返结果不一致。");
            string saved = File.ReadAllText(store.FilePath);
            Assert(saved.Contains("\"version\":2") && saved.Contains("\"background\"") && saved.Contains("\"brightness\"") && saved.Contains("\"applicationTheme\""), "配置文件缺少 v2 允许字段。");
            Assert(!saved.Contains("log") && !saved.Contains("touch") && !saved.Contains("screen"), "配置文件不得包含日志、触摸或屏幕信息。");

            File.WriteAllText(store.FilePath, "{not-json", new System.Text.UTF8Encoding(false));
            ConfigurationLoadResult invalid = store.Load();
            Assert(invalid.Status == ConfigurationLoadStatus.Invalid, "非法 JSON 应标记为 Invalid。");
            Assert(invalid.Configuration.Equals(CleaningConfiguration.Default), "非法 JSON 必须回退默认值。");

            File.WriteAllText(store.FilePath, "{\"version\":2,\"background\":\"Blue\",\"brightness\":\"High\",\"applicationTheme\":\"Dark\"}", new System.Text.UTF8Encoding(false));
            ConfigurationLoadResult unknown = store.Load();
            Assert(unknown.Status == ConfigurationLoadStatus.Invalid, "未知枚举应标记为 Invalid。");
            Assert(unknown.Configuration.Equals(CleaningConfiguration.Default), "未知枚举必须回退默认值。");

            File.WriteAllText(store.FilePath, "{\"version\":1,\"background\":\"Gray\",\"brightness\":\"High\"}", new System.Text.UTF8Encoding(false));
            ConfigurationLoadResult migrated = store.Load();
            Assert(migrated.Status == ConfigurationLoadStatus.Migrated, "v1 配置应标记为 Migrated。");
            Assert(migrated.Configuration.Background == BackgroundColorOption.Gray, "迁移必须保留背景色。");
            Assert(migrated.Configuration.Brightness == BackgroundBrightnessOption.High, "迁移必须保留背景亮度。");
            Assert(migrated.Configuration.ApplicationTheme == ApplicationThemePreference.System, "v1 配置迁移后必须默认跟随系统。");

            File.WriteAllText(store.FilePath, "{\"version\":2,\"background\":\"Gray\",\"brightness\":\"High\",\"applicationTheme\":\"Unknown\"}", new System.Text.UTF8Encoding(false));
            ConfigurationLoadResult invalidTheme = store.Load();
            Assert(invalidTheme.Status == ConfigurationLoadStatus.Migrated, "未知主题应安全迁移而不是丢弃有效清洁配置。");
            Assert(invalidTheme.Configuration.Background == BackgroundColorOption.Gray, "未知主题回退必须保留背景色。");
            Assert(invalidTheme.Configuration.ApplicationTheme == ApplicationThemePreference.System, "未知主题必须回退跟随系统。");

            File.WriteAllText(store.FilePath, "{\"version\":0,\"background\":\"Gray\",\"brightness\":\"High\"}", new System.Text.UTF8Encoding(false));
            ConfigurationLoadResult oldVersion = store.Load();
            Assert(oldVersion.Status == ConfigurationLoadStatus.UnsupportedVersion, "旧版本应标记为 UnsupportedVersion。");
            Assert(oldVersion.Configuration.Equals(CleaningConfiguration.Default), "不支持版本必须回退默认值。");

            Assert(store.TrySave(expected), "回退后成功使用应写回当前版本配置。");
            Assert(store.Load().Configuration.Equals(expected), "回退后的有效配置未正确写回。");
        }

        private static void TestConfigurationPersistenceTiming()
        {
            RecordingConfigurationStore successStore = new RecordingConfigurationStore();
            ConfigurationController successController = new ConfigurationController(
                new FakeLauncher(true),
                CleaningConfiguration.Default,
                successStore);
            successController.SelectBackground(BackgroundColorOption.Gray);
            successController.SelectBrightness(BackgroundBrightnessOption.High);
            Assert(successController.StartCleaningAsync().GetAwaiter().GetResult(), "成功保存场景必须先进入清洁模式。");
            Assert(successStore.SaveCount == 1, "成功进入后必须且只能保存一次配置。");
            Assert(successStore.SavedConfiguration.Equals(new CleaningConfiguration(BackgroundColorOption.Gray, BackgroundBrightnessOption.High)), "保存内容必须是成功进入时的配置。");

            RecordingConfigurationStore failureStore = new RecordingConfigurationStore();
            ConfigurationController failureController = new ConfigurationController(
                new FakeLauncher(false),
                CleaningConfiguration.Default,
                failureStore);
            failureController.SelectBackground(BackgroundColorOption.White);
            failureController.SelectBrightness(BackgroundBrightnessOption.High);
            Assert(!failureController.StartCleaningAsync().GetAwaiter().GetResult(), "故障注入应进入失败。");
            Assert(failureStore.SaveCount == 0, "进入失败不得覆盖上次成功配置。");

            string logDirectory = CreateTestLogDirectory();
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                new ConfigurationController(
                    new FakeLauncher(false),
                    new CleaningConfiguration(BackgroundColorOption.Gray, BackgroundBrightnessOption.High),
                    NullCleaningConfigurationStore.Instance),
                log,
                0))
            {
                Assert(form.CurrentConfiguration.Equals(new CleaningConfiguration(BackgroundColorOption.Gray, BackgroundBrightnessOption.High)), "配置页构造时不得覆盖已加载配置。");
                Assert(((FluentSlider)Find(form, "BackgroundColorSlider")).Value == 1, "配置页必须在颜色滑块中显示已加载背景色。");
                Assert(((FluentSlider)Find(form, "BackgroundBrightnessSlider")).Value == 2, "配置页必须在亮度滑块中显示已加载亮度。");
            }
        }

        private static void TestApplicationThemeResolutionAndPalette()
        {
            Assert(
                ApplicationThemeResolver.Resolve(ApplicationThemePreference.System, EffectiveApplicationTheme.Dark) == EffectiveApplicationTheme.Dark,
                "跟随系统必须解析为系统当前暗黑主题。");
            Assert(
                ApplicationThemeResolver.Resolve(ApplicationThemePreference.System, EffectiveApplicationTheme.Light) == EffectiveApplicationTheme.Light,
                "跟随系统必须解析为系统当前明亮主题。");
            Assert(
                ApplicationThemeResolver.Resolve(ApplicationThemePreference.Light, EffectiveApplicationTheme.Dark) == EffectiveApplicationTheme.Light,
                "显式明亮不得被系统暗黑覆盖。");
            Assert(
                ApplicationThemeResolver.Resolve(ApplicationThemePreference.Dark, EffectiveApplicationTheme.Light) == EffectiveApplicationTheme.Dark,
                "显式暗黑不得被系统明亮覆盖。");

            foreach (EffectiveApplicationTheme theme in Enum.GetValues(typeof(EffectiveApplicationTheme)))
            {
                AppThemePalette palette = AppThemePalette.For(theme);
                Assert(ThemePalette.ContrastRatio(palette.PageBackground, palette.TextPrimary) >= 7.0, theme + " 页面正文对比度不足。" );
                Assert(ThemePalette.ContrastRatio(palette.Accent, palette.AccentText) >= 4.5, theme + " 主按钮对比度不足。" );
                Assert(palette.PageBackground != palette.Surface, theme + " 页面与卡片必须有可辨层级。" );
            }
        }

        private static void TestApplicationThemePersistenceBoundary()
        {
            RecordingConfigurationStore store = new RecordingConfigurationStore();
            ConfigurationController controller = new ConfigurationController(
                new FakeLauncher(true),
                CleaningConfiguration.Default,
                store);
            controller.SelectBackground(BackgroundColorOption.Gray);
            controller.SelectBrightness(BackgroundBrightnessOption.High);
            Assert(store.SaveCount == 0, "未进入清洁模式前，背景选择不得保存。");
            Assert(controller.SelectApplicationTheme(ApplicationThemePreference.Dark), "主题选择应成功。" );
            Assert(store.SaveCount == 1, "主题选择必须立即保存。" );
            Assert(store.SavedConfiguration.ApplicationTheme == ApplicationThemePreference.Dark, "保存的主题不正确。" );
            Assert(store.SavedConfiguration.Background == BackgroundColorOption.Black, "保存主题时不得顺带保存尚未使用的背景色。" );
            Assert(store.SavedConfiguration.Brightness == BackgroundBrightnessOption.Medium, "保存主题时不得顺带保存尚未使用的亮度。" );
            Assert(controller.StartCleaningAsync().GetAwaiter().GetResult(), "清洁模式启动应成功。" );
            Assert(store.SaveCount == 2, "成功进入后应保存完整清洁配置。" );
            Assert(store.SavedConfiguration.Equals(new CleaningConfiguration(
                BackgroundColorOption.Gray,
                BackgroundBrightnessOption.High,
                ApplicationThemePreference.Dark)), "成功进入后保存内容不完整。" );
            controller.CloseActiveSession();
        }

        private static void TestNoTouchConfirmationPolicy()
        {
            string cancelLogDirectory = CreateTestLogDirectory();
            FakeLauncher cancelLauncher = new FakeLauncher(true);
            RecordingNoTouchConfirmation cancelConfirmation = new RecordingNoTouchConfirmation(false);
            using (StructuredLog log = new StructuredLog(cancelLogDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                new ConfigurationController(cancelLauncher),
                log,
                0,
                null,
                0,
                new FixedDeviceCapabilityService(0),
                cancelConfirmation))
            {
                form.Show();
                form.StartButtonForTesting.PerformClick();
                Application.DoEvents();
                Assert(cancelConfirmation.CallCount == 1, "无触摸设备必须显示一次继续确认。");
                Assert(cancelLauncher.CallCount == 0, "用户取消后不得创建清洁层。");
                Assert(form.CurrentState == ApplicationState.Configuring, "用户取消后必须保持配置中。");
                form.Close();
            }

            string continueLogDirectory = CreateTestLogDirectory();
            FakeLauncher continueLauncher = new FakeLauncher(true);
            RecordingNoTouchConfirmation continueConfirmation = new RecordingNoTouchConfirmation(true);
            using (StructuredLog log = new StructuredLog(continueLogDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                new ConfigurationController(continueLauncher),
                log,
                0,
                null,
                0,
                new FixedDeviceCapabilityService(0),
                continueConfirmation))
            {
                form.Show();
                form.StartButtonForTesting.PerformClick();
                Application.DoEvents();
                Assert(continueConfirmation.CallCount == 1, "无触摸继续路径必须经过确认。");
                Assert(continueLauncher.CallCount == 1, "确认继续后必须调用原有清洁层启动流程。");
                Assert(form.CurrentState == ApplicationState.Cleaning, "确认继续后应进入清洁中。");
                continueLauncher.LastSession.Close();
                form.Close();
            }

            string touchLogDirectory = CreateTestLogDirectory();
            FakeLauncher touchLauncher = new FakeLauncher(true);
            RecordingNoTouchConfirmation unusedConfirmation = new RecordingNoTouchConfirmation(false);
            using (StructuredLog log = new StructuredLog(touchLogDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                new ConfigurationController(touchLauncher),
                log,
                0,
                null,
                0,
                new FixedDeviceCapabilityService(10),
                unusedConfirmation))
            {
                form.Show();
                form.StartButtonForTesting.PerformClick();
                Application.DoEvents();
                Assert(unusedConfirmation.CallCount == 0, "检测到触摸能力时不得显示无触摸提示。");
                Assert(touchLauncher.CallCount == 1, "检测到触摸能力时应直接进入原有启动流程。");
                touchLauncher.LastSession.Close();
                form.Close();
            }
        }

        private static void TestOverlayLifecyclePolicy()
        {
            Assert(OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.SessionUnlock), "解锁后必须重新验证清洁层保护。");
            Assert(OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.SessionLogon), "会话登录后必须重新验证清洁层保护。");
            Assert(OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.ConsoleConnect), "控制台重新连接后必须重新验证清洁层保护。");
            Assert(OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.RemoteConnect), "远程会话连接后必须重新验证清洁层保护。");
            Assert(!OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.SessionLock), "锁屏时不得尝试覆盖安全桌面。");
            Assert(!OverlayLifecyclePolicy.RequiresRevalidation(SessionSwitchReason.SessionLogoff), "注销时不得尝试恢复清洁层。");
            Assert(OverlayLifecyclePolicy.RequiresRevalidation(PowerModes.Resume), "系统恢复后必须重新验证清洁层保护。");
            Assert(!OverlayLifecyclePolicy.RequiresRevalidation(PowerModes.Suspend), "系统挂起时不得尝试恢复清洁层。");
        }

        private static void TestPaletteMatrix()
        {
            HashSet<int> colors = new HashSet<int>();
            foreach (BackgroundColorOption background in Enum.GetValues(typeof(BackgroundColorOption)))
            {
                int previous = -1;
                foreach (BackgroundBrightnessOption brightness in Enum.GetValues(typeof(BackgroundBrightnessOption)))
                {
                    Color color = ThemePalette.Resolve(background, brightness);
                    Assert(color.R == color.G && color.G == color.B, "M1 临时背景应为中性色。");
                    Assert(color.R > previous, background + " 的低中高亮度必须严格递增。");
                    previous = color.R;
                    colors.Add(color.ToArgb());
                    Color foreground = ThemePalette.Contrast(color);
                    Assert(foreground != Color.Transparent, "每个背景都必须提供可读前景色。");
                    Assert(
                        ThemePalette.ContrastRatio(color, foreground) >= 4.5,
                        "背景与前景对比度不足 4.5:1：" + background + "/" + brightness);
                }
            }

            Assert(colors.Count == 9, "9 种背景组合必须映射为 9 个可区分颜色值。");
        }

        private static void TestPaletteVisualEvidence()
        {
            string evidenceDirectory = Path.GetFullPath(Path.Combine(
                AppDomain.CurrentDomain.BaseDirectory,
                "..", "..", "..", "..", "artifacts", "M1", "evidence"));
            Directory.CreateDirectory(evidenceDirectory);
            string output = Path.Combine(evidenceDirectory, "M1-TC-004-palette-matrix-20260723.png");
            string m4EvidenceDirectory = Path.GetFullPath(Path.Combine(
                AppDomain.CurrentDomain.BaseDirectory,
                "..", "..", "..", "..", "artifacts", "M4", "evidence"));
            Directory.CreateDirectory(m4EvidenceDirectory);
            string m4Output = Path.Combine(m4EvidenceDirectory, "M4-TC-006-palette-contrast-matrix-20260724.png");
            BackgroundColorOption[] backgrounds =
            {
                BackgroundColorOption.White,
                BackgroundColorOption.Black,
                BackgroundColorOption.Gray
            };
            BackgroundBrightnessOption[] brightnesses =
            {
                BackgroundBrightnessOption.Low,
                BackgroundBrightnessOption.Medium,
                BackgroundBrightnessOption.High
            };

            using (Bitmap bitmap = new Bitmap(960, 660))
            using (Graphics graphics = Graphics.FromImage(bitmap))
            using (Font titleFont = new Font("Microsoft YaHei UI", 22.0f, FontStyle.Bold))
            using (Font cellFont = new Font("Microsoft YaHei UI", 12.0f, FontStyle.Bold))
            using (SolidBrush pageBrush = new SolidBrush(Color.FromArgb(247, 248, 250)))
            {
                graphics.FillRectangle(pageBrush, 0, 0, bitmap.Width, bitmap.Height);
                graphics.DrawString("屏幕清洁模式 · 9 种背景预览", titleFont, Brushes.Black, new PointF(35, 24));
                int cellWidth = 285;
                int cellHeight = 165;
                for (int row = 0; row < backgrounds.Length; row++)
                {
                    for (int column = 0; column < brightnesses.Length; column++)
                    {
                        Color background = ThemePalette.Resolve(backgrounds[row], brightnesses[column]);
                        Rectangle rectangle = new Rectangle(35 + (column * 305), 90 + (row * 185), cellWidth, cellHeight);
                        using (SolidBrush backgroundBrush = new SolidBrush(background))
                        using (SolidBrush foregroundBrush = new SolidBrush(ThemePalette.Contrast(background)))
                        using (Pen border = new Pen(Color.FromArgb(120, 126, 136)))
                        using (StringFormat format = new StringFormat())
                        {
                            graphics.FillRectangle(backgroundBrush, rectangle);
                            graphics.DrawRectangle(border, rectangle);
                            format.Alignment = StringAlignment.Center;
                            format.LineAlignment = StringAlignment.Center;
                            graphics.DrawString(
                                DisplayNames.Background(backgrounds[row]) + " · " + DisplayNames.Brightness(brightnesses[column]) + "亮度\n#" + background.R.ToString("X2") + background.G.ToString("X2") + background.B.ToString("X2") + "\n对比度 " + ThemePalette.ContrastRatio(background, ThemePalette.Contrast(background)).ToString("0.00") + ":1",
                                cellFont,
                                foregroundBrush,
                                rectangle,
                                format);
                        }
                    }
                }

                bitmap.Save(output, System.Drawing.Imaging.ImageFormat.Png);
                bitmap.Save(m4Output, System.Drawing.Imaging.ImageFormat.Png);
            }

            Assert(File.Exists(output) && new FileInfo(output).Length > 0, "9 种背景预览证据未生成。");
        }

        private static void TestLegalStateTransitions()
        {
            ApplicationStateMachine machine = new ApplicationStateMachine();
            Assert(machine.TryTransition(ApplicationState.Configuring), "未启动应进入配置中。");
            Assert(machine.TryTransition(ApplicationState.Entering), "配置中应进入进入中。");
            Assert(machine.TryTransition(ApplicationState.Cleaning), "进入中应进入清洁中。");
            Assert(machine.TryTransition(ApplicationState.ExitHolding), "清洁中应进入退出计时中。");
            Assert(machine.TryTransition(ApplicationState.Cleaning), "中断退出计时应回到清洁中。");
            Assert(machine.TryTransition(ApplicationState.Exiting), "清洁中应进入退出中。");
            Assert(machine.TryTransition(ApplicationState.Configuring), "退出完成应回到配置中。");
        }

        private static void TestIllegalStateTransitions()
        {
            ApplicationStateMachine machine = new ApplicationStateMachine();
            Assert(!machine.TryTransition(ApplicationState.Cleaning), "未启动不得直接进入清洁中。");
            Assert(machine.State == ApplicationState.NotStarted, "非法转换不得改变状态。");
            Assert(machine.TryTransition(ApplicationState.Configuring), "初始化失败。");
            Assert(!machine.TryTransition(ApplicationState.Exiting), "配置中不得执行退出。");
            Assert(machine.TryTransition(ApplicationState.Entering), "进入中转换失败。");
            Assert(!machine.TryTransition(ApplicationState.Entering), "进入中不得重复进入。");
            Assert(machine.State == ApplicationState.Entering, "重复进入不得改变状态。");
        }

        private static void TestUserStartAndDuplicateGuard()
        {
            FakeLauncher launcher = new FakeLauncher(true);
            ConfigurationController controller = new ConfigurationController(launcher);
            Assert(launcher.CallCount == 0, "应用初始化不得自动创建清洁层。");
            bool result = controller.StartCleaningAsync().GetAwaiter().GetResult();
            Assert(result, "成功启动结果应为 true。");
            Assert(controller.State == ApplicationState.Cleaning, "成功后状态应为清洁中。");
            Assert(launcher.CallCount == 1, "用户主动开始只能调用一次接口。");
            Assert(!controller.StartCleaningAsync().GetAwaiter().GetResult(), "清洁中重复开始必须被拒绝。");
            Assert(launcher.CallCount == 1, "拒绝重复开始时不得再次调用接口。");
            launcher.LastSession.Close();
            Assert(controller.State == ApplicationState.Configuring, "清洁层关闭后必须返回配置中。");
        }

        private static void TestFailureAndRetry()
        {
            FakeLauncher launcher = new FakeLauncher(false);
            ConfigurationController controller = new ConfigurationController(launcher);
            Assert(!controller.StartCleaningAsync().GetAwaiter().GetResult(), "失败启动结果应为 false。");
            Assert(controller.State == ApplicationState.Configuring, "失败后必须回到配置中。");
            Assert(controller.ErrorMessage == "无法进入清洁模式，请重试。", "必须显示 PRD 指定安全提示。");
            Assert(controller.SelectBackground(BackgroundColorOption.Gray), "失败后应允许修改配置。");
            Assert(!controller.StartCleaningAsync().GetAwaiter().GetResult(), "重试仍应返回受控失败。");
            Assert(launcher.CallCount == 2, "失败后必须允许重试。");
        }

        private static void TestConfigurationFormDefaultsAndAccessibility()
        {
            string logDirectory = CreateTestLogDirectory();
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                new ConfigurationController(new FakeLauncher(false)),
                log,
                0,
                "上次清洁模式未正常结束，当前触摸操作不受影响。"))
            {
                Assert(form.Text == "屏幕清洁模式", "配置页窗口标题必须使用正式产品名。");
                Assert(form.AccessibleName == "屏幕清洁模式配置页", "配置页无障碍名称必须使用正式产品名。");
                Assert(form.Icon != null && form.Icon.Width >= 16 && form.Icon.Height >= 16, "配置页窗体必须显式使用应用程序图标。");
                Assert(form.Font.FontFamily.Name == SystemFonts.MessageBoxFont.FontFamily.Name, "配置页字体必须跟随 Windows 系统默认消息字体。");
                Assert(form.CurrentState == ApplicationState.Configuring, "首屏状态必须为配置中。");
                Assert(form.CurrentConfiguration.Equals(CleaningConfiguration.Default), "首屏必须为黑色加中亮度。");
                Assert(form.PreviewColor == ThemePalette.Resolve(CleaningConfiguration.Default), "首屏预览必须匹配默认配置。");
                Assert(Find(form, "StartCleaningButton").AccessibleName == "开始清洁", "主按钮必须有无障碍名称。");
                Assert(Find(form, "BackgroundColorSlider").AccessibleName == "清洁背景颜色", "颜色滑块必须有无障碍名称。");
                Assert(Find(form, "BackgroundBrightnessSlider").AccessibleName == "清洁背景亮度", "亮度滑块必须有无障碍名称。");
                Assert(Find(form, "SystemThemeOption").AccessibleName == "应用主题：跟随系统", "系统主题选项必须有无障碍名称。");
                Assert(((RadioButton)Find(form, "SystemThemeOption")).Checked, "首次启动必须选中跟随系统。");
                Assert(Find(form, "CurrentPreview").AccessibleName == "当前效果预览", "预览必须有无障碍名称。");
                Assert(
                    Find(form, "ScreenSelectionInstructionText").Text == "要清洁哪块屏幕，就要把设置窗口放在对应屏幕的展示范围内。",
                    "设置页必须明确说明通过窗口所在屏幕选择清洁目标。");
                Assert(
                    Find(form, "ErrorMessage").Text == "上次清洁模式未正常结束，当前触摸操作不受影响。",
                    "异常结束后的启动提示必须使用 PRD 指定文案。");
            }
        }

        private static void TestConfigurationFormSelectionAndFailureMessage()
        {
            string logDirectory = CreateTestLogDirectory();
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (ConfigurationForm form = new ConfigurationForm(new ConfigurationController(new FakeLauncher(false)), log, 0))
            {
                form.Show();
                Application.DoEvents();
                Rectangle workingArea = Screen.FromControl(form).WorkingArea;
                Assert(form.Left >= workingArea.Left && form.Top >= workingArea.Top, "配置页左上角不得超出当前工作区。");
                Assert(form.Right <= workingArea.Right && form.Bottom <= workingArea.Bottom, "配置页在高 DPI 下不得超出当前工作区。");
                Control scrollArea = Find(form, "ConfigurationScrollArea");
                Control content = Find(form, "ConfigurationContent");
                FluentScrollBar scrollBar = (FluentScrollBar)Find(form, "SettingsVerticalScrollBar");
                Assert(content.Width <= scrollArea.ClientSize.Width, "配置页内容不得横向溢出滚动区域。");
                Assert(!((Panel)scrollArea).AutoScroll, "配置页不得继续使用样式不一致的 WinForms 原生滚动条。");
                scrollBar.Value = scrollBar.Maximum;
                Application.DoEvents();
                Assert(content.Bottom <= scrollArea.ClientSize.Height, "滚动到底后必须完整展示最后一项内容。");
                scrollBar.Value = 0;
                FluentSlider color = (FluentSlider)Find(form, "BackgroundColorSlider");
                FluentSlider brightness = (FluentSlider)Find(form, "BackgroundBrightnessSlider");
                color.Value = 2;
                brightness.Value = 2;
                Assert(form.CurrentConfiguration.Background == BackgroundColorOption.White, "颜色选择未更新状态。");
                Assert(form.CurrentConfiguration.Brightness == BackgroundBrightnessOption.High, "亮度选择未更新状态。");
                Assert(form.PreviewColor == ThemePalette.Resolve(BackgroundColorOption.White, BackgroundBrightnessOption.High), "预览未即时更新。");
                form.StartButtonForTesting.PerformClick();
                Application.DoEvents();
                Assert(form.CurrentState == ApplicationState.Configuring, "进入失败后必须回到配置中。");
                Assert(Find(form, "ErrorMessage").Text == "无法进入清洁模式，请重试。", "页面失败提示不正确。");
                form.Close();
            }
        }

        private static void TestConfigurationFormThemeBehavior()
        {
            string logDirectory = CreateTestLogDirectory();
            RecordingConfigurationStore store = new RecordingConfigurationStore();
            FakeApplicationThemeSource source = new FakeApplicationThemeSource(EffectiveApplicationTheme.Light);
            ConfigurationController controller = new ConfigurationController(
                new FakeLauncher(false),
                CleaningConfiguration.Default,
                store);
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (ConfigurationForm form = new ConfigurationForm(
                controller,
                log,
                0,
                null,
                0,
                new FixedDeviceCapabilityService(10),
                new RecordingNoTouchConfirmation(false),
                source))
            {
                form.Show();
                Application.DoEvents();
                Color cleaningPreview = form.PreviewColor;
                Assert(form.EffectiveThemeForTesting == EffectiveApplicationTheme.Light, "默认应跟随系统明亮主题。" );
                string themeEvidenceDirectory = Path.GetFullPath(Path.Combine(
                    AppDomain.CurrentDomain.BaseDirectory,
                    "..", "..", "..", "..", "artifacts", "M5-theme", "evidence"));
                Directory.CreateDirectory(themeEvidenceDirectory);
                CaptureControl(form, Path.Combine(themeEvidenceDirectory, "M5-TC-002-light-theme.png"));

                ((RadioButton)Find(form, "DarkThemeOption")).Checked = true;
                Application.DoEvents();
                Assert(controller.Configuration.ApplicationTheme == ApplicationThemePreference.Dark, "暗黑主题选择未更新配置。" );
                Assert(form.EffectiveThemeForTesting == EffectiveApplicationTheme.Dark, "暗黑主题未立即生效。" );
                Assert(store.SaveCount == 1, "暗黑主题未立即保存。" );
                CaptureControl(form, Path.Combine(themeEvidenceDirectory, "M5-TC-003-dark-theme.png"));
                source.Set(EffectiveApplicationTheme.Light);
                Application.DoEvents();
                Assert(form.EffectiveThemeForTesting == EffectiveApplicationTheme.Dark, "显式暗黑不得随系统变化。" );

                ((RadioButton)Find(form, "SystemThemeOption")).Checked = true;
                Application.DoEvents();
                source.Set(EffectiveApplicationTheme.Dark);
                Application.DoEvents();
                Assert(form.EffectiveThemeForTesting == EffectiveApplicationTheme.Dark, "跟随系统未响应暗黑变化。" );
                source.Set(EffectiveApplicationTheme.Light);
                Application.DoEvents();
                Assert(form.EffectiveThemeForTesting == EffectiveApplicationTheme.Light, "跟随系统未响应明亮变化。" );
                Assert(form.PreviewColor == cleaningPreview, "应用主题变化不得改变清洁背景预览。" );
                form.Close();
            }
        }

        private static void TestOperatingSystemPolicy()
        {
            Assert(OperatingSystemPolicy.IsTechnicallySupported(new Version(10, 0, 26100), true), "24H2 Build 26100 的 64 位 Windows 11 应受支持。");
            Assert(OperatingSystemPolicy.IsTechnicallySupported(new Version(10, 0, 26200), true), "25H2 Build 26200 的 64 位 Windows 11 应受支持。");
            Assert(!OperatingSystemPolicy.IsTechnicallySupported(new Version(10, 0, 26099), true), "低于 24H2 不应受支持。");
            Assert(!OperatingSystemPolicy.IsTechnicallySupported(new Version(10, 0, 26200), false), "32 位系统不应受支持。");
        }

        private static void TestNativeInteropLayout()
        {
            Assert(Marshal.SizeOf(typeof(NativePoint)) == 8, "NativePoint 的 Win32 布局必须固定为 8 字节。");
            Assert(Marshal.SizeOf(typeof(GestureConfig)) == 12, "GestureConfig 的 Win32 布局必须固定为 12 字节。");
            Assert(Marshal.SizeOf(typeof(NativeRectangle)) == 16, "NativeRectangle 的 Win32 布局必须固定为 16 字节。");
            int expectedPointerInfoSize = IntPtr.Size == 8 ? 96 : 88;
            Assert(
                Marshal.SizeOf(typeof(PointerInfo)) == expectedPointerInfoSize,
                "PointerInfo 布局必须与当前进程指针宽度匹配。");
        }

        private static void TestStartupOptions()
        {
            StartupOptions options = StartupOptions.Parse(new[]
            {
                "--smoke-auto-close-ms", "900",
                "--acceptance-auto-start-ms", "500",
                "--acceptance-max-touch-points", "0",
                "--log-dir", ".\\artifacts\\M1\\test-logs",
                "--state-dir", ".\\artifacts\\M3\\test-state"
            });
            Assert(options.SmokeAutoCloseMilliseconds == 900, "冒烟关闭参数解析错误。");
            Assert(options.AcceptanceAutoStartMilliseconds == 500, "验收自动开始参数解析错误。");
            Assert(options.AcceptanceMaximumTouchPoints == 0, "验收触点覆盖参数解析错误。");
            Assert(options.StateDirectory.EndsWith(Path.Combine("artifacts", "M3", "test-state"), StringComparison.OrdinalIgnoreCase), "状态目录参数解析错误。");
            Assert(Path.IsPathRooted(options.LogDirectory), "日志目录必须规范化为绝对路径。");
            StartupOptions automation = StartupOptions.Parse(new string[0]);
            automation.ApplyExecutableDefault("C:\\build\\ScreenCleaningWizard.Automation.exe", true);
            Assert(automation.AutomationVisible, "Automation 文件名应启用可枚举清洁层。");
            StartupOptions production = StartupOptions.Parse(new string[0]);
            production.ApplyExecutableDefault("C:\\build\\ScreenCleaningWizard.exe", true);
            Assert(!production.AutomationVisible, "正式程序不得默认暴露额外任务栏窗口。");
            bool threw = false;
            try { StartupOptions.Parse(new[] { "--unknown", "1" }); }
            catch (ArgumentException) { threw = true; }
            Assert(threw, "未知参数必须被拒绝。");
            threw = false;
            try { StartupOptions.Parse(new[] { "--acceptance-max-touch-points", "0" }); }
            catch (ArgumentException) { threw = true; }
            Assert(threw, "验收触点覆盖不得脱离验收自动启动参数单独使用。");
        }

        private static void TestFormalProductIdentityAndIcon()
        {
            System.Reflection.Assembly assembly = typeof(ConfigurationForm).Assembly;
            System.Reflection.AssemblyTitleAttribute title = (System.Reflection.AssemblyTitleAttribute)Attribute.GetCustomAttribute(
                assembly,
                typeof(System.Reflection.AssemblyTitleAttribute));
            System.Reflection.AssemblyProductAttribute product = (System.Reflection.AssemblyProductAttribute)Attribute.GetCustomAttribute(
                assembly,
                typeof(System.Reflection.AssemblyProductAttribute));
            Assert(title != null && title.Title == "屏幕清洁模式", "程序集标题必须使用正式产品名。");
            Assert(product != null && product.Product == "屏幕清洁模式", "程序集产品名必须使用正式产品名。");
            using (Icon icon = Icon.ExtractAssociatedIcon(assembly.Location))
            {
                Assert(icon != null, "正式应用必须嵌入 Windows 图标。");
                Assert(icon.Width >= 16 && icon.Height >= 16, "嵌入图标尺寸无效。");
            }
        }

        private static void TestDisplayTargetSelection()
        {
            DisplayTarget primary = new DisplayTarget("PRIMARY", new Rectangle(0, 0, 1920, 1080), true);
            DisplayTarget secondary = new DisplayTarget("SECONDARY", new Rectangle(1920, 0, 1280, 1024), false);
            Assert(DisplayTargetSelector.Select(new[] { primary, secondary }, new Point(2000, 200)) == secondary, "应选择光标所在显示器。");
            Assert(DisplayTargetSelector.Select(new[] { primary, secondary }, new Point(-500, -500)) == primary, "光标不在任何边界时应回退主屏。");

            DisplayTarget originalExternal = new DisplayTarget("DISPLAY1", new Rectangle(0, -1440, 2560, 1440), false, "MONITOR/XMI");
            DisplayTarget recycledInternal = new DisplayTarget("DISPLAY1", new Rectangle(0, 0, 2400, 1600), true, "MONITOR/SHP");
            Assert(
                DisplayTargetResolver.Resolve(new[] { recycledInternal }, originalExternal.DeviceName, originalExternal.StableIdentity) == null,
                "设备名被其他物理显示器复用时不得误认原目标。" );
            DisplayTarget reconnectedExternal = new DisplayTarget("DISPLAY2", new Rectangle(0, -1440, 2560, 1440), false, "MONITOR/XMI");
            Assert(
                DisplayTargetResolver.Resolve(new[] { recycledInternal, reconnectedExternal }, originalExternal.DeviceName, originalExternal.StableIdentity) == reconnectedExternal,
                "外接屏重连后应按稳定硬件标识恢复，即使设备名变化。" );
        }

        private static void TestInputMessagePolicy()
        {
            Assert(InputMessagePolicy.IsGestureMessage(NativeMethods.WM_GESTURE), "WM_GESTURE 必须被消费。");
            Assert(InputMessagePolicy.IsGestureMessage(NativeMethods.WM_GESTURENOTIFY), "WM_GESTURENOTIFY 必须刷新屏蔽策略。");
            Assert(InputMessagePolicy.IsPointerMessage(NativeMethods.WM_POINTERDOWN), "触摸按下必须被消费。");
            Assert(InputMessagePolicy.IsPointerMessage(NativeMethods.WM_POINTERHWHEEL), "指针滚轮必须被消费。");
            Assert(InputMessagePolicy.IsSuppressedMouseMessage(NativeMethods.WM_LBUTTONDBLCLK), "鼠标双击必须停留在清洁层。");
            Assert(InputMessagePolicy.IsSuppressedMouseMessage(NativeMethods.WM_CONTEXTMENU), "上下文菜单消息必须被清洁层消费。");
            Assert(!InputMessagePolicy.IsPointerMessage(NativeMethods.WM_DISPLAYCHANGE), "显示变化不得误判为输入。");
        }

        private static void TestIntroPresentationTiming()
        {
            Assert(IntroPresentation.Alpha(0) == 255, "进入时提示必须完全可见。");
            Assert(IntroPresentation.Alpha(4400) == 255, "淡出前提示必须保持可见。");
            int duringFade = IntroPresentation.Alpha(4700);
            Assert(duringFade > 0 && duringFade < 255, "最后 600ms 必须处于淡出过程。");
            Assert(IntroPresentation.Alpha(5000) == 0, "5 秒后中央提示必须隐藏。");
        }

        private static void TestInputAggregateCounters()
        {
            InputAggregateCounters counters = new InputAggregateCounters();
            counters.RecordPointer(NativeMethods.WM_POINTERDOWN, new PointerSnapshot { Id = 11, Type = PointerInputType.Touch });
            counters.RecordPointer(NativeMethods.WM_POINTERDOWN, new PointerSnapshot { Id = 12, Type = PointerInputType.Touch });
            counters.RecordPointer(NativeMethods.WM_POINTERUPDATE, new PointerSnapshot { Id = 11, Type = PointerInputType.Touch });
            counters.RecordPointer(NativeMethods.WM_POINTERUP, new PointerSnapshot { Id = 11, Type = PointerInputType.Touch });
            counters.RecordPointer(NativeMethods.WM_POINTERUP, new PointerSnapshot { Id = 12, Type = PointerInputType.Touch });
            counters.RecordPointer(NativeMethods.WM_POINTERDOWN, new PointerSnapshot { Id = 20, Type = PointerInputType.Pen });
            counters.RecordMouse();
            counters.RecordGesture();
            Assert(counters.TouchMessages == 5, "触摸消息分类计数错误。");
            Assert(counters.PenMessages == 1, "触控笔消息分类计数错误。");
            Assert(counters.MaximumActiveTouchPoints == 2, "最大并发触点数应为 2。");
            string details = counters.ToLogDetails();
            Assert(details.Contains("pointer_touch=5"), "日志缺少触摸计数。");
            Assert(details.Contains("pointer_pen=1"), "日志缺少触控笔计数。");
            Assert(details.Contains("max_active_touch_points=2"), "日志缺少最大触点数。");
            Assert(!details.Contains("pointer_id"), "汇总日志不得记录指针标识。");
        }

        private static void TestHoldToExitTracker()
        {
            HoldToExitTracker completed = new HoldToExitTracker();
            Assert(completed.Begin(1, true, 100), "首个触点在退出区内应开始计时。");
            Assert(completed.Progress(1600) > 0.49 && completed.Progress(1600) < 0.51, "1.5 秒进度应为 50%。");
            Assert(!completed.Advance(3099), "未满 3 秒不得完成。");
            Assert(completed.Advance(3100), "满 3 秒必须完成。");
            Assert(completed.IsCompleted && !completed.IsHolding, "完成后应离开计时态。");

            HoldToExitTracker earlyRelease = new HoldToExitTracker();
            Assert(earlyRelease.Begin(2, true, 0), "早释放场景启动失败。");
            Assert(!earlyRelease.End(2, true, false, 2999), "2.999 秒抬起不得退出。");
            Assert(earlyRelease.Progress(3000) == 0, "早释放后进度必须清零。");

            HoldToExitTracker movedOut = new HoldToExitTracker();
            Assert(movedOut.Begin(3, true, 0), "移出场景启动失败。");
            Assert(movedOut.Move(3, false), "移出区域必须中断。");
            Assert(!movedOut.Advance(5000), "移出后不得延续计时。");

            HoldToExitTracker multiple = new HoldToExitTracker();
            Assert(multiple.Begin(10, true, 0), "第一触点应开始计时。");
            Assert(!multiple.Begin(11, true, 500), "第二触点不得开启或加速计时。");
            Assert(!multiple.End(11, true, false, 2900), "第二触点抬起不得完成。");
            Assert(multiple.Advance(3000), "第一有效触点应独立完成。");

            HoldToExitTracker ordinaryFirst = new HoldToExitTracker();
            Assert(!ordinaryFirst.Begin(20, false, 0), "普通区域触点不得开始退出。");
            Assert(!ordinaryFirst.Begin(21, true, 100), "已有普通触点时，第二触点不得开始退出。");
            ordinaryFirst.End(20, false, false, 200);
            ordinaryFirst.End(21, true, false, 200);
            Assert(ordinaryFirst.Begin(22, true, 300), "所有触点抬起后新长按应可开始。");
            Assert(!ordinaryFirst.End(22, true, true, 4000), "取消事件不得触发退出。");
        }

        private static void TestCleaningRunMarker()
        {
            string stateDirectory = Path.Combine(Path.GetTempPath(), "ScreenCleaningWizard-M3-Marker-Tests", Guid.NewGuid().ToString("N"));
            FileCleaningRunMarker marker = new FileCleaningRunMarker(stateDirectory);

            Assert(!marker.ConsumePreviousAbnormalEnd(), "首次启动不得误报异常结束。");
            Assert(marker.TryMarkActive(), "进入清洁模式前必须能够写入活动标记。");
            Assert(File.Exists(marker.FilePath), "活动标记文件必须存在。");

            FileCleaningRunMarker restarted = new FileCleaningRunMarker(stateDirectory);
            Assert(restarted.ConsumePreviousAbnormalEnd(), "残留活动标记必须被识别为上次异常结束。");
            Assert(!File.Exists(marker.FilePath), "异常提示消费后应清除旧标记，避免重复提示。");
            Assert(!restarted.ConsumePreviousAbnormalEnd(), "同一异常标记只能提示一次。");

            Assert(marker.TryMarkActive(), "重新进入时应能再次写入标记。");
            Assert(marker.TryClear(), "正常退出必须清除活动标记。");
            Assert(!File.Exists(marker.FilePath), "正常退出后不得残留活动标记。");
        }

        private static void TestControllerSessionCloseLifecycle()
        {
            FakeLauncher normalLauncher = new FakeLauncher(true);
            ConfigurationController normalController = new ConfigurationController(normalLauncher);
            Assert(normalController.StartCleaningAsync().GetAwaiter().GetResult(), "正常会话应进入清洁中。");
            normalLauncher.LastSession.Close();
            Assert(normalController.State == ApplicationState.Configuring, "正常关闭后应回到配置中。");
            Assert(string.IsNullOrEmpty(normalController.ErrorMessage), "正常关闭不应显示错误。");

            FakeLauncher failedLauncher = new FakeLauncher(true);
            ConfigurationController failedController = new ConfigurationController(failedLauncher);
            Assert(failedController.StartCleaningAsync().GetAwaiter().GetResult(), "保护失败测试应先进入清洁中。");
            failedLauncher.LastSession.FailProtection();
            Assert(failedController.State == ApplicationState.Configuring, "保护失败必须安全回到配置中。");
            Assert(failedController.ErrorMessage == "清洁模式保护失效，已安全退出。", "保护失败提示不正确。");
        }

        private static void TestOverlayFormContract()
        {
            string logDirectory = CreateTestLogDirectory();
            DisplayTarget target = new DisplayTarget("TEST", new Rectangle(40, 60, 640, 480), true);
            FakeDisplayTargetService displays = new FakeDisplayTargetService(target);
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (CleaningOverlayForm form = new CleaningOverlayForm(CleaningConfiguration.Default, target, displays, new RecordingProtection(), log))
            {
                Assert(form.FormBorderStyle == FormBorderStyle.None, "清洁层必须无边框。");
                Assert(form.TopMost, "清洁层必须声明置顶。");
                Assert(!form.ShowInTaskbar, "清洁层不得创建额外任务栏按钮。");
                Assert(form.Bounds == target.Bounds, "清洁层初始边界必须匹配目标显示器。");
                Assert(form.BackColor == ThemePalette.Resolve(CleaningConfiguration.Default), "清洁层背景必须匹配配置。");
                Assert(form.ExitPlaceholderBounds.Width >= 64 && form.ExitPlaceholderBounds.Height >= 64, "退出占位有效区域不得小于 64×64。");
            }
        }

        private static void TestDisplayChangeTransientRecovery()
        {
            string logDirectory = CreateTestLogDirectory();
            DisplayTarget original = new DisplayTarget("TEST", new Rectangle(0, 0, 640, 480), true);
            DisplayTarget rotated = new DisplayTarget("TEST", new Rectangle(0, 0, 480, 640), true);
            TransientDisplayTargetService displays = new TransientDisplayTargetService(original, rotated);
            TransientDisplayProtection protection = new TransientDisplayProtection();
            using (StructuredLog log = new StructuredLog(logDirectory))
            using (CleaningOverlayForm form = new CleaningOverlayForm(
                CleaningConfiguration.Default,
                original,
                displays,
                protection,
                log))
            {
                form.StartSession();
                IntPtr resolution = new IntPtr((640 << 16) | 480);
                SendMessage(form.Handle, NativeMethods.WM_DISPLAYCHANGE, IntPtr.Zero, resolution);
                Application.DoEvents();

                Assert(form.IsActive, "首次显示器瞬态解析失败不得退出清洁模式。");
                Assert(form.Bounds == rotated.Bounds, "显示变化消息应立即按主屏新分辨率扩展覆盖边界。");

                Thread.Sleep(150);
                Application.DoEvents();
                Assert(form.IsActive, "显示器枚举稳定后清洁模式应保持活动。");
                Assert(form.Bounds == rotated.Bounds, "重试成功后边界必须匹配稳定后的目标显示器。");
                Assert(displays.ResolveCallCount >= 3, "必须实际经历首次失败和后续重试成功。");
                Assert(protection.ApplyCallCount >= 3, "显示切换期边界校验瞬态失败后必须重试保护。");
                form.Close();
            }
        }

        private static void TestLauncherFailureCleanup()
        {
            string logDirectory = CreateTestLogDirectory();
            DisplayTarget target = new DisplayTarget("TEST", new Rectangle(80, 80, 320, 240), true);
            using (StructuredLog log = new StructuredLog(logDirectory))
            {
                FileCleaningRunMarker marker = new FileCleaningRunMarker(Path.Combine(logDirectory, "state"));
                WinFormsCleaningSessionLauncher launcher = new WinFormsCleaningSessionLauncher(
                    log,
                    new FakeDisplayTargetService(target),
                    new ThrowingProtection(),
                    marker);
                CleaningStartResult result = launcher.StartAsync(CleaningConfiguration.Default).GetAwaiter().GetResult();
                Application.DoEvents();
                Assert(!result.Succeeded, "置顶保护初始化失败时不得宣称进入成功。");
                Assert(launcher.ActiveSessionCount == 0, "启动失败后不得残留清洁层会话。");
                Assert(!File.Exists(marker.FilePath), "启动失败必须清除清洁活动标记。");
            }
        }

        private static Control Find(Control root, string name)
        {
            Control[] matches = root.Controls.Find(name, true);
            Assert(matches.Length == 1, "未找到唯一控件：" + name);
            return matches[0];
        }

        private static void CaptureControl(Control control, string outputPath)
        {
            using (Bitmap bitmap = new Bitmap(control.Width, control.Height))
            {
                control.DrawToBitmap(bitmap, new Rectangle(Point.Empty, bitmap.Size));
                bitmap.Save(outputPath, System.Drawing.Imaging.ImageFormat.Png);
            }

            Assert(File.Exists(outputPath) && new FileInfo(outputPath).Length > 0, "界面截图证据未生成：" + outputPath);
        }

        private static string CreateTestLogDirectory()
        {
            string directory = Path.Combine(Path.GetTempPath(), "ScreenCleaningWizard-M1-Tests", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(directory);
            return directory;
        }

        private static void Run(string name, Action test)
        {
            test();
            passed++;
            Console.WriteLine("PASS {0}", name);
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException("Test failed: " + message);
        }

        private sealed class FakeLauncher : ICleaningSessionLauncher
        {
            private readonly bool succeed;

            public FakeLauncher(bool succeed)
            {
                this.succeed = succeed;
            }

            public int CallCount { get; private set; }
            public FakeSession LastSession { get; private set; }

            public Task<CleaningStartResult> StartAsync(CleaningConfiguration configuration)
            {
                CallCount++;
                if (!succeed) return Task.FromResult(CleaningStartResult.Failure());
                LastSession = new FakeSession();
                return Task.FromResult(CleaningStartResult.Success(LastSession));
            }
        }

        private sealed class RecordingConfigurationStore : ICleaningConfigurationStore
        {
            public string FilePath { get { return "recording://configuration"; } }
            public int SaveCount { get; private set; }
            public CleaningConfiguration SavedConfiguration { get; private set; }

            public ConfigurationLoadResult Load()
            {
                return new ConfigurationLoadResult(CleaningConfiguration.Default, ConfigurationLoadStatus.Missing);
            }

            public bool TrySave(CleaningConfiguration configuration)
            {
                SaveCount++;
                SavedConfiguration = configuration;
                return true;
            }
        }

        private sealed class FixedDeviceCapabilityService : IDeviceCapabilityService
        {
            public FixedDeviceCapabilityService(int maximumTouchPoints)
            {
                MaximumTouchPoints = maximumTouchPoints;
            }

            public int MaximumTouchPoints { get; private set; }
        }

        private sealed class FakeApplicationThemeSource : IApplicationThemeSource
        {
            public FakeApplicationThemeSource(EffectiveApplicationTheme current)
            {
                Current = current;
            }

            public event EventHandler Changed;

            public EffectiveApplicationTheme Current { get; private set; }
            public bool LastReadSucceeded { get { return true; } }

            public void Set(EffectiveApplicationTheme theme)
            {
                if (Current == theme) return;
                Current = theme;
                EventHandler handler = Changed;
                if (handler != null) handler(this, EventArgs.Empty);
            }
        }

        private sealed class RecordingNoTouchConfirmation : INoTouchConfirmationService
        {
            private readonly bool result;

            public RecordingNoTouchConfirmation(bool result)
            {
                this.result = result;
            }

            public int CallCount { get; private set; }

            public bool ConfirmContinue(IWin32Window owner)
            {
                CallCount++;
                return result;
            }
        }

        private sealed class FakeSession : ICleaningSession
        {
            public FakeSession()
            {
                IsActive = true;
            }

            public event EventHandler<CleaningSessionClosedEventArgs> SessionClosed;

            public bool IsActive { get; private set; }

            public void Close()
            {
                Raise(CleaningSessionCloseReason.UserRequested, null);
            }

            public void FailProtection()
            {
                Raise(CleaningSessionCloseReason.ProtectionLost, "清洁模式保护失效，已安全退出。");
            }

            private void Raise(CleaningSessionCloseReason reason, string message)
            {
                if (!IsActive) return;
                IsActive = false;
                EventHandler<CleaningSessionClosedEventArgs> handler = SessionClosed;
                if (handler != null) handler(this, new CleaningSessionClosedEventArgs(reason, message));
            }
        }

        private sealed class FakeDisplayTargetService : IDisplayTargetService
        {
            private readonly DisplayTarget target;

            public FakeDisplayTargetService(DisplayTarget target)
            {
                this.target = target;
            }

            public DisplayTarget SelectCurrent()
            {
                return target;
            }

            public bool TryResolve(string deviceName, string stableIdentity, out DisplayTarget resolved)
            {
                resolved = DisplayTargetResolver.Resolve(new[] { target }, deviceName, stableIdentity);
                return resolved != null;
            }
        }

        private sealed class TransientDisplayTargetService : IDisplayTargetService
        {
            private readonly DisplayTarget original;
            private readonly DisplayTarget rotated;

            public TransientDisplayTargetService(DisplayTarget original, DisplayTarget rotated)
            {
                this.original = original;
                this.rotated = rotated;
            }

            public int ResolveCallCount { get; private set; }

            public DisplayTarget SelectCurrent()
            {
                return original;
            }

            public bool TryResolve(string deviceName, string stableIdentity, out DisplayTarget resolved)
            {
                ResolveCallCount++;
                if (ResolveCallCount == 2)
                {
                    resolved = null;
                    return false;
                }

                resolved = ResolveCallCount >= 3 ? rotated : original;
                return true;
            }
        }

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern IntPtr SendMessage(IntPtr windowHandle, int message, IntPtr wParam, IntPtr lParam);

        private sealed class RecordingProtection : IOverlayProtection
        {
            public void Apply(IntPtr windowHandle, Rectangle bounds)
            {
            }
        }

        private sealed class TransientDisplayProtection : IOverlayProtection
        {
            public int ApplyCallCount { get; private set; }

            public void Apply(IntPtr windowHandle, Rectangle bounds)
            {
                ApplyCallCount++;
                if (ApplyCallCount == 2)
                {
                    throw new OverlayBoundsMismatchException("Injected display-transition bounds mismatch.");
                }
            }
        }

        private sealed class ThrowingProtection : IOverlayProtection
        {
            public void Apply(IntPtr windowHandle, Rectangle bounds)
            {
                throw new InvalidOperationException("Injected protection failure.");
            }
        }

        private sealed class FailAfterFirstProtection : IOverlayProtection
        {
            private readonly Win32OverlayProtection inner = new Win32OverlayProtection();
            private int callCount;

            public void Apply(IntPtr windowHandle, Rectangle bounds)
            {
                callCount++;
                if (callCount > 1) throw new InvalidOperationException("Injected active-session protection loss.");
                inner.Apply(windowHandle, bounds);
            }
        }
    }
}
