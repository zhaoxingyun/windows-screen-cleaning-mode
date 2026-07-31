using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Windows.Forms;

namespace ScreenCleaningWizard.M0
{
    internal sealed class InputRecorderForm : Form
    {
        private const int WM_APP_RESET_COUNTERS = 0x8001;
        private readonly PrototypeOptions options;
        private readonly PrototypeLog log;
        private readonly Dictionary<string, long> counters;
        private readonly Stopwatch lifetime;
        private readonly Timer timer;
        private readonly Font titleFont;
        private readonly Font bodyFont;
        private readonly Font counterFont;
        private bool closing;

        public InputRecorderForm(PrototypeOptions options)
        {
            this.options = options;
            log = new PrototypeLog(options.LogDirectory, "recorder");
            counters = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            lifetime = Stopwatch.StartNew();

            Text = "M0 底层输入事件记录器";
            Name = "M0InputRecorderForm";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = true;
            TopMost = false;
            KeyPreview = true;
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = Color.FromArgb(245, 247, 250);
            ForeColor = Color.FromArgb(25, 30, 38);
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint, true);

            titleFont = new Font("Segoe UI", 24.0f, FontStyle.Bold, GraphicsUnit.Point);
            bodyFont = new Font("Segoe UI", 12.0f, FontStyle.Regular, GraphicsUnit.Point);
            counterFont = new Font("Consolas", 12.0f, FontStyle.Regular, GraphicsUnit.Point);

            Screen target = options.ResolveScreen();
            Rectangle bounds = target.Bounds;
            SetBounds(bounds.X, bounds.Y, bounds.Width, bounds.Height, BoundsSpecified.All);

            timer = new Timer();
            timer.Interval = 100;
            timer.Tick += OnTimerTick;

            log.Write(
                "recorder",
                "process_started",
                string.Format(CultureInfo.InvariantCulture, "screen={0};bounds={1},{2},{3},{4}", target.DeviceName, bounds.X, bounds.Y, bounds.Width, bounds.Height));
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            Activate();
            Focus();
            timer.Start();
            log.Write("recorder", "window_shown", "elapsed_ms=" + log.ElapsedMilliseconds);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Escape)
            {
                e.Handled = true;
                CloseSafely("escape");
                return;
            }

            if (e.KeyCode == Keys.R)
            {
                e.Handled = true;
                ResetCounters("source=keyboard");
                return;
            }

            if (e.KeyCode == Keys.S)
            {
                e.Handled = true;
                WriteSummary("manual_snapshot");
                Invalidate();
                return;
            }

            base.OnKeyDown(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            Increment("mouse_down");
            log.Write("recorder", "mouse_down", -1, "mouse", e.X, e.Y, "button=" + e.Button);
            Invalidate();
            base.OnMouseDown(e);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            Increment("mouse_up");
            log.Write("recorder", "mouse_up", -1, "mouse", e.X, e.Y, "button=" + e.Button);
            Invalidate();
            base.OnMouseUp(e);
        }

        protected override void OnMouseClick(MouseEventArgs e)
        {
            Increment("mouse_click");
            log.Write("recorder", "mouse_click", -1, "mouse", e.X, e.Y, "button=" + e.Button);
            Invalidate();
            base.OnMouseClick(e);
        }

        protected override void OnMouseDoubleClick(MouseEventArgs e)
        {
            Increment("mouse_double_click");
            log.Write("recorder", "mouse_double_click", -1, "mouse", e.X, e.Y, "button=" + e.Button);
            Invalidate();
            base.OnMouseDoubleClick(e);
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            Increment("mouse_move");
            base.OnMouseMove(e);
        }

        protected override void OnMouseWheel(MouseEventArgs e)
        {
            Increment("mouse_wheel");
            log.Write("recorder", "mouse_wheel", -1, "mouse", e.X, e.Y, "delta=" + e.Delta);
            Invalidate();
            base.OnMouseWheel(e);
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg == WM_APP_RESET_COUNTERS)
            {
                ResetCounters("source=acceptance_watcher");
                message.Result = IntPtr.Zero;
                return;
            }

            if (IsPointerMessage(message.Msg))
            {
                PointerSnapshot snapshot = NativeMethods.ReadPointer(message.WParam, message.LParam);
                Point clientPoint = PointToClient(new Point(snapshot.ScreenX, snapshot.ScreenY));
                string messageName = PointerMessageName(message.Msg);
                string counterName = "pointer_" + snapshot.Type.ToString().ToLowerInvariant() + "_" + messageName.Substring("pointer_".Length);
                Increment(counterName);
                log.Write(
                    "recorder",
                    messageName,
                    snapshot.Id,
                    snapshot.Type.ToString(),
                    clientPoint.X,
                    clientPoint.Y,
                    "canceled=" + snapshot.IsCanceled);
                Invalidate();
                message.Result = IntPtr.Zero;
                return;
            }

            base.WndProc(ref message);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            e.Graphics.Clear(BackColor);
            e.Graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;

            float scale = IsHandleCreated ? NativeMethods.GetScaleForWindow(Handle) : 1.0f;
            int margin = Math.Max(24, (int)(36 * scale));
            Rectangle titleArea = new Rectangle(margin, margin, Math.Max(1, ClientSize.Width - (2 * margin)), (int)(90 * scale));

            using (SolidBrush foreground = new SolidBrush(ForeColor))
            using (SolidBrush targetBackground = new SolidBrush(Color.FromArgb(228, 234, 242)))
            using (Pen targetBorder = new Pen(Color.FromArgb(80, 105, 135), Math.Max(1.0f, 2 * scale)))
            {
                e.Graphics.DrawString("M0 底层输入事件记录器", titleFont, foreground, titleArea);
                Rectangle instructions = new Rectangle(margin, margin + (int)(58 * scale), titleArea.Width, (int)(70 * scale));
                e.Graphics.DrawString(
                    "先按 R 清零，再启动清洁层并执行擦拭。退出清洁层后，此页面的事件计数应保持为 0。\r\nR：清零　S：写入快照　Esc：关闭记录器",
                    bodyFont,
                    foreground,
                    instructions);

                Rectangle target = new Rectangle(
                    margin,
                    margin + (int)(145 * scale),
                    Math.Max(200, ClientSize.Width * 3 / 5),
                    Math.Max(180, ClientSize.Height - margin * 2 - (int)(145 * scale)));
                e.Graphics.FillRectangle(targetBackground, target);
                e.Graphics.DrawRectangle(targetBorder, target);
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    e.Graphics.DrawString("底层事件测试区域\r\n清洁层开启后请在此区域点击、滑动和多点擦拭", bodyFont, foreground, target, format);
                }

                int countersX = target.Right + margin;
                int countersWidth = Math.Max(1, ClientSize.Width - countersX - margin);
                Rectangle counterArea = new Rectangle(countersX, target.Y, countersWidth, target.Height);
                e.Graphics.DrawString(BuildCounterText(), counterFont, foreground, counterArea);
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            closing = true;
            timer.Stop();
            WriteSummary("window_closing");
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            lifetime.Stop();
            log.Write("recorder", "window_closed", "lifetime_ms=" + lifetime.ElapsedMilliseconds);
            timer.Dispose();
            titleFont.Dispose();
            bodyFont.Dispose();
            counterFont.Dispose();
            log.Dispose();
            base.OnFormClosed(e);
        }

        private void OnTimerTick(object sender, EventArgs e)
        {
            if (options.AutoCloseMilliseconds > 0 && lifetime.ElapsedMilliseconds >= options.AutoCloseMilliseconds)
            {
                CloseSafely("auto_close");
            }
        }

        private void CloseSafely(string reason)
        {
            if (closing)
            {
                return;
            }

            closing = true;
            log.Write("recorder", "close_requested", "reason=" + reason);
            Close();
        }

        private void Increment(string key)
        {
            long value;
            counters.TryGetValue(key, out value);
            counters[key] = value + 1;
        }

        private void ResetCounters(string details)
        {
            counters.Clear();
            log.Write("recorder", "counters_reset", details);
            Invalidate();
        }

        private string BuildCounterText()
        {
            StringBuilder builder = new StringBuilder();
            builder.AppendLine("事件计数");
            builder.AppendLine("──────────────");
            if (counters.Count == 0)
            {
                builder.AppendLine("暂无事件");
            }
            else
            {
                foreach (KeyValuePair<string, long> pair in counters.OrderBy(item => item.Key, StringComparer.OrdinalIgnoreCase))
                {
                    builder.Append(pair.Key.PadRight(28));
                    builder.AppendLine(pair.Value.ToString(CultureInfo.InvariantCulture));
                }
            }

            builder.AppendLine();
            builder.AppendLine("日志：");
            builder.AppendLine(log.FilePath);
            return builder.ToString();
        }

        private void WriteSummary(string eventName)
        {
            string details = counters.Count == 0
                ? "total=0"
                : string.Join(";", counters.OrderBy(item => item.Key).Select(item => item.Key + "=" + item.Value));
            log.Write("recorder", eventName, details);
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
