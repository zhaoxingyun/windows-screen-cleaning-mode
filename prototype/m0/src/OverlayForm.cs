using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Linq;
using System.Windows.Forms;

namespace ScreenCleaningWizard.M0
{
    internal sealed class OverlayForm : Form
    {
        private const long MousePointerId = -1;
        private const long HoldDurationMilliseconds = 3000;
        private const long IntroDurationMilliseconds = 5000;

        private readonly PrototypeOptions options;
        private readonly PrototypeLog log;
        private readonly HoldToExitTracker exitTracker;
        private readonly Timer timer;
        private readonly Stopwatch windowLifetime;
        private readonly Font introTitleFont;
        private readonly Font introBodyFont;
        private readonly Font exitFont;
        private readonly string targetDeviceName;
        private bool closing;
        private long lastTopMostCheck;

        public OverlayForm(PrototypeOptions options)
        {
            this.options = options;
            log = new PrototypeLog(options.LogDirectory, "overlay");
            exitTracker = new HoldToExitTracker(HoldDurationMilliseconds);
            windowLifetime = Stopwatch.StartNew();

            Screen target = options.ResolveScreen();
            targetDeviceName = target.DeviceName;

            Text = "屏幕清洁向导 M0 清洁层";
            Name = "M0OverlayForm";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = options.AutomationVisible;
            TopMost = true;
            KeyPreview = true;
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = options.ResolveBackgroundColor();
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint, true);

            introTitleFont = new Font("Segoe UI", 26.0f, FontStyle.Bold, GraphicsUnit.Point);
            introBodyFont = new Font("Segoe UI", 14.0f, FontStyle.Regular, GraphicsUnit.Point);
            exitFont = new Font("Segoe UI", 12.0f, FontStyle.Bold, GraphicsUnit.Point);

            ApplyTargetBounds("constructor");

            timer = new Timer();
            timer.Interval = 33;
            timer.Tick += OnTimerTick;

            log.Write(
                "overlay",
                "process_started",
                string.Format(
                    CultureInfo.InvariantCulture,
                    "screen={0};color={1};brightness={2};auto_close_ms={3}",
                    targetDeviceName,
                    options.Background,
                    options.Brightness,
                    options.AutoCloseMilliseconds));
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            ApplyTargetBounds("shown");
            Activate();
            Focus();
            timer.Start();
            log.Write(
                "overlay",
                "window_shown",
                string.Format(
                    CultureInfo.InvariantCulture,
                    "elapsed_ms={0};bounds={1},{2},{3},{4}",
                    log.ElapsedMilliseconds,
                    Bounds.X,
                    Bounds.Y,
                    Bounds.Width,
                    Bounds.Height));
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            NativeMethods.BlockAllTouchGestures(Handle);
            log.Write("overlay", "gesture_blocking_enabled", "scope=windows_touch_gestures");
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Escape)
            {
                e.Handled = true;
                SafeClose("escape");
                return;
            }

            base.OnKeyDown(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            bool inside = ExitRectangle.Contains(e.Location);
            log.Write("overlay", "mouse_down", MousePointerId, "mouse", e.X, e.Y, "inside_exit=" + inside);
            if (e.Button == MouseButtons.Left && inside)
            {
                exitTracker.Begin(MousePointerId, windowLifetime.ElapsedMilliseconds);
                Invalidate(ExitRectangle);
            }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            if (exitTracker.IsActive && exitTracker.ActivePointerId == MousePointerId)
            {
                exitTracker.Update(MousePointerId, ExitRectangle.Contains(e.Location));
                Invalidate(ExitRectangle);
            }
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            log.Write("overlay", "mouse_up", MousePointerId, "mouse", e.X, e.Y, string.Empty);
            exitTracker.End(MousePointerId);
            Invalidate(ExitRectangle);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            e.Graphics.Clear(BackColor);
            e.Graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;

            DrawIntro(e.Graphics);
            DrawExitControl(e.Graphics);
        }

        protected override void WndProc(ref Message message)
        {
            if (IsGestureMessage(message.Msg))
            {
                if (message.Msg == NativeMethods.WM_GESTURE)
                {
                    NativeMethods.ConsumeGesture(message.LParam);
                    log.Write("overlay", "gesture_blocked", "message=WM_GESTURE");
                }
                else
                {
                    NativeMethods.BlockAllTouchGestures(Handle);
                    log.Write("overlay", "gesture_blocking_refreshed", "message=WM_GESTURENOTIFY");
                }

                message.Result = IntPtr.Zero;
                return;
            }

            if (IsPointerMessage(message.Msg))
            {
                ProcessPointerMessage(message.Msg, message.WParam, message.LParam);
                message.Result = IntPtr.Zero;
                return;
            }

            if (message.Msg == NativeMethods.WM_DISPLAYCHANGE || message.Msg == NativeMethods.WM_DPICHANGED)
            {
                int eventMessage = message.Msg;
                BeginInvoke(new MethodInvoker(delegate
                {
                    ApplyTargetBounds(eventMessage == NativeMethods.WM_DISPLAYCHANGE ? "display_change" : "dpi_change");
                    Invalidate();
                }));
            }

            base.WndProc(ref message);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            closing = true;
            timer.Stop();
            exitTracker.Reset();
            log.Write("overlay", "window_closing", "reason=" + e.CloseReason);
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            windowLifetime.Stop();
            log.Write("overlay", "window_closed", "lifetime_ms=" + windowLifetime.ElapsedMilliseconds);
            timer.Dispose();
            introTitleFont.Dispose();
            introBodyFont.Dispose();
            exitFont.Dispose();
            log.Dispose();
            base.OnFormClosed(e);
        }

        private Rectangle ExitRectangle
        {
            get
            {
                float scale = IsHandleCreated ? NativeMethods.GetScaleForWindow(Handle) : 1.0f;
                int width = Math.Max(180, (int)Math.Round(210 * scale));
                int height = Math.Max(64, (int)Math.Round(72 * scale));
                int margin = Math.Max(18, (int)Math.Round(24 * scale));
                return new Rectangle(Math.Max(0, ClientSize.Width - width - margin), margin, width, height);
            }
        }

        private void OnTimerTick(object sender, EventArgs e)
        {
            long now = windowLifetime.ElapsedMilliseconds;
            if (exitTracker.IsComplete(now))
            {
                log.Write("overlay", "hold_exit_completed", "duration_ms=" + HoldDurationMilliseconds);
                SafeClose("hold_complete");
                return;
            }

            if (options.AutoCloseMilliseconds > 0 && now >= options.AutoCloseMilliseconds)
            {
                SafeClose("auto_close");
                return;
            }

            if (now - lastTopMostCheck >= 1000)
            {
                lastTopMostCheck = now;
                try
                {
                    NativeMethods.EnsureTopMost(Handle);
                }
                catch (Exception exception)
                {
                    log.Write("overlay", "topmost_failed", exception.Message);
                    SafeClose("topmost_failed");
                    return;
                }
            }

            Invalidate();
        }

        private void ProcessPointerMessage(int messageId, IntPtr wParam, IntPtr lParam)
        {
            PointerSnapshot snapshot = NativeMethods.ReadPointer(wParam, lParam);
            Point clientPoint = PointToClient(new Point(snapshot.ScreenX, snapshot.ScreenY));
            bool inside = ExitRectangle.Contains(clientPoint);
            string eventName = PointerMessageName(messageId);
            log.Write(
                "overlay",
                eventName,
                snapshot.Id,
                snapshot.Type.ToString(),
                clientPoint.X,
                clientPoint.Y,
                "inside_exit=" + inside + ";canceled=" + snapshot.IsCanceled);

            if (messageId == NativeMethods.WM_POINTERDOWN && inside && !snapshot.IsCanceled)
            {
                exitTracker.Begin(snapshot.Id, windowLifetime.ElapsedMilliseconds);
            }
            else if (messageId == NativeMethods.WM_POINTERUPDATE)
            {
                exitTracker.Update(snapshot.Id, inside && !snapshot.IsCanceled);
            }
            else if (messageId == NativeMethods.WM_POINTERUP
                || messageId == NativeMethods.WM_POINTERLEAVE
                || messageId == NativeMethods.WM_POINTERCAPTURECHANGED
                || snapshot.IsCanceled)
            {
                exitTracker.End(snapshot.Id);
            }

            Invalidate(ExitRectangle);
        }

        private void DrawIntro(Graphics graphics)
        {
            long elapsed = windowLifetime.ElapsedMilliseconds;
            if (elapsed >= IntroDurationMilliseconds)
            {
                return;
            }

            int alpha = 255;
            if (elapsed > IntroDurationMilliseconds - 600)
            {
                alpha = (int)(255 * (IntroDurationMilliseconds - elapsed) / 600.0);
            }

            Color contrast = ThemePalette.Contrast(BackColor);
            Color drawColor = Color.FromArgb(Math.Max(0, Math.Min(255, alpha)), contrast);
            Rectangle content = new Rectangle(
                Math.Max(20, ClientSize.Width / 10),
                Math.Max(20, ClientSize.Height / 3),
                Math.Max(1, ClientSize.Width * 8 / 10),
                Math.Max(1, ClientSize.Height / 3));

            using (SolidBrush brush = new SolidBrush(drawColor))
            using (StringFormat format = new StringFormat())
            {
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Near;
                graphics.DrawString("清洁模式技术原型已开启", introTitleFont, brush, content, format);

                Rectangle body = new Rectangle(content.X, content.Y + (int)(70 * NativeMethods.GetScaleForWindow(Handle)), content.Width, content.Height);
                graphics.DrawString(
                    "此窗口正在接收并消费输入\r\n长按右上角 3 秒退出，或按 Esc / Alt+F4",
                    introBodyFont,
                    brush,
                    body,
                    format);
            }
        }

        private void DrawExitControl(Graphics graphics)
        {
            Rectangle rectangle = ExitRectangle;
            Color contrast = ThemePalette.Contrast(BackColor);
            double progress = exitTracker.Progress(windowLifetime.ElapsedMilliseconds);

            using (SolidBrush background = new SolidBrush(Color.FromArgb(38, contrast)))
            using (Pen border = new Pen(Color.FromArgb(190, contrast), Math.Max(1.0f, NativeMethods.GetScaleForWindow(Handle))))
            using (SolidBrush foreground = new SolidBrush(contrast))
            using (StringFormat format = new StringFormat())
            {
                graphics.FillRectangle(background, rectangle);
                graphics.DrawRectangle(border, rectangle);
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;

                string text = progress <= 0.0
                    ? "长按 3 秒退出"
                    : string.Format(CultureInfo.InvariantCulture, "继续按住 {0:0.0} 秒", Math.Max(0.0, 3.0 - (progress * 3.0)));
                graphics.DrawString(text, exitFont, foreground, rectangle, format);

                if (progress > 0.0)
                {
                    Rectangle bar = new Rectangle(rectangle.X, rectangle.Bottom - Math.Max(4, (int)(6 * NativeMethods.GetScaleForWindow(Handle))), (int)(rectangle.Width * progress), Math.Max(4, (int)(6 * NativeMethods.GetScaleForWindow(Handle))));
                    graphics.FillRectangle(foreground, bar);
                }
            }
        }

        private void ApplyTargetBounds(string reason)
        {
            Screen target = Screen.AllScreens.FirstOrDefault(screen => screen.DeviceName.Equals(targetDeviceName, StringComparison.OrdinalIgnoreCase));
            if (target == null)
            {
                target = Screen.PrimaryScreen;
            }

            Rectangle bounds = target.Bounds;
            SetBounds(bounds.X, bounds.Y, bounds.Width, bounds.Height, BoundsSpecified.All);
            if (IsHandleCreated)
            {
                NativeMethods.EnsureTopMost(Handle);
            }

            log.Write(
                "overlay",
                "bounds_applied",
                string.Format(CultureInfo.InvariantCulture, "reason={0};screen={1};bounds={2},{3},{4},{5}", reason, target.DeviceName, bounds.X, bounds.Y, bounds.Width, bounds.Height));
        }

        private void SafeClose(string reason)
        {
            if (closing)
            {
                return;
            }

            closing = true;
            log.Write("overlay", "close_requested", "reason=" + reason);
            Close();
        }

        private static bool IsPointerMessage(int messageId)
        {
            return messageId == NativeMethods.WM_POINTERDOWN
                || messageId == NativeMethods.WM_POINTERUPDATE
                || messageId == NativeMethods.WM_POINTERUP
                || messageId == NativeMethods.WM_POINTERENTER
                || messageId == NativeMethods.WM_POINTERLEAVE
                || messageId == NativeMethods.WM_POINTERCAPTURECHANGED;
        }

        internal static bool IsGestureMessage(int messageId)
        {
            return messageId == NativeMethods.WM_GESTURE
                || messageId == NativeMethods.WM_GESTURENOTIFY;
        }

        private static string PointerMessageName(int messageId)
        {
            if (messageId == NativeMethods.WM_POINTERDOWN) return "pointer_down";
            if (messageId == NativeMethods.WM_POINTERUPDATE) return "pointer_update";
            if (messageId == NativeMethods.WM_POINTERUP) return "pointer_up";
            if (messageId == NativeMethods.WM_POINTERENTER) return "pointer_enter";
            if (messageId == NativeMethods.WM_POINTERLEAVE) return "pointer_leave";
            if (messageId == NativeMethods.WM_POINTERCAPTURECHANGED) return "pointer_capture_changed";
            return "pointer_unknown";
        }
    }
}
