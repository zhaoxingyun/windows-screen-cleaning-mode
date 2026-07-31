using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Windows.Forms;

namespace ScreenCleaningWizard.M0
{
    internal enum PrototypeMode
    {
        Overlay,
        Recorder,
        SelfTest
    }

    internal enum BackgroundName
    {
        Black,
        White,
        Gray
    }

    internal enum BrightnessName
    {
        Low,
        Medium,
        High
    }

    internal sealed class PrototypeOptions
    {
        public PrototypeOptions()
        {
            Mode = PrototypeMode.Overlay;
            Background = BackgroundName.Black;
            Brightness = BrightnessName.Medium;
            ScreenSelector = "cursor";
            AutoCloseMilliseconds = 0;
            LogDirectory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "logs");
            AutomationVisible = false;
        }

        public PrototypeMode Mode { get; private set; }
        public BackgroundName Background { get; private set; }
        public BrightnessName Brightness { get; private set; }
        public string ScreenSelector { get; private set; }
        public int AutoCloseMilliseconds { get; private set; }
        public string LogDirectory { get; private set; }
        public bool AutomationVisible { get; private set; }

        public static PrototypeOptions Parse(string[] args)
        {
            PrototypeOptions result = new PrototypeOptions();
            Dictionary<string, string> values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

            int index = 0;
            while (index < args.Length)
            {
                string key = args[index];
                if (!key.StartsWith("--", StringComparison.Ordinal))
                {
                    throw new ArgumentException("无法识别的参数：" + key);
                }

                if (index + 1 >= args.Length)
                {
                    throw new ArgumentException("参数缺少值：" + key);
                }

                values[key.Substring(2)] = args[index + 1];
                index += 2;
            }

            string value;
            if (values.TryGetValue("mode", out value))
            {
                if (value.Equals("overlay", StringComparison.OrdinalIgnoreCase))
                {
                    result.Mode = PrototypeMode.Overlay;
                }
                else if (value.Equals("recorder", StringComparison.OrdinalIgnoreCase))
                {
                    result.Mode = PrototypeMode.Recorder;
                }
                else if (value.Equals("self-test", StringComparison.OrdinalIgnoreCase))
                {
                    result.Mode = PrototypeMode.SelfTest;
                }
                else
                {
                    throw new ArgumentException("--mode 仅支持 overlay、recorder 或 self-test。");
                }
            }

            if (values.TryGetValue("color", out value))
            {
                result.Background = ParseBackground(value);
            }

            if (values.TryGetValue("brightness", out value))
            {
                result.Brightness = ParseBrightness(value);
            }

            if (values.TryGetValue("screen", out value))
            {
                result.ScreenSelector = value.Trim();
                ValidateScreenSelector(result.ScreenSelector);
            }

            if (values.TryGetValue("auto-close-ms", out value))
            {
                int milliseconds;
                if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out milliseconds) || milliseconds < 0)
                {
                    throw new ArgumentException("--auto-close-ms 必须是大于或等于 0 的整数。");
                }

                result.AutoCloseMilliseconds = milliseconds;
            }

            if (values.TryGetValue("log-dir", out value))
            {
                if (string.IsNullOrWhiteSpace(value))
                {
                    throw new ArgumentException("--log-dir 不能为空。");
                }

                result.LogDirectory = Path.GetFullPath(value);
            }

            foreach (string key in values.Keys)
            {
                if (!key.Equals("mode", StringComparison.OrdinalIgnoreCase)
                    && !key.Equals("color", StringComparison.OrdinalIgnoreCase)
                    && !key.Equals("brightness", StringComparison.OrdinalIgnoreCase)
                    && !key.Equals("screen", StringComparison.OrdinalIgnoreCase)
                    && !key.Equals("auto-close-ms", StringComparison.OrdinalIgnoreCase)
                    && !key.Equals("log-dir", StringComparison.OrdinalIgnoreCase))
                {
                    throw new ArgumentException("无法识别的参数：--" + key);
                }
            }

            return result;
        }

        public Color ResolveBackgroundColor()
        {
            return ThemePalette.Resolve(Background, Brightness);
        }

        public void ApplyExecutableDefault(string executablePath, bool noArguments)
        {
            if (!noArguments)
            {
                return;
            }

            string fileName = Path.GetFileNameWithoutExtension(executablePath);
            if (fileName.EndsWith(".Recorder", StringComparison.OrdinalIgnoreCase))
            {
                Mode = PrototypeMode.Recorder;
            }
            else if (fileName.EndsWith(".Automation", StringComparison.OrdinalIgnoreCase))
            {
                Mode = PrototypeMode.Overlay;
                AutomationVisible = true;
            }
        }

        public Screen ResolveScreen()
        {
            if (ScreenSelector.Equals("primary", StringComparison.OrdinalIgnoreCase))
            {
                return Screen.PrimaryScreen;
            }

            if (ScreenSelector.Equals("cursor", StringComparison.OrdinalIgnoreCase))
            {
                return Screen.FromPoint(Cursor.Position);
            }

            int screenIndex = int.Parse(ScreenSelector, CultureInfo.InvariantCulture);
            Screen[] screens = Screen.AllScreens;
            if (screenIndex < 0 || screenIndex >= screens.Length)
            {
                throw new ArgumentOutOfRangeException("--screen", "显示器索引超出范围，当前显示器数量：" + screens.Length);
            }

            return screens[screenIndex];
        }

        private static BackgroundName ParseBackground(string value)
        {
            if (value.Equals("black", StringComparison.OrdinalIgnoreCase))
            {
                return BackgroundName.Black;
            }

            if (value.Equals("white", StringComparison.OrdinalIgnoreCase))
            {
                return BackgroundName.White;
            }

            if (value.Equals("gray", StringComparison.OrdinalIgnoreCase) || value.Equals("grey", StringComparison.OrdinalIgnoreCase))
            {
                return BackgroundName.Gray;
            }

            throw new ArgumentException("--color 仅支持 black、white 或 gray。");
        }

        private static BrightnessName ParseBrightness(string value)
        {
            if (value.Equals("low", StringComparison.OrdinalIgnoreCase))
            {
                return BrightnessName.Low;
            }

            if (value.Equals("medium", StringComparison.OrdinalIgnoreCase))
            {
                return BrightnessName.Medium;
            }

            if (value.Equals("high", StringComparison.OrdinalIgnoreCase))
            {
                return BrightnessName.High;
            }

            throw new ArgumentException("--brightness 仅支持 low、medium 或 high。");
        }

        private static void ValidateScreenSelector(string value)
        {
            if (value.Equals("primary", StringComparison.OrdinalIgnoreCase)
                || value.Equals("cursor", StringComparison.OrdinalIgnoreCase))
            {
                return;
            }

            int index;
            if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out index) || index < 0)
            {
                throw new ArgumentException("--screen 仅支持 cursor、primary 或非负显示器索引。");
            }
        }
    }
}
