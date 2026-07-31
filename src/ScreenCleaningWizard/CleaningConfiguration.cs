using System;

namespace ScreenCleaningWizard
{
    public enum BackgroundColorOption
    {
        White,
        Black,
        Gray
    }

    public enum BackgroundBrightnessOption
    {
        Low,
        Medium,
        High
    }

    public enum ApplicationThemePreference
    {
        System,
        Light,
        Dark
    }

    public sealed class CleaningConfiguration : IEquatable<CleaningConfiguration>
    {
        public CleaningConfiguration(BackgroundColorOption background, BackgroundBrightnessOption brightness)
            : this(background, brightness, ApplicationThemePreference.System)
        {
        }

        public CleaningConfiguration(
            BackgroundColorOption background,
            BackgroundBrightnessOption brightness,
            ApplicationThemePreference applicationTheme)
        {
            Background = background;
            Brightness = brightness;
            ApplicationTheme = applicationTheme;
        }

        public BackgroundColorOption Background { get; private set; }
        public BackgroundBrightnessOption Brightness { get; private set; }
        public ApplicationThemePreference ApplicationTheme { get; private set; }

        public static CleaningConfiguration Default
        {
            get { return new CleaningConfiguration(BackgroundColorOption.Black, BackgroundBrightnessOption.Medium, ApplicationThemePreference.System); }
        }

        public CleaningConfiguration WithBackground(BackgroundColorOption background)
        {
            return new CleaningConfiguration(background, Brightness, ApplicationTheme);
        }

        public CleaningConfiguration WithBrightness(BackgroundBrightnessOption brightness)
        {
            return new CleaningConfiguration(Background, brightness, ApplicationTheme);
        }

        public CleaningConfiguration WithApplicationTheme(ApplicationThemePreference applicationTheme)
        {
            return new CleaningConfiguration(Background, Brightness, applicationTheme);
        }

        public bool Equals(CleaningConfiguration other)
        {
            return other != null
                && Background == other.Background
                && Brightness == other.Brightness
                && ApplicationTheme == other.ApplicationTheme;
        }

        public override bool Equals(object obj)
        {
            return Equals(obj as CleaningConfiguration);
        }

        public override int GetHashCode()
        {
            return ((((int)Background * 397) ^ (int)Brightness) * 397) ^ (int)ApplicationTheme;
        }

        public override string ToString()
        {
            return Background + "/" + Brightness + "/" + ApplicationTheme;
        }
    }
}
