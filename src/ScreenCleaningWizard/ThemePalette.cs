using System.Drawing;

namespace ScreenCleaningWizard
{
    public static class ThemePalette
    {
        public static Color Resolve(CleaningConfiguration configuration)
        {
            return Resolve(configuration.Background, configuration.Brightness);
        }

        public static Color Resolve(BackgroundColorOption background, BackgroundBrightnessOption brightness)
        {
            int value;
            if (background == BackgroundColorOption.White)
            {
                value = brightness == BackgroundBrightnessOption.Low ? 160 : brightness == BackgroundBrightnessOption.Medium ? 220 : 255;
            }
            else if (background == BackgroundColorOption.Gray)
            {
                value = brightness == BackgroundBrightnessOption.Low ? 64 : brightness == BackgroundBrightnessOption.Medium ? 128 : 192;
            }
            else
            {
                value = brightness == BackgroundBrightnessOption.Low ? 0 : brightness == BackgroundBrightnessOption.Medium ? 16 : 32;
            }

            return Color.FromArgb(value, value, value);
        }

        public static Color Contrast(Color background)
        {
            Color dark = Color.FromArgb(20, 20, 20);
            Color light = Color.FromArgb(245, 245, 245);
            return ContrastRatio(background, dark) >= ContrastRatio(background, light) ? dark : light;
        }

        public static double ContrastRatio(Color first, Color second)
        {
            double firstLuminance = RelativeLuminance(first);
            double secondLuminance = RelativeLuminance(second);
            return (System.Math.Max(firstLuminance, secondLuminance) + 0.05)
                / (System.Math.Min(firstLuminance, secondLuminance) + 0.05);
        }

        private static double RelativeLuminance(Color color)
        {
            return (0.2126 * LinearComponent(color.R))
                + (0.7152 * LinearComponent(color.G))
                + (0.0722 * LinearComponent(color.B));
        }

        private static double LinearComponent(byte component)
        {
            double value = component / 255.0;
            return value <= 0.04045
                ? value / 12.92
                : System.Math.Pow((value + 0.055) / 1.055, 2.4);
        }
    }
}
