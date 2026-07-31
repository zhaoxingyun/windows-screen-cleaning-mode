using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace ScreenCleaningWizard.Setup
{
    internal static class Program
    {
        private const string ProductKey = "ScreenCleaningWizard";
        private const string ProductDisplayName = "屏幕清洁模式";
        private const string Version = "0.1.0.0";
        private const string ApplicationFileName = "ScreenCleaningWizard.exe";
        private const string ConfigurationFileName = "ScreenCleaningWizard.exe.config";
        private const string SetupFileName = "ScreenCleaningWizard.Setup.exe";
        private const string ApplicationResourceName = "ScreenCleaningWizard.Payload.exe";
        private const string ConfigurationResourceName = "ScreenCleaningWizard.Payload.config";
        private static InstallerLog log;

        [STAThread]
        private static int Main(string[] args)
        {
            SetupOptions options;
            try
            {
                options = SetupOptions.Parse(args);
            }
            catch (Exception exception)
            {
                ShowError(false, "安装参数无效：" + exception.Message);
                return 2;
            }

            try
            {
                log = new InstallerLog();
                if (options.Cleanup)
                {
                    return CleanupInstalledFiles(options);
                }

                if (options.Uninstall)
                {
                    return BeginUninstall(options.Silent);
                }

                return Install(options.Silent);
            }
            catch (Exception exception)
            {
                if (log != null) log.Write("operation_failed", "type=" + exception.GetType().Name);
                ShowError(options.Silent, "操作失败，请关闭正在运行的屏幕清洁模式后重试。\n\n" + exception.Message);
                return 1;
            }
            finally
            {
                if (log != null) log.Dispose();
            }
        }

        private static int Install(bool silent)
        {
            EnsureSupportedOperatingSystem();
            EnsureApplicationIsNotRunning();
            string installDirectory = InstallDirectory();
            Directory.CreateDirectory(installDirectory);
            log.Write("install_started", "mode=per_user;version=" + Version);

            WriteEmbeddedFile(ApplicationResourceName, Path.Combine(installDirectory, ApplicationFileName));
            WriteEmbeddedFile(ConfigurationResourceName, Path.Combine(installDirectory, ConfigurationFileName));

            string installedSetupPath = Path.Combine(installDirectory, SetupFileName);
            string currentSetupPath = Path.GetFullPath(Application.ExecutablePath);
            if (!PathsEqual(currentSetupPath, installedSetupPath))
            {
                File.Copy(currentSetupPath, installedSetupPath + ".new", true);
                ReplaceFile(installedSetupPath + ".new", installedSetupPath);
            }

            CreateStartMenuShortcut(Path.Combine(installDirectory, ApplicationFileName));
            WriteUninstallRegistration(installDirectory, installedSetupPath);
            log.Write("install_completed", "version=" + Version + ";files=3;shortcut=created;registry=created");
            if (!silent)
            {
                MessageBox.Show(
                    "屏幕清洁模式已安装到当前用户。",
                    ProductDisplayName,
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Information);
            }

            return 0;
        }

        private static int BeginUninstall(bool silent)
        {
            EnsureApplicationIsNotRunning();
            string installDirectory = InstallDirectory();
            string currentSetupPath = Path.GetFullPath(Application.ExecutablePath);
            string installedSetupPath = Path.Combine(installDirectory, SetupFileName);
            log.Write("uninstall_started", "mode=per_user");

            if (!File.Exists(installedSetupPath) && !Directory.Exists(installDirectory))
            {
                RemoveRegistrationAndShortcut();
                log.Write("uninstall_completed", "status=already_absent");
                return 0;
            }

            if (!PathsEqual(currentSetupPath, installedSetupPath))
            {
                SetupOptions directCleanup = new SetupOptions
                {
                    Cleanup = true,
                    ParentProcessId = 0,
                    Silent = silent
                };
                return CleanupInstalledFiles(directCleanup);
            }

            string helperPath = Path.Combine(
                Path.GetTempPath(),
                "ScreenCleaningWizard-Uninstall-" + Guid.NewGuid().ToString("N") + ".exe");
            File.Copy(currentSetupPath, helperPath, true);
            ProcessStartInfo startInfo = new ProcessStartInfo
            {
                FileName = helperPath,
                Arguments = "--cleanup --parent-pid " + Process.GetCurrentProcess().Id.ToString(CultureInfo.InvariantCulture) + " --silent",
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            Process.Start(startInfo);
            log.Write("uninstall_cleanup_spawned", "helper=temporary_copy");
            return 0;
        }

        private static int CleanupInstalledFiles(SetupOptions options)
        {
            if (options.ParentProcessId > 0)
            {
                try
                {
                    Process parent = Process.GetProcessById(options.ParentProcessId);
                    parent.WaitForExit(15000);
                }
                catch (ArgumentException)
                {
                    // The installed uninstaller has already exited.
                }
            }

            EnsureApplicationIsNotRunning();
            string installDirectory = InstallDirectory();
            RemoveRegistrationAndShortcut();
            foreach (string fileName in new[]
            {
                ApplicationFileName,
                ConfigurationFileName,
                SetupFileName,
                ApplicationFileName + ".pdb",
                SetupFileName + ".pdb"
            })
            {
                string path = Path.Combine(installDirectory, fileName);
                if (File.Exists(path)) File.Delete(path);
            }

            if (Directory.Exists(installDirectory)
                && Directory.GetFileSystemEntries(installDirectory).Length == 0)
            {
                Directory.Delete(installDirectory, false);
            }

            bool directoryRemoved = !Directory.Exists(installDirectory);
            log.Write("uninstall_completed", "directory_removed=" + directoryRemoved.ToString().ToLowerInvariant());
            ScheduleTemporaryHelperDeletion();
            return directoryRemoved ? 0 : 3;
        }

        private static void WriteEmbeddedFile(string resourceName, string destinationPath)
        {
            Assembly assembly = Assembly.GetExecutingAssembly();
            using (Stream source = assembly.GetManifestResourceStream(resourceName))
            {
                if (source == null) throw new InvalidOperationException("安装资源缺失：" + resourceName);
                string temporaryPath = destinationPath + ".new";
                using (FileStream destination = new FileStream(temporaryPath, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    source.CopyTo(destination);
                    destination.Flush(true);
                }
                ReplaceFile(temporaryPath, destinationPath);
            }
        }

        private static void ReplaceFile(string temporaryPath, string destinationPath)
        {
            if (File.Exists(destinationPath)) File.Delete(destinationPath);
            File.Move(temporaryPath, destinationPath);
        }

        private static void WriteUninstallRegistration(string installDirectory, string installedSetupPath)
        {
            using (RegistryKey root = OpenCurrentUserRegistryRoot())
            using (RegistryKey key = root.CreateSubKey(UninstallRegistryPath()))
            {
                if (key == null) throw new InvalidOperationException("无法创建当前用户卸载信息。");
                key.SetValue("DisplayName", ProductDisplayName, RegistryValueKind.String);
                key.SetValue("DisplayVersion", Version, RegistryValueKind.String);
                key.SetValue("Publisher", "Screen Cleaning Wizard", RegistryValueKind.String);
                key.SetValue("InstallLocation", installDirectory, RegistryValueKind.String);
                key.SetValue("DisplayIcon", Path.Combine(installDirectory, ApplicationFileName), RegistryValueKind.String);
                key.SetValue("UninstallString", Quote(installedSetupPath) + " --uninstall", RegistryValueKind.String);
                key.SetValue("QuietUninstallString", Quote(installedSetupPath) + " --uninstall --silent", RegistryValueKind.String);
                key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                long sizeBytes = new FileInfo(Path.Combine(installDirectory, ApplicationFileName)).Length
                    + new FileInfo(Path.Combine(installDirectory, ConfigurationFileName)).Length
                    + new FileInfo(installedSetupPath).Length;
                key.SetValue("EstimatedSize", (int)Math.Ceiling(sizeBytes / 1024.0), RegistryValueKind.DWord);
            }
        }

        private static void CreateStartMenuShortcut(string targetPath)
        {
            string shortcutPath = ShortcutPath();
            Directory.CreateDirectory(Path.GetDirectoryName(shortcutPath));
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) throw new InvalidOperationException("系统不支持创建开始菜单快捷方式。");
            object shell = null;
            object shortcut = null;
            try
            {
                shell = Activator.CreateInstance(shellType);
                shortcut = shellType.InvokeMember(
                    "CreateShortcut",
                    BindingFlags.InvokeMethod,
                    null,
                    shell,
                    new object[] { shortcutPath });
                Type shortcutType = shortcut.GetType();
                shortcutType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath });
                shortcutType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { Path.GetDirectoryName(targetPath) });
                shortcutType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { ProductDisplayName });
                shortcutType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath + ",0" });
                shortcutType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut)) Marshal.FinalReleaseComObject(shortcut);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }

        private static void RemoveRegistrationAndShortcut()
        {
            using (RegistryKey root = OpenCurrentUserRegistryRoot())
            {
                root.DeleteSubKeyTree(UninstallRegistryPath(), false);
            }
            string shortcutPath = ShortcutPath();
            if (File.Exists(shortcutPath)) File.Delete(shortcutPath);
        }

        private static RegistryKey OpenCurrentUserRegistryRoot()
        {
            RegistryView view = Environment.Is64BitOperatingSystem ? RegistryView.Registry64 : RegistryView.Registry32;
            return RegistryKey.OpenBaseKey(RegistryHive.CurrentUser, view);
        }

        private static void EnsureApplicationIsNotRunning()
        {
            if (Process.GetProcessesByName("ScreenCleaningWizard").Length > 0)
            {
                throw new InvalidOperationException("屏幕清洁模式正在运行。");
            }
        }

        private static void EnsureSupportedOperatingSystem()
        {
            System.Version version = Environment.OSVersion.Version;
            if (!Environment.Is64BitOperatingSystem || version.Major < 10 || version.Build < 26100)
            {
                throw new PlatformNotSupportedException("需要 Windows 11 24H2（Build 26100）或更高版本的 64 位系统。");
            }
        }

        private static void ScheduleTemporaryHelperDeletion()
        {
            string currentPath = Path.GetFullPath(Application.ExecutablePath);
            if (PathsEqual(currentPath, Path.Combine(InstallDirectory(), SetupFileName))) return;
            if (!Path.GetFileName(currentPath).StartsWith("ScreenCleaningWizard-Uninstall-", StringComparison.OrdinalIgnoreCase)) return;

            string escapedPath = currentPath.Replace("'", "''");
            ProcessStartInfo startInfo = new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell\\v1.0\\powershell.exe"),
                Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -Command \"Wait-Process -Id "
                    + Process.GetCurrentProcess().Id.ToString(CultureInfo.InvariantCulture)
                    + " -ErrorAction SilentlyContinue; Remove-Item -LiteralPath '" + escapedPath + "' -Force -ErrorAction SilentlyContinue\"",
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            Process.Start(startInfo);
        }

        private static string InstallDirectory()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", ProductKey);
        }

        private static string ShortcutPath()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "屏幕清洁模式.lnk");
        }

        private static string UninstallRegistryPath()
        {
            return @"Software\Microsoft\Windows\CurrentVersion\Uninstall\" + ProductKey;
        }

        private static string Quote(string value)
        {
            return "\"" + value + "\"";
        }

        private static bool PathsEqual(string left, string right)
        {
            return string.Equals(Path.GetFullPath(left).TrimEnd(Path.DirectorySeparatorChar),
                Path.GetFullPath(right).TrimEnd(Path.DirectorySeparatorChar),
                StringComparison.OrdinalIgnoreCase);
        }

        private static void ShowError(bool silent, string message)
        {
            if (silent) return;
            MessageBox.Show(message, ProductDisplayName, MessageBoxButtons.OK, MessageBoxIcon.Error);
        }

        private sealed class SetupOptions
        {
            public bool Uninstall { get; set; }
            public bool Cleanup { get; set; }
            public bool Silent { get; set; }
            public int ParentProcessId { get; set; }

            public static SetupOptions Parse(string[] args)
            {
                SetupOptions options = new SetupOptions();
                for (int index = 0; index < args.Length; index++)
                {
                    string argument = args[index];
                    if (argument.Equals("--uninstall", StringComparison.OrdinalIgnoreCase)) options.Uninstall = true;
                    else if (argument.Equals("--cleanup", StringComparison.OrdinalIgnoreCase)) options.Cleanup = true;
                    else if (argument.Equals("--silent", StringComparison.OrdinalIgnoreCase)) options.Silent = true;
                    else if (argument.Equals("--parent-pid", StringComparison.OrdinalIgnoreCase))
                    {
                        int processId;
                        if (++index >= args.Length || !int.TryParse(args[index], NumberStyles.None, CultureInfo.InvariantCulture, out processId) || processId < 0)
                        {
                            throw new ArgumentException("--parent-pid 必须为非负整数。");
                        }
                        options.ParentProcessId = processId;
                    }
                    else throw new ArgumentException("无法识别的参数：" + argument);
                }

                if (options.Uninstall && options.Cleanup) throw new ArgumentException("不能同时指定卸载和清理模式。");
                if (options.ParentProcessId > 0 && !options.Cleanup) throw new ArgumentException("--parent-pid 仅用于清理模式。");
                return options;
            }
        }

        private sealed class InstallerLog : IDisposable
        {
            private readonly StreamWriter writer;
            private readonly Stopwatch stopwatch = Stopwatch.StartNew();

            public InstallerLog()
            {
                string directory = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    ProductKey,
                    "installer-logs");
                Directory.CreateDirectory(directory);
                string path = Path.Combine(directory, "installer-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff") + "-" + Process.GetCurrentProcess().Id + ".csv");
                writer = new StreamWriter(path, false, new System.Text.UTF8Encoding(false));
                writer.WriteLine("utc_time,elapsed_ms,event_name,details");
                writer.Flush();
            }

            public void Write(string eventName, string details)
            {
                writer.WriteLine("{0},{1},{2},{3}", DateTime.UtcNow.ToString("O"), stopwatch.ElapsedMilliseconds, Escape(eventName), Escape(details));
                writer.Flush();
            }

            public void Dispose()
            {
                stopwatch.Stop();
                writer.Dispose();
            }

            private static string Escape(string value)
            {
                return "\"" + (value ?? string.Empty).Replace("\"", "\"\"") + "\"";
            }
        }
    }
}
