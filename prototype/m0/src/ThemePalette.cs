using System.Drawing;

namespace ScreenCleaningWizard.M0
{
    internal static class ThemePalette
    {
        public static Color Resolve(BackgroundName background, BrightnessName brightness)
        {
            int value;
            if (background == BackgroundName.White)
            {
                value = brightness == BrightnessName.Low ? 160 : brightness == BrightnessName.Medium ? 220 : 255;
            }
            else if (background == BackgroundName.Gray)
            {
                value = brightness == BrightnessName.Low ? 64 : brightness == BrightnessName.Medium ? 128 : 192;
            }
            else
            {
                value = brightness == BrightnessName.Low ? 0 : brightness == BrightnessName.Medium ? 16 : 32;
            }

            return Color.FromArgb(value, value, value);
        }

        public static Color Contrast(Color background)
        {
            double luminance = (0.2126 * background.R) + (0.7152 * background.G) + (0.0722 * background.B);
            return luminance >= 140.0 ? Color.FromArgb(28, 28, 28) : Color.FromArgb(245, 245, 245);
        }
    }
}
