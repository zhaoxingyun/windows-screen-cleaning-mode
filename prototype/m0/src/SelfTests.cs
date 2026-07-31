using System;
using System.Drawing;
using System.IO;

namespace ScreenCleaningWizard.M0
{
    internal static class SelfTests
    {
        public static int Run(PrototypeOptions options)
        {
            using (PrototypeLog log = new PrototypeLog(options.LogDirectory, "self-test"))
            {
                TestHoldCompletion();
                log.Write("self-test", "hold_completion_passed", string.Empty);

                TestHoldCancellationAndPointerOwnership();
                log.Write("self-test", "hold_cancellation_passed", string.Empty);

                TestOptions();
                log.Write("self-test", "options_passed", string.Empty);

                TestExecutableDefaults();
                log.Write("self-test", "executable_defaults_passed", string.Empty);

                TestThemes();
                log.Write("self-test", "themes_passed", string.Empty);

                TestGestureBlockingPolicy();
                log.Write("self-test", "gesture_blocking_policy_passed", string.Empty);

                TestLog(log.FilePath);
                log.Write("self-test", "all_tests_passed", "count=7");
            }

            return 0;
        }

        private static void TestHoldCompletion()
        {
            HoldToExitTracker tracker = new HoldToExitTracker(3000);
            Assert(tracker.Begin(7, 100), "首次触点应成功开始计时。");
            Assert(!tracker.IsComplete(3099), "不足 3000 ms 不应完成。");
            Assert(Math.Abs(tracker.Progress(1600) - 0.5) < 0.001, "1500 ms 的进度应为 0.5。");
            Assert(tracker.IsComplete(3100), "达到 3000 ms 应完成。");
            Assert(Math.Abs(tracker.Progress(4000) - 1.0) < 0.001, "进度不得超过 1。");
        }

        private static void TestHoldCancellationAndPointerOwnership()
        {
            HoldToExitTracker tracker = new HoldToExitTracker(3000);
            Assert(tracker.Begin(11, 0), "首个触点应开始计时。");
            Assert(!tracker.Begin(12, 500), "第二触点不得接管计时。");
            tracker.End(12);
            Assert(tracker.IsActive, "结束非活动触点不得取消当前计时。");
            tracker.Update(11, false);
            Assert(!tracker.IsActive, "活动触点移出区域应取消计时。");
            Assert(tracker.Progress(5000) == 0.0, "取消后进度应清零。");
        }

        private static void TestOptions()
        {
            PrototypeOptions parsed = PrototypeOptions.Parse(new string[]
            {
                "--mode", "overlay",
                "--color", "gray",
                "--brightness", "high",
                "--screen", "primary",
                "--auto-close-ms", "900"
            });

            Assert(parsed.Mode == PrototypeMode.Overlay, "模式解析错误。");
            Assert(parsed.Background == BackgroundName.Gray, "颜色解析错误。");
            Assert(parsed.Brightness == BrightnessName.High, "亮度解析错误。");
            Assert(parsed.AutoCloseMilliseconds == 900, "自动关闭时间解析错误。");

            bool threw = false;
            try
            {
                PrototypeOptions.Parse(new string[] { "--unknown", "value" });
            }
            catch (ArgumentException)
            {
                threw = true;
            }

            Assert(threw, "未知参数必须被拒绝。");
        }

        private static void TestThemes()
        {
            foreach (BackgroundName background in Enum.GetValues(typeof(BackgroundName)))
            {
                Color low = ThemePalette.Resolve(background, BrightnessName.Low);
                Color medium = ThemePalette.Resolve(background, BrightnessName.Medium);
                Color high = ThemePalette.Resolve(background, BrightnessName.High);
                Assert(low.R < medium.R && medium.R < high.R, background + " 的三档亮度必须严格递增。");
                Assert(ThemePalette.Contrast(low) != Color.Transparent, "必须提供对比色。");
            }
        }

        private static void TestExecutableDefaults()
        {
            PrototypeOptions recorder = PrototypeOptions.Parse(new string[0]);
            recorder.ApplyExecutableDefault("C:\\prototype\\ScreenCleaningWizard.M0.Recorder.exe", true);
            Assert(recorder.Mode == PrototypeMode.Recorder, "Recorder 文件名应选择记录器模式。");

            PrototypeOptions overlay = PrototypeOptions.Parse(new string[0]);
            overlay.ApplyExecutableDefault("C:\\prototype\\ScreenCleaningWizard.M0.exe", true);
            Assert(overlay.Mode == PrototypeMode.Overlay, "主程序文件名应保持清洁层模式。");

            PrototypeOptions automation = PrototypeOptions.Parse(new string[0]);
            automation.ApplyExecutableDefault("C:\\prototype\\ScreenCleaningWizard.M0.Automation.exe", true);
            Assert(automation.Mode == PrototypeMode.Overlay && automation.AutomationVisible, "Automation 文件名应选择可枚举清洁层模式。");
        }

        private static void TestGestureBlockingPolicy()
        {
            Assert(OverlayForm.IsGestureMessage(NativeMethods.WM_GESTURE), "WM_GESTURE 必须由清洁层消费。");
            Assert(OverlayForm.IsGestureMessage(NativeMethods.WM_GESTURENOTIFY), "WM_GESTURENOTIFY 必须重新应用手势屏蔽配置。");
            Assert(!OverlayForm.IsGestureMessage(NativeMethods.WM_POINTERDOWN), "普通指针消息不得误判为手势协议消息。");
        }

        private static void TestLog(string currentLogPath)
        {
            Assert(!string.IsNullOrWhiteSpace(currentLogPath), "日志路径不能为空。");
            Assert(Path.GetExtension(currentLogPath).Equals(".csv", StringComparison.OrdinalIgnoreCase), "日志扩展名必须是 CSV。");
            Assert(Directory.Exists(Path.GetDirectoryName(currentLogPath)), "日志目录必须存在。");
        }

        private static void Assert(bool condition, string message)
        {
            if (!condition)
            {
                throw new InvalidOperationException("SelfTest failed: " + message);
            }
        }
    }
}
