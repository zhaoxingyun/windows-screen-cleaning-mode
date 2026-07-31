using System;
using System.IO;
using System.Windows.Forms;

namespace ScreenCleaningWizard.M0
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                PrototypeOptions options = PrototypeOptions.Parse(args);
                options.ApplyExecutableDefault(Application.ExecutablePath, args.Length == 0);
                if (options.Mode == PrototypeMode.SelfTest)
                {
                    return SelfTests.Run(options);
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                if (options.Mode == PrototypeMode.Recorder)
                {
                    Application.Run(new InputRecorderForm(options));
                }
                else
                {
                    Application.Run(new OverlayForm(options));
                }

                return 0;
            }
            catch (Exception exception)
            {
                WriteFatalError(exception);
                return 1;
            }
        }

        private static void WriteFatalError(Exception exception)
        {
            string message = exception.ToString();
            try
            {
                string directory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "logs");
                Directory.CreateDirectory(directory);
                string path = Path.Combine(directory, "fatal-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff") + ".log");
                File.WriteAllText(path, message);
            }
            catch
            {
                // The process must still terminate safely if the fallback log cannot be written.
            }

            try
            {
                MessageBox.Show(
                    "M0 技术原型启动失败。详细信息已写入日志。\r\n\r\n" + exception.Message,
                    "屏幕清洁向导 M0",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
            }
            catch
            {
                // Do not allow error UI failures to keep an overlay process alive.
            }
        }
    }
}
