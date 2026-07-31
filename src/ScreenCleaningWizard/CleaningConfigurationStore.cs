using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace ScreenCleaningWizard
{
    internal enum ConfigurationLoadStatus
    {
        Loaded,
        Migrated,
        Missing,
        Invalid,
        UnsupportedVersion,
        ReadFailed
    }

    internal sealed class ConfigurationLoadResult
    {
        public ConfigurationLoadResult(CleaningConfiguration configuration, ConfigurationLoadStatus status)
        {
            if (configuration == null) throw new ArgumentNullException("configuration");
            Configuration = configuration;
            Status = status;
        }

        public CleaningConfiguration Configuration { get; private set; }
        public ConfigurationLoadStatus Status { get; private set; }
    }

    internal interface ICleaningConfigurationStore
    {
        string FilePath { get; }
        ConfigurationLoadResult Load();
        bool TrySave(CleaningConfiguration configuration);
    }

    internal sealed class NullCleaningConfigurationStore : ICleaningConfigurationStore
    {
        public static readonly NullCleaningConfigurationStore Instance = new NullCleaningConfigurationStore();

        private NullCleaningConfigurationStore()
        {
        }

        public string FilePath { get { return string.Empty; } }

        public ConfigurationLoadResult Load()
        {
            return new ConfigurationLoadResult(CleaningConfiguration.Default, ConfigurationLoadStatus.Missing);
        }

        public bool TrySave(CleaningConfiguration configuration)
        {
            return true;
        }
    }

    internal sealed class FileCleaningConfigurationStore : ICleaningConfigurationStore
    {
        private const int CurrentVersion = 2;
        private readonly JavaScriptSerializer serializer = new JavaScriptSerializer();

        public FileCleaningConfigurationStore(string stateDirectory)
        {
            if (string.IsNullOrWhiteSpace(stateDirectory)) throw new ArgumentException("状态目录不能为空。", "stateDirectory");
            FilePath = Path.Combine(Path.GetFullPath(stateDirectory), "configuration.json");
        }

        public string FilePath { get; private set; }

        public ConfigurationLoadResult Load()
        {
            if (!File.Exists(FilePath)) return Fallback(ConfigurationLoadStatus.Missing);

            string content;
            try
            {
                content = File.ReadAllText(FilePath, Encoding.UTF8);
            }
            catch
            {
                return Fallback(ConfigurationLoadStatus.ReadFailed);
            }

            try
            {
                Dictionary<string, object> payload = serializer.Deserialize<Dictionary<string, object>>(content);
                if (payload == null) return Fallback(ConfigurationLoadStatus.Invalid);

                int version;
                if (!TryReadInteger(payload, "version", out version)) return Fallback(ConfigurationLoadStatus.Invalid);
                if (version < 1 || version > CurrentVersion) return Fallback(ConfigurationLoadStatus.UnsupportedVersion);

                string backgroundText;
                string brightnessText;
                if (!TryReadString(payload, "background", out backgroundText)
                    || !TryReadString(payload, "brightness", out brightnessText))
                {
                    return Fallback(ConfigurationLoadStatus.Invalid);
                }

                BackgroundColorOption background;
                BackgroundBrightnessOption brightness;
                if (!Enum.TryParse(backgroundText, false, out background)
                    || !Enum.IsDefined(typeof(BackgroundColorOption), background)
                    || !Enum.TryParse(brightnessText, false, out brightness)
                    || !Enum.IsDefined(typeof(BackgroundBrightnessOption), brightness))
                {
                    return Fallback(ConfigurationLoadStatus.Invalid);
                }

                ApplicationThemePreference applicationTheme = ApplicationThemePreference.System;
                ConfigurationLoadStatus status = version == CurrentVersion
                    ? ConfigurationLoadStatus.Loaded
                    : ConfigurationLoadStatus.Migrated;
                string themeText;
                if (version == CurrentVersion
                    && TryReadString(payload, "applicationTheme", out themeText))
                {
                    ApplicationThemePreference parsedTheme;
                    if (Enum.TryParse(themeText, false, out parsedTheme)
                        && Enum.IsDefined(typeof(ApplicationThemePreference), parsedTheme))
                    {
                        applicationTheme = parsedTheme;
                    }
                    else
                    {
                        status = ConfigurationLoadStatus.Migrated;
                    }
                }
                else if (version == CurrentVersion)
                {
                    status = ConfigurationLoadStatus.Migrated;
                }

                return new ConfigurationLoadResult(
                    new CleaningConfiguration(background, brightness, applicationTheme),
                    status);
            }
            catch
            {
                return Fallback(ConfigurationLoadStatus.Invalid);
            }
        }

        public bool TrySave(CleaningConfiguration configuration)
        {
            if (configuration == null) throw new ArgumentNullException("configuration");
            string temporaryPath = FilePath + ".tmp-" + Guid.NewGuid().ToString("N");
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(FilePath));
                Dictionary<string, object> payload = new Dictionary<string, object>(StringComparer.Ordinal)
                {
                    { "version", CurrentVersion },
                    { "background", configuration.Background.ToString() },
                    { "brightness", configuration.Brightness.ToString() },
                    { "applicationTheme", configuration.ApplicationTheme.ToString() }
                };
                File.WriteAllText(temporaryPath, serializer.Serialize(payload), new UTF8Encoding(false));
                if (File.Exists(FilePath))
                {
                    File.Replace(temporaryPath, FilePath, null);
                }
                else
                {
                    File.Move(temporaryPath, FilePath);
                }

                return true;
            }
            catch
            {
                return false;
            }
            finally
            {
                try
                {
                    if (File.Exists(temporaryPath)) File.Delete(temporaryPath);
                }
                catch
                {
                    // A failed cleanup must not change the save result or application state.
                }
            }
        }

        private static ConfigurationLoadResult Fallback(ConfigurationLoadStatus status)
        {
            return new ConfigurationLoadResult(CleaningConfiguration.Default, status);
        }

        private static bool TryReadInteger(IDictionary<string, object> payload, string key, out int value)
        {
            value = 0;
            object raw;
            if (!payload.TryGetValue(key, out raw) || raw == null) return false;
            return int.TryParse(Convert.ToString(raw, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out value);
        }

        private static bool TryReadString(IDictionary<string, object> payload, string key, out string value)
        {
            value = null;
            object raw;
            if (!payload.TryGetValue(key, out raw) || raw == null) return false;
            value = raw as string;
            return !string.IsNullOrWhiteSpace(value);
        }
    }
}
