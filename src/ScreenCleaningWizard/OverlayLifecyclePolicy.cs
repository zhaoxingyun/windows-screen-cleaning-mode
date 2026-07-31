using Microsoft.Win32;

namespace ScreenCleaningWizard
{
    internal static class OverlayLifecyclePolicy
    {
        public static bool RequiresRevalidation(SessionSwitchReason reason)
        {
            return reason == SessionSwitchReason.SessionUnlock
                || reason == SessionSwitchReason.SessionLogon
                || reason == SessionSwitchReason.ConsoleConnect
                || reason == SessionSwitchReason.RemoteConnect;
        }

        public static bool RequiresRevalidation(PowerModes mode)
        {
            return mode == PowerModes.Resume;
        }
    }
}
