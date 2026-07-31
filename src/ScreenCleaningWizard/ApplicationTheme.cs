using System;
using System.Drawing;
using Microsoft.Win32;

namespace ScreenCleaningWizard
{
    internal enum EffectiveApplicationTheme
    {
        Light,
        Dark
    }

    internal interface IApplicationThemeSource
    {
        event EventHandler Changed;
        EffectiveApplicationTheme Current { get; }
        bool LastReadSucceeded { get; }
    }

    internal static class ApplicationThemeResolver
    {
        public static EffectiveApplicationTheme Resolve(
            ApplicationThemePreference preference,
            EffectiveApplicationTheme systemTheme)
        {
            if (preference == ApplicationThemePreference.Dark) return EffectiveApplicationTheme.Dark;
            if (preference == ApplicationThemePreference.Light) return EffectiveApplicationTheme.Light;
            return systemTheme;
        }
    }

    internal sealed class WindowsApplicationThemeSource : IApplicationThemeSource, IDisposable
    {
        private const string PersonalizeKey = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        private EffectiveApplicationTheme current;
        private bool disposed;

        public WindowsApplicationThemeSource()
        {
            bool succeeded;
            current = ReadTheme(out succeeded);
            LastReadSucceeded = succeeded;
            SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;
        }

        public event EventHandler Changed;

        public EffectiveApplicationTheme Current { get { return current; } }
        public bool LastReadSucceeded { get; private set; }

        public void Refresh()
        {
            bool succeeded;
            EffectiveApplicationTheme next = ReadTheme(out succeeded);
            LastReadSucceeded = succeeded;
            if (next == current) return;
            current = next;
            EventHandler handler = Changed;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        }

        private void OnUserPreferenceChanged(object sender, UserPreferenceChangedEventArgs e)
        {
            Refresh();
        }

        private static EffectiveApplicationTheme ReadTheme(out bool succeeded)
        {
            succeeded = false;
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(PersonalizeKey, false))
                {
                    object value = key == null ? null : key.GetValue("AppsUseLightTheme");
                    if (value == null) return EffectiveApplicationTheme.Light;
                    int lightValue;
                    if (!int.TryParse(Convert.ToString(value), out lightValue))
                    {
                        return EffectiveApplicationTheme.Light;
                    }

                    succeeded = true;
                    return lightValue == 0 ? EffectiveApplicationTheme.Dark : EffectiveApplicationTheme.Light;
                }
            }
            catch
            {
                return EffectiveApplicationTheme.Light;
            }
        }
    }

    internal sealed class AppThemePalette
    {
        private AppThemePalette(
            EffectiveApplicationTheme theme,
            Color pageBackground,
            Color surface,
            Color surfaceSecondary,
            Color textPrimary,
            Color textSecondary,
            Color border,
            Color accent,
            Color accentHover,
            Color accentPressed,
            Color accentText,
            Color selectionBackground,
            Color error,
            Color disabled)
        {
            Theme = theme;
            PageBackground = pageBackground;
            Surface = surface;
            SurfaceSecondary = surfaceSecondary;
            TextPrimary = textPrimary;
            TextSecondary = textSecondary;
            Border = border;
            Accent = accent;
            AccentHover = accentHover;
            AccentPressed = accentPressed;
            AccentText = accentText;
            SelectionBackground = selectionBackground;
            Error = error;
            Disabled = disabled;
        }

        public EffectiveApplicationTheme Theme { get; private set; }
        public Color PageBackground { get; private set; }
        public Color Surface { get; private set; }
        public Color SurfaceSecondary { get; private set; }
        public Color TextPrimary { get; private set; }
        public Color TextSecondary { get; private set; }
        public Color Border { get; private set; }
        public Color Accent { get; private set; }
        public Color AccentHover { get; private set; }
        public Color AccentPressed { get; private set; }
        public Color AccentText { get; private set; }
        public Color SelectionBackground { get; private set; }
        public Color Error { get; private set; }
        public Color Disabled { get; private set; }

        public static AppThemePalette For(EffectiveApplicationTheme theme)
        {
            if (theme == EffectiveApplicationTheme.Dark)
            {
                return new AppThemePalette(
                    theme,
                    Color.FromArgb(32, 32, 32),
                    Color.FromArgb(44, 44, 44),
                    Color.FromArgb(50, 50, 50),
                    Color.FromArgb(255, 255, 255),
                    Color.FromArgb(209, 209, 209),
                    Color.FromArgb(72, 72, 72),
                    Color.FromArgb(96, 205, 255),
                    Color.FromArgb(118, 214, 255),
                    Color.FromArgb(75, 177, 224),
                    Color.FromArgb(20, 20, 20),
                    Color.FromArgb(18, 59, 74),
                    Color.FromArgb(255, 153, 164),
                    Color.FromArgb(125, 125, 125));
            }

            return new AppThemePalette(
                theme,
                Color.FromArgb(243, 243, 243),
                Color.FromArgb(255, 255, 255),
                Color.FromArgb(249, 249, 249),
                Color.FromArgb(26, 26, 26),
                Color.FromArgb(92, 92, 92),
                Color.FromArgb(225, 225, 225),
                Color.FromArgb(0, 95, 184),
                Color.FromArgb(25, 110, 192),
                Color.FromArgb(0, 74, 144),
                Color.White,
                Color.FromArgb(231, 242, 251),
                Color.FromArgb(196, 43, 28),
                Color.FromArgb(145, 145, 145));
        }
    }
}
