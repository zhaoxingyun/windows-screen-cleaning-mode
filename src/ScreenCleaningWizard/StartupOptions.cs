using System;
using System.Globalization;
using System.IO;

namespace ScreenCleaningWizard
{
    internal sealed class StartupOptions
    {
        private StartupOptions()
        {
            LogDirectory = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ScreenCleaningWizard",
                "logs");
            StateDirectory = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ScreenCleaningWizard",
                "state");
        }

        public int SmokeAutoCloseMilliseconds { get; private set; }
        public int AcceptanceAutoStartMilliseconds { get; private set; }
        public int? AcceptanceMaximumTouchPoints { get; private set; }
        public string LogDirectory { get; private set; }
        public string StateDirectory { get; private set; }
        public bool AutomationVisible { get; private set; }

        public static StartupOptions Parse(string[] args)
        {
            StartupOptions options = new StartupOptions();
            int index = 0;
            while (index < args.Length)
            {
                string key = args[index];
                if (index + 1 >= args.Length)
                {
                    throw new ArgumentException("参数缺少值：" + key);
                }

                string value = args[index + 1];
                if (key.Equals("--smoke-auto-close-ms", StringComparison.OrdinalIgnoreCase))
                {
                    int milliseconds;
                    if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out milliseconds) || milliseconds < 0)
                    {
                        throw new ArgumentException("--smoke-auto-close-ms 必须是非负整数。");
                    }

                    options.SmokeAutoCloseMilliseconds = milliseconds;
                }
                else if (key.Equals("--acceptance-auto-start-ms", StringComparison.OrdinalIgnoreCase))
                {
                    int milliseconds;
                    if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out milliseconds) || milliseconds < 100)
                    {
                        throw new ArgumentException("--acceptance-auto-start-ms 必须是不小于 100 的整数。");
                    }

                    options.AcceptanceAutoStartMilliseconds = milliseconds;
                }
                else if (key.Equals("--acceptance-max-touch-points", StringComparison.OrdinalIgnoreCase))
                {
                    int maximumTouchPoints;
                    if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out maximumTouchPoints)
                        || maximumTouchPoints < 0
                        || maximumTouchPoints > 256)
                    {
                        throw new ArgumentException("--acceptance-max-touch-points 必须是 0 到 256 的整数。");
                    }

                    options.AcceptanceMaximumTouchPoints = maximumTouchPoints;
                }
                else if (key.Equals("--log-dir", StringComparison.OrdinalIgnoreCase))
                {
                    if (string.IsNullOrWhiteSpace(value)) throw new ArgumentException("--log-dir 不能为空。");
                    options.LogDirectory = Path.GetFullPath(value);
                }
                else if (key.Equals("--state-dir", StringComparison.OrdinalIgnoreCase))
                {
                    if (string.IsNullOrWhiteSpace(value)) throw new ArgumentException("--state-dir 不能为空。");
                    options.StateDirectory = Path.GetFullPath(value);
                }
                else
                {
                    throw new ArgumentException("无法识别的参数：" + key);
                }

                index += 2;
            }

            if (options.AcceptanceMaximumTouchPoints.HasValue && options.AcceptanceAutoStartMilliseconds <= 0)
            {
                throw new ArgumentException("--acceptance-max-touch-points 仅可与 --acceptance-auto-start-ms 一起用于验收。");
            }

            return options;
        }

        public void ApplyExecutableDefault(string executablePath, bool noArguments)
        {
            if (!noArguments) return;
            string fileName = Path.GetFileNameWithoutExtension(executablePath);
            AutomationVisible = fileName.EndsWith(".Automation", StringComparison.OrdinalIgnoreCase);
        }
    }
}
