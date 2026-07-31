using System;
using System.IO;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                StartupOptions options = StartupOptions.Parse(args);
                options.ApplyExecutableDefault(Application.ExecutablePath, args.Length == 0);
                if (!OperatingSystemPolicy.IsTechnicallySupported(Environment.OSVersion.Version, Environment.Is64BitOperatingSystem))
                {
                    MessageBox.Show(
                        "屏幕清洁模式需要 Windows 11 24H2（Build 26100）或更高版本的 64 位系统。",
                        "系统版本不受支持",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Warning);
                    return 2;
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                FileCleaningRunMarker runMarker = new FileCleaningRunMarker(options.StateDirectory);
                bool previousCleaningEndedAbnormally = runMarker.ConsumePreviousAbnormalEnd();
                using (StructuredLog log = new StructuredLog(options.LogDirectory))
                {
                    if (previousCleaningEndedAbnormally)
                    {
                        log.Write(
                            "recovery",
                            "previous_cleaning_abnormal_end_detected",
                            ApplicationState.Configuring,
                            "file=" + Path.GetFileName(runMarker.FilePath));
                    }

                    FileCleaningConfigurationStore configurationStore = new FileCleaningConfigurationStore(options.StateDirectory);
                    ConfigurationLoadResult loadResult = configurationStore.Load();
                    log.Write(
                        "configuration",
                        loadResult.Status == ConfigurationLoadStatus.Loaded || loadResult.Status == ConfigurationLoadStatus.Migrated
                            ? "configuration_loaded"
                            : "configuration_defaulted",
                        ApplicationState.Configuring,
                        "status=" + loadResult.Status + ";file=" + Path.GetFileName(configurationStore.FilePath));
                    if (loadResult.Status == ConfigurationLoadStatus.Migrated)
                    {
                        bool migrationSaved = configurationStore.TrySave(loadResult.Configuration);
                        log.Write(
                            "configuration",
                            migrationSaved ? "configuration_migrated" : "configuration_migration_save_failed",
                            ApplicationState.Configuring,
                            "version=2;file=" + Path.GetFileName(configurationStore.FilePath));
                    }

                    ConfigurationController controller = new ConfigurationController(
                        new WinFormsCleaningSessionLauncher(log, runMarker, options.AutomationVisible),
                        loadResult.Configuration,
                        configurationStore);
                    IDeviceCapabilityService deviceCapabilities = null;
                    if (options.AcceptanceMaximumTouchPoints.HasValue)
                    {
                        deviceCapabilities = new FixedDeviceCapabilityService(options.AcceptanceMaximumTouchPoints.Value);
                        log.Write(
                            "device",
                            "acceptance_touch_override_enabled",
                            controller.State,
                            "maximum_touch_points=" + options.AcceptanceMaximumTouchPoints.Value);
                    }
                    log.Write("application", "app_started", controller.State, "build=" + Environment.OSVersion.Version.Build);
                    using (WindowsApplicationThemeSource themeSource = new WindowsApplicationThemeSource())
                    {
                        if (!themeSource.LastReadSucceeded)
                        {
                            log.Write(
                                "theme",
                                "system_theme_read_failed",
                                controller.State,
                                "fallback=Light");
                        }

                        Application.Run(new ConfigurationForm(
                            controller,
                            log,
                            options.SmokeAutoCloseMilliseconds,
                            previousCleaningEndedAbnormally
                                ? "上次清洁模式未正常结束，当前触摸操作不受影响。"
                                : null,
                            options.AcceptanceAutoStartMilliseconds,
                            deviceCapabilities,
                            null,
                            themeSource));
                    }
                }

                return 0;
            }
            catch (Exception exception)
            {
                WriteFatal(exception);
                return 1;
            }
        }

        private static void WriteFatal(Exception exception)
        {
            try
            {
                string directory = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "ScreenCleaningWizard",
                    "logs");
                Directory.CreateDirectory(directory);
                File.WriteAllText(Path.Combine(directory, "fatal-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff") + ".log"), exception.ToString());
            }
            catch
            {
                // Fatal logging must never keep the application process alive.
            }

            try
            {
                MessageBox.Show("屏幕清洁模式启动失败，请重试。", "启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            catch
            {
                // No further recovery is possible if the error UI also fails.
            }
        }
    }
}
