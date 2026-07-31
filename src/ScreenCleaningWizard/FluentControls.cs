using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal static class FluentGeometry
    {
        public static GraphicsPath RoundedRectangle(Rectangle bounds, int radius)
        {
            GraphicsPath path = new GraphicsPath();
            int diameter = Math.Max(2, radius * 2);
            Rectangle arc = new Rectangle(bounds.X, bounds.Y, diameter, diameter);
            path.AddArc(arc, 180, 90);
            arc.X = bounds.Right - diameter;
            path.AddArc(arc, 270, 90);
            arc.Y = bounds.Bottom - diameter;
            path.AddArc(arc, 0, 90);
            arc.X = bounds.X;
            path.AddArc(arc, 90, 90);
            path.CloseFigure();
            return path;
        }
    }

    internal sealed class FluentCard : Panel
    {
        private AppThemePalette palette = AppThemePalette.For(EffectiveApplicationTheme.Light);

        public FluentCard()
        {
            DoubleBuffered = true;
            Padding = new Padding(18, 14, 18, 14);
            Margin = new Padding(0, 0, 0, 12);
            BackColor = Color.Transparent;
        }

        public AppThemePalette Palette
        {
            get { return palette; }
            set
            {
                palette = value ?? AppThemePalette.For(EffectiveApplicationTheme.Light);
                BackColor = palette.PageBackground;
                Invalidate();
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.Clear(palette.PageBackground);
            Rectangle bounds = new Rectangle(0, 0, Math.Max(1, Width - 1), Math.Max(1, Height - 1));
            using (GraphicsPath path = FluentGeometry.RoundedRectangle(bounds, 8))
            using (SolidBrush surface = new SolidBrush(palette.Surface))
            using (Pen border = new Pen(palette.Border))
            {
                e.Graphics.FillPath(surface, path);
                e.Graphics.DrawPath(border, path);
            }
        }
    }

    internal sealed class FluentChoiceButton : RadioButton
    {
        private AppThemePalette palette = AppThemePalette.For(EffectiveApplicationTheme.Light);
        private bool hovered;
        private bool pressed;

        public FluentChoiceButton()
        {
            SetStyle(ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw, true);
            Appearance = Appearance.Button;
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
            TextAlign = ContentAlignment.MiddleCenter;
            Cursor = Cursors.Hand;
            BackColor = palette.Surface;
            MinimumSize = new Size(100, 42);
        }

        public AppThemePalette Palette
        {
            get { return palette; }
            set
            {
                palette = value ?? AppThemePalette.For(EffectiveApplicationTheme.Light);
                BackColor = palette.Surface;
                Invalidate();
            }
        }

        protected override void OnMouseEnter(EventArgs eventArgs)
        {
            hovered = true;
            Invalidate();
            base.OnMouseEnter(eventArgs);
        }

        protected override void OnMouseLeave(EventArgs eventArgs)
        {
            hovered = false;
            pressed = false;
            Invalidate();
            base.OnMouseLeave(eventArgs);
        }

        protected override void OnMouseDown(MouseEventArgs eventArgs)
        {
            pressed = eventArgs.Button == MouseButtons.Left;
            Invalidate();
            base.OnMouseDown(eventArgs);
        }

        protected override void OnMouseUp(MouseEventArgs eventArgs)
        {
            pressed = false;
            Invalidate();
            base.OnMouseUp(eventArgs);
        }

        protected override void OnCheckedChanged(EventArgs eventArgs)
        {
            Invalidate();
            base.OnCheckedChanged(eventArgs);
        }

        protected override void OnEnabledChanged(EventArgs eventArgs)
        {
            Invalidate();
            base.OnEnabledChanged(eventArgs);
        }

        protected override void OnPaint(PaintEventArgs eventArgs)
        {
            eventArgs.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            eventArgs.Graphics.Clear(palette.Surface);
            Rectangle bounds = new Rectangle(1, 1, Math.Max(1, Width - 3), Math.Max(1, Height - 3));
            Color background = palette.SurfaceSecondary;
            Color border = palette.Border;
            Color text = Enabled ? palette.TextPrimary : palette.Disabled;
            if (Checked)
            {
                background = palette.SelectionBackground;
                border = palette.Accent;
            }
            else if (pressed)
            {
                background = palette.SelectionBackground;
            }
            else if (hovered)
            {
                background = palette.Surface;
                border = palette.TextSecondary;
            }

            using (GraphicsPath path = FluentGeometry.RoundedRectangle(bounds, 6))
            using (SolidBrush backgroundBrush = new SolidBrush(background))
            using (Pen borderPen = new Pen(border, Checked ? 2.0f : 1.0f))
            {
                eventArgs.Graphics.FillPath(backgroundBrush, path);
                eventArgs.Graphics.DrawPath(borderPen, path);
            }

            Rectangle textBounds = bounds;
            if (Checked)
            {
                int markerSize = Math.Max(12, (int)Math.Round(14 * eventArgs.Graphics.DpiX / 96.0));
                Rectangle marker = new Rectangle(bounds.X + 14, bounds.Y + ((bounds.Height - markerSize) / 2), markerSize, markerSize);
                using (SolidBrush markerBrush = new SolidBrush(palette.Accent))
                {
                    eventArgs.Graphics.FillEllipse(markerBrush, marker);
                }

                int dotInset = Math.Max(3, markerSize / 4);
                Rectangle dot = Rectangle.Inflate(marker, -dotInset, -dotInset);
                using (SolidBrush dotBrush = new SolidBrush(palette.AccentText))
                {
                    eventArgs.Graphics.FillEllipse(dotBrush, dot);
                }
            }

            TextRenderer.DrawText(
                eventArgs.Graphics,
                Text,
                Font,
                textBounds,
                text,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);

            if (Focused && ShowFocusCues)
            {
                Rectangle focusBounds = Rectangle.Inflate(bounds, -3, -3);
                using (GraphicsPath focusPath = FluentGeometry.RoundedRectangle(focusBounds, 4))
                using (Pen focusPen = new Pen(palette.Accent, 1.0f))
                {
                    focusPen.DashStyle = DashStyle.Dot;
                    eventArgs.Graphics.DrawPath(focusPen, focusPath);
                }
            }
        }
    }

    internal sealed class FluentSlider : Control
    {
        private AppThemePalette palette = AppThemePalette.For(EffectiveApplicationTheme.Light);
        private string[] labels = new[] { "低", "中", "高" };
        private int value;
        private bool dragging;

        public FluentSlider()
        {
            SetStyle(ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw
                | ControlStyles.Selectable, true);
            BackColor = palette.Surface;
            Cursor = Cursors.Hand;
            Height = 62;
            MinimumSize = new Size(240, 62);
            TabStop = true;
            AccessibleRole = AccessibleRole.Slider;
        }

        public event EventHandler ValueChanged;

        public AppThemePalette Palette
        {
            get { return palette; }
            set
            {
                palette = value ?? AppThemePalette.For(EffectiveApplicationTheme.Light);
                BackColor = palette.Surface;
                Invalidate();
            }
        }

        public string[] Labels
        {
            get { return labels; }
            set
            {
                if (value == null || value.Length < 2) throw new ArgumentException("滑块至少需要两个标签。", "value");
                labels = (string[])value.Clone();
                if (this.value >= labels.Length) this.value = labels.Length - 1;
                UpdateAccessibility();
                Invalidate();
            }
        }

        public int Value
        {
            get { return value; }
            set
            {
                int next = Math.Max(0, Math.Min(labels.Length - 1, value));
                if (this.value == next) return;
                this.value = next;
                UpdateAccessibility();
                Invalidate();
                EventHandler handler = ValueChanged;
                if (handler != null) handler(this, EventArgs.Empty);
            }
        }

        protected override bool IsInputKey(Keys keyData)
        {
            Keys key = keyData & Keys.KeyCode;
            if (key == Keys.Left || key == Keys.Right || key == Keys.Home || key == Keys.End) return true;
            return base.IsInputKey(keyData);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Down) Value--;
            else if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Up) Value++;
            else if (e.KeyCode == Keys.Home) Value = 0;
            else if (e.KeyCode == Keys.End) Value = labels.Length - 1;
            else
            {
                base.OnKeyDown(e);
                return;
            }

            e.Handled = true;
            e.SuppressKeyPress = true;
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left && Enabled)
            {
                dragging = true;
                Focus();
                Capture = true;
                SetValueFromX(e.X);
            }

            base.OnMouseDown(e);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            if (dragging) SetValueFromX(e.X);
            base.OnMouseMove(e);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                dragging = false;
                Capture = false;
            }

            base.OnMouseUp(e);
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            Invalidate();
            base.OnEnabledChanged(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.Clear(palette.Surface);

            int left = 14;
            int right = Math.Max(left + 1, Width - 15);
            int trackY = 19;
            int trackHeight = 4;
            float step = labels.Length <= 1 ? 0 : (right - left) / (float)(labels.Length - 1);
            int thumbX = (int)Math.Round(left + (value * step));
            Color inactive = Enabled ? palette.Border : palette.Disabled;
            Color active = Enabled ? palette.Accent : palette.Disabled;

            using (Pen inactivePen = new Pen(inactive, trackHeight))
            using (Pen activePen = new Pen(active, trackHeight))
            {
                inactivePen.StartCap = inactivePen.EndCap = LineCap.Round;
                activePen.StartCap = activePen.EndCap = LineCap.Round;
                e.Graphics.DrawLine(inactivePen, left, trackY, right, trackY);
                e.Graphics.DrawLine(activePen, left, trackY, thumbX, trackY);
            }

            for (int index = 0; index < labels.Length; index++)
            {
                int x = (int)Math.Round(left + (index * step));
                Color tickColor = index <= value ? active : inactive;
                using (SolidBrush tickBrush = new SolidBrush(tickColor))
                {
                    e.Graphics.FillEllipse(tickBrush, x - 3, trackY - 3, 6, 6);
                }
            }

            using (SolidBrush thumbBrush = new SolidBrush(palette.Surface))
            using (Pen thumbPen = new Pen(active, 3.0f))
            {
                e.Graphics.FillEllipse(thumbBrush, thumbX - 8, trackY - 8, 16, 16);
                e.Graphics.DrawEllipse(thumbPen, thumbX - 8, trackY - 8, 16, 16);
            }

            Color labelColor = Enabled ? palette.TextSecondary : palette.Disabled;
            for (int index = 0; index < labels.Length; index++)
            {
                int x = (int)Math.Round(left + (index * step));
                Rectangle labelBounds = new Rectangle(x - 42, 35, 84, 22);
                TextRenderer.DrawText(
                    e.Graphics,
                    labels[index],
                    Font,
                    labelBounds,
                    index == value && Enabled ? palette.TextPrimary : labelColor,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
            }

            if (Focused && ShowFocusCues)
            {
                Rectangle focusBounds = new Rectangle(2, 2, Math.Max(1, Width - 5), Math.Max(1, Height - 5));
                using (GraphicsPath path = FluentGeometry.RoundedRectangle(focusBounds, 6))
                using (Pen focusPen = new Pen(palette.Accent))
                {
                    focusPen.DashStyle = DashStyle.Dot;
                    e.Graphics.DrawPath(focusPen, path);
                }
            }
        }

        private void SetValueFromX(int x)
        {
            int left = 14;
            int right = Math.Max(left + 1, Width - 15);
            double ratio = Math.Max(0.0, Math.Min(1.0, (x - left) / (double)(right - left)));
            Value = (int)Math.Round(ratio * (labels.Length - 1));
        }

        private void UpdateAccessibility()
        {
            if (labels.Length == 0) return;
            AccessibleDescription = "当前选择：" + labels[value] + "。可使用左右方向键调整。";
        }
    }

    internal sealed class FluentScrollBar : Control
    {
        private AppThemePalette palette = AppThemePalette.For(EffectiveApplicationTheme.Light);
        private int maximum;
        private int viewportSize = 1;
        private int value;
        private bool hovered;
        private bool dragging;
        private int dragOffset;

        public FluentScrollBar()
        {
            SetStyle(ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw
                | ControlStyles.Selectable, true);
            Width = 14;
            MinimumSize = new Size(10, 40);
            BackColor = palette.PageBackground;
            TabStop = true;
            AccessibleRole = AccessibleRole.ScrollBar;
            AccessibleName = "设置内容滚动条";
        }

        public event EventHandler ValueChanged;

        public AppThemePalette Palette
        {
            get { return palette; }
            set
            {
                palette = value ?? AppThemePalette.For(EffectiveApplicationTheme.Light);
                BackColor = palette.PageBackground;
                Invalidate();
            }
        }

        public int Maximum
        {
            get { return maximum; }
            set
            {
                maximum = Math.Max(0, value);
                Value = this.value;
                UpdateAccessibility();
                Invalidate();
            }
        }

        public int ViewportSize
        {
            get { return viewportSize; }
            set
            {
                viewportSize = Math.Max(1, value);
                Invalidate();
            }
        }

        public int Value
        {
            get { return value; }
            set
            {
                int next = Math.Max(0, Math.Min(maximum, value));
                if (this.value == next) return;
                this.value = next;
                UpdateAccessibility();
                Invalidate();
                EventHandler handler = ValueChanged;
                if (handler != null) handler(this, EventArgs.Empty);
            }
        }

        public void ScrollBy(int delta)
        {
            Value += delta;
        }

        protected override bool IsInputKey(Keys keyData)
        {
            Keys key = keyData & Keys.KeyCode;
            if (key == Keys.Up || key == Keys.Down || key == Keys.PageUp || key == Keys.PageDown
                || key == Keys.Home || key == Keys.End) return true;
            return base.IsInputKey(keyData);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Up) ScrollBy(-48);
            else if (e.KeyCode == Keys.Down) ScrollBy(48);
            else if (e.KeyCode == Keys.PageUp) ScrollBy(-viewportSize);
            else if (e.KeyCode == Keys.PageDown) ScrollBy(viewportSize);
            else if (e.KeyCode == Keys.Home) Value = 0;
            else if (e.KeyCode == Keys.End) Value = maximum;
            else
            {
                base.OnKeyDown(e);
                return;
            }

            e.Handled = true;
            e.SuppressKeyPress = true;
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            hovered = true;
            Invalidate();
            base.OnMouseEnter(e);
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            if (!dragging) hovered = false;
            Invalidate();
            base.OnMouseLeave(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left && maximum > 0)
            {
                Focus();
                Rectangle thumb = GetThumbBounds();
                if (thumb.Contains(e.Location))
                {
                    dragging = true;
                    dragOffset = e.Y - thumb.Top;
                    Capture = true;
                }
                else
                {
                    SetValueFromThumbTop(e.Y - (thumb.Height / 2));
                }

                Invalidate();
            }

            base.OnMouseDown(e);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            if (dragging) SetValueFromThumbTop(e.Y - dragOffset);
            base.OnMouseMove(e);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                dragging = false;
                Capture = false;
                hovered = ClientRectangle.Contains(e.Location);
                Invalidate();
            }

            base.OnMouseUp(e);
        }

        protected override void OnMouseWheel(MouseEventArgs e)
        {
            ScrollBy(e.Delta > 0 ? -72 : 72);
            base.OnMouseWheel(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.Clear(palette.PageBackground);
            if (maximum <= 0) return;

            Rectangle thumb = GetThumbBounds();
            int thumbWidth = hovered || dragging || Focused ? 8 : 4;
            Rectangle visibleThumb = new Rectangle(
                (Width - thumbWidth) / 2,
                thumb.Top,
                thumbWidth,
                thumb.Height);
            Color thumbColor = hovered || dragging || Focused ? palette.TextSecondary : palette.Disabled;
            using (GraphicsPath path = FluentGeometry.RoundedRectangle(visibleThumb, Math.Max(2, thumbWidth / 2)))
            using (SolidBrush brush = new SolidBrush(thumbColor))
            {
                e.Graphics.FillPath(brush, path);
            }
        }

        private Rectangle GetThumbBounds()
        {
            int trackTop = 4;
            int trackHeight = Math.Max(1, Height - 8);
            int contentSize = Math.Max(1, maximum + viewportSize);
            int thumbHeight = Math.Max(32, (int)Math.Round(trackHeight * (viewportSize / (double)contentSize)));
            thumbHeight = Math.Min(trackHeight, thumbHeight);
            int travel = Math.Max(0, trackHeight - thumbHeight);
            int thumbTop = trackTop + (maximum == 0 ? 0 : (int)Math.Round(travel * (value / (double)maximum)));
            return new Rectangle(0, thumbTop, Width, thumbHeight);
        }

        private void SetValueFromThumbTop(int thumbTop)
        {
            Rectangle thumb = GetThumbBounds();
            int trackTop = 4;
            int travel = Math.Max(1, Height - 8 - thumb.Height);
            double ratio = Math.Max(0.0, Math.Min(1.0, (thumbTop - trackTop) / (double)travel));
            Value = (int)Math.Round(ratio * maximum);
        }

        private void UpdateAccessibility()
        {
            AccessibleDescription = maximum <= 0
                ? "全部设置内容均已显示"
                : "已滚动 " + (int)Math.Round(value * 100.0 / maximum) + "%";
        }
    }

    internal sealed class FluentPrimaryButton : Button
    {
        private AppThemePalette palette = AppThemePalette.For(EffectiveApplicationTheme.Light);
        private bool hovered;
        private bool pressed;

        public FluentPrimaryButton()
        {
            SetStyle(ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw, true);
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
            Cursor = Cursors.Hand;
            BackColor = palette.PageBackground;
        }

        public AppThemePalette Palette
        {
            get { return palette; }
            set
            {
                palette = value ?? AppThemePalette.For(EffectiveApplicationTheme.Light);
                BackColor = palette.PageBackground;
                Invalidate();
            }
        }

        protected override void OnMouseEnter(EventArgs eventArgs)
        {
            hovered = true;
            Invalidate();
            base.OnMouseEnter(eventArgs);
        }

        protected override void OnMouseLeave(EventArgs eventArgs)
        {
            hovered = false;
            pressed = false;
            Invalidate();
            base.OnMouseLeave(eventArgs);
        }

        protected override void OnMouseDown(MouseEventArgs eventArgs)
        {
            pressed = eventArgs.Button == MouseButtons.Left;
            Invalidate();
            base.OnMouseDown(eventArgs);
        }

        protected override void OnMouseUp(MouseEventArgs eventArgs)
        {
            pressed = false;
            Invalidate();
            base.OnMouseUp(eventArgs);
        }

        protected override void OnPaint(PaintEventArgs eventArgs)
        {
            eventArgs.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            eventArgs.Graphics.Clear(palette.PageBackground);
            Rectangle bounds = new Rectangle(1, 1, Math.Max(1, Width - 3), Math.Max(1, Height - 3));
            Color background = !Enabled
                ? palette.Disabled
                : pressed ? palette.AccentPressed : hovered ? palette.AccentHover : palette.Accent;
            Color foreground = Enabled ? palette.AccentText : palette.Surface;
            using (GraphicsPath path = FluentGeometry.RoundedRectangle(bounds, 7))
            using (SolidBrush brush = new SolidBrush(background))
            {
                eventArgs.Graphics.FillPath(brush, path);
            }

            TextRenderer.DrawText(
                eventArgs.Graphics,
                Text,
                Font,
                bounds,
                foreground,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);

            if (Focused && ShowFocusCues)
            {
                Rectangle focusBounds = Rectangle.Inflate(bounds, -4, -4);
                using (GraphicsPath focusPath = FluentGeometry.RoundedRectangle(focusBounds, 4))
                using (Pen focusPen = new Pen(foreground, 1.0f))
                {
                    focusPen.DashStyle = DashStyle.Dot;
                    eventArgs.Graphics.DrawPath(focusPen, focusPath);
                }
            }
        }
    }
}
