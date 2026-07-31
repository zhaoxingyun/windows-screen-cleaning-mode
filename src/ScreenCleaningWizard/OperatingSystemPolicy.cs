using System;

namespace ScreenCleaningWizard
{
    public static class OperatingSystemPolicy
    {
        public const int MinimumWindowsBuild = 26100;

        public static bool IsTechnicallySupported(Version version, bool is64BitOperatingSystem)
        {
            return version != null
                && is64BitOperatingSystem
                && version.Major == 10
                && version.Build >= MinimumWindowsBuild;
        }
    }
}
