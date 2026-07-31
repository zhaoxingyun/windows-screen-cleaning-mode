using System;
using System.Drawing;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal sealed class PreviewPanel : Panel
    {
        private CleaningConfiguration configuration = CleaningConfiguration.Default;
        private Color borderColor = Color.FromArgb(225, 225, 225);
        private Color surfaceColor = Color.White;
        private Color previewColor = Color.Black;

        public PreviewPanel()
        {
            DoubleBuffered = true;
            BorderStyle = BorderStyle.None;
            AccessibleName = "当前效果预览";
            AccessibleDescription = "展示当前选择的背景色和背景亮度";
            TabStop = false;
            MinimumSize = new Size(320, 150);
        }

        public Color BorderColor
        {
            get { return borderColor; }
            set
            {
                borderColor = value;
                Invalidate();
            }
        }

        public Color SurfaceColor
        {
            get { return surfaceColor; }
            set
            {
                surfaceColor = value;
                BackColor = value;
                Invalidate();
            }
        }

        public Color PreviewColor { get { return previewColor; } }

        public CleaningConfiguration Configuration
        {
            get { return configuration; }
            set
            {
                if (value == null) throw new ArgumentNullException("value");
                configuration = value;
                previewColor = ThemePalette.Resolve(configuration);
                AccessibleDescription = "当前预览：" + DisplayNames.Background(configuration.Background) + "，" + DisplayNames.Brightness(configuration.Brightness) + "亮度";
                Invalidate();
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            e.Graphics.Clear(surfaceColor);
            Color foreground = ThemePalette.Contrast(previewColor);
            Rectangle borderBounds = new Rectangle(0, 0, Math.Max(1, Width - 1), Math.Max(1, Height - 1));
            using (System.Drawing.Drawing2D.GraphicsPath path = FluentGeometry.RoundedRectangle(borderBounds, 10))
            using (SolidBrush backgroundBrush = new SolidBrush(previewColor))
            using (SolidBrush brush = new SolidBrush(foreground))
            using (StringFormat format = new StringFormat())
            using (Font titleFont = new Font(Font.FontFamily, 13.0f, FontStyle.Bold, GraphicsUnit.Point))
            using (Pen border = new Pen(borderColor, 1.0f))
            {
                e.Graphics.FillPath(backgroundBrush, path);
                e.Graphics.DrawPath(border, path);
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                string text = "当前效果预览\r\n" + DisplayNames.Background(configuration.Background) + " · " + DisplayNames.Brightness(configuration.Brightness) + "亮度";
                e.Graphics.DrawString(text, titleFont, brush, ClientRectangle, format);
            }
        }
    }

    internal static class DisplayNames
    {
        public static string Background(BackgroundColorOption option)
        {
            if (option == BackgroundColorOption.White) return "白色";
            if (option == BackgroundColorOption.Gray) return "灰色";
            return "黑色";
        }

        public static string Brightness(BackgroundBrightnessOption option)
        {
            if (option == BackgroundBrightnessOption.Low) return "低";
            if (option == BackgroundBrightnessOption.High) return "高";
            return "中";
        }
    }
}
