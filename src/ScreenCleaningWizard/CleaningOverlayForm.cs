using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace ScreenCleaningWizard
{
    internal sealed class CleaningOverlayForm : Form, ICleaningSession
    {
        private const long MouseContactId = -1;
        private const int LeftMouseButtonMask = 0x0001;
        private const int DisplayRetryIntervalMilliseconds = 100;
        private const int DisplayRetryTimeoutMilliseconds = 2000;
        private readonly CleaningConfiguration configuration;
        private readonly string targetDeviceName;
        private readonly string targetStableIdentity;
        private readonly bool targetWasPrimary;
        private readonly IDisplayTargetService displayTargets;
        private readonly IOverlayProtection protection;
        private readonly StructuredLog log;
        private readonly Stopwatch lifetime;
        private readonly Timer protectionTimer;
        private readonly Timer holdTimer;
        private readonly Timer displayRetryTimer;
        private readonly Font introTitleFont;
        private readonly Font introBodyFont;
        private readonly Font exitFont;
        private readonly InputAggregateCounters inputCounters;
        private readonly HoldToExitTracker holdTracker;
        private CleaningSessionCloseReason closeReason;
        private string closeUserMessage;
        private bool closeReasonAssigned;
        private bool closing;
        private bool closedRaised;
        private bool resourcesDisposed;
        private bool lifecycleEventsSubscribed;
        private string pendingDisplayReason;
        private long displayRetryDeadlineMilliseconds;
        private int displayRetryAttempts;

        public CleaningOverlayForm(
            CleaningConfiguration configuration,
            DisplayTarget target,
            IDisplayTargetService displayTargets,
            IOverlayProtection protection,
            StructuredLog log,
            bool automationVisible = false)
        {
            if (configuration == null) throw new ArgumentNullException("configuration");
            if (target == null) throw new ArgumentNullException("target");
            if (displayTargets == null) throw new ArgumentNullException("displayTargets");
            if (protection == null) throw new ArgumentNullException("protection");
            if (log == null) throw new ArgumentNullException("log");
            this.configuration = configuration;
            this.displayTargets = displayTargets;
            this.protection = protection;
            this.log = log;
            targetDeviceName = target.DeviceName;
            targetStableIdentity = target.StableIdentity;
            targetWasPrimary = target.Primary;
            lifetime = Stopwatch.StartNew();
            inputCounters = new InputAggregateCounters();
            holdTracker = new HoldToExitTracker();

            Text = "屏幕清洁模式 - 清洁中";
            Name = "CleaningOverlayForm";
            AccessibleName = "屏幕清洁模式清洁层";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = automationVisible;
            ShowIcon = false;
            TopMost = true;
            KeyPreview = true;
            AutoScaleMode = AutoScaleMode.Dpi;
            BackColor = ThemePalette.Resolve(configuration);
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint, true);
            SetBounds(target.Bounds.X, target.Bounds.Y, target.Bounds.Width, target.Bounds.Height, BoundsSpecified.All);

            introTitleFont = new Font("Microsoft YaHei UI", 26.0f, FontStyle.Bold, GraphicsUnit.Point);
            introBodyFont = new Font("Microsoft YaHei UI", 14.0f, FontStyle.Regular, GraphicsUnit.Point);
            exitFont = new Font("Microsoft YaHei UI", 11.0f, FontStyle.Bold, GraphicsUnit.Point);

            protectionTimer = new Timer { Interval = 100 };
            protectionTimer.Tick += OnProtectionTimerTick;
            holdTimer = new Timer { Interval = 50 };
            holdTimer.Tick += OnHoldTimerTick;
            displayRetryTimer = new Timer { Interval = DisplayRetryIntervalMilliseconds };
            displayRetryTimer.Tick += OnDisplayRetryTimerTick;
            log.Write(
                "overlay",
                "session_created",
                ApplicationState.Entering,
                "screen=" + targetDeviceName + ";configuration=" + configuration);
        }

        public event EventHandler<CleaningSessionClosedEventArgs> SessionClosed;

        public bool IsActive { get; private set; }

        internal string TargetDeviceName
        {
            get { return targetDeviceName; }
        }

        internal Rectangle ExitPlaceholderBounds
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

        internal void StartSession()
        {
            if (IsActive) throw new InvalidOperationException("清洁层已经启动。");
            Show();
            ApplyCurrentTarget("shown");
            IsActive = true;
            Activate();
            Focus();
            SubscribeLifecycleEvents();
            protectionTimer.Start();
            log.Write(
                "overlay",
                "window_shown",
                ApplicationState.Cleaning,
                string.Format(
                    CultureInfo.InvariantCulture,
                    "elapsed_ms={0};screen={1};bounds={2},{3},{4},{5}",
                    lifetime.ElapsedMilliseconds,
                    targetDeviceName,
                    Bounds.X,
                    Bounds.Y,
                    Bounds.Width,
                    Bounds.Height));
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            NativeMethods.BlockAllTouchGestures(Handle);
            log.Write("overlay", "gesture_blocking_enabled", ApplicationState.Entering, "scope=windows_touch_gestures");
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Escape)
            {
                e.Handled = true;
                e.SuppressKeyPress = true;
                RequestClose(CleaningSessionCloseReason.UserRequested, null, "escape");
                return;
            }

            base.OnKeyDown(e);
        }

        protected override bool ProcessCmdKey(ref Message message, Keys keyData)
        {
            if (keyData == (Keys.Alt | Keys.F4))
            {
                RequestClose(CleaningSessionCloseReason.UserRequested, null, "alt_f4");
                return true;
            }

            return base.ProcessCmdKey(ref message, keyData);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            e.Graphics.Clear(BackColor);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            DrawIntro(e.Graphics);
            DrawExitPlaceholder(e.Graphics);
        }

        protected override void WndProc(ref Message message)
        {
            if (InputMessagePolicy.IsGestureMessage(message.Msg))
            {
                inputCounters.RecordGesture();
                if (message.Msg == NativeMethods.WM_GESTURE)
                {
                    NativeMethods.ConsumeGesture(message.LParam);
                }
                else
                {
                    try
                    {
                        NativeMethods.BlockAllTouchGestures(Handle);
                    }
                    catch (Exception exception)
                    {
                        FailProtection(CleaningSessionCloseReason.ProtectionLost, "gesture_refresh", exception);
                    }
                }

                message.Result = IntPtr.Zero;
                return;
            }

            if (InputMessagePolicy.IsPointerMessage(message.Msg))
            {
                PointerSnapshot snapshot = NativeMethods.ReadPointer(message.WParam);
                inputCounters.RecordPointer(message.Msg, snapshot);
                HandlePointerForExit(message.Msg, snapshot);
                message.Result = IntPtr.Zero;
                return;
            }

            if (InputMessagePolicy.IsSuppressedMouseMessage(message.Msg))
            {
                inputCounters.RecordMouse();
                if (!NativeMethods.IsPromotedPointerMouseMessage())
                {
                    HandleMouseForExit(message);
                }
                message.Result = IntPtr.Zero;
                return;
            }

            if (message.Msg == NativeMethods.WM_DISPLAYCHANGE || message.Msg == NativeMethods.WM_DPICHANGED)
            {
                int displayMessage = message.Msg;
                Size displayResolution = Size.Empty;
                bool hasPrimaryResolution = displayMessage == NativeMethods.WM_DISPLAYCHANGE
                    && targetWasPrimary
                    && NativeMethods.TryReadDisplayResolution(message.LParam, out displayResolution);
                BeginInvoke(new MethodInvoker(delegate
                {
                    if (closing || IsDisposed) return;
                    if (hasPrimaryResolution)
                    {
                        try
                        {
                            ApplyBounds(
                                new Rectangle(0, 0, displayResolution.Width, displayResolution.Height),
                                "display_change_hint",
                                targetDeviceName);
                        }
                        catch (OverlayBoundsMismatchException exception)
                        {
                            log.Write(
                                "overlay",
                                "display_change_hint_deferred",
                                ApplicationState.Cleaning,
                                "error_type=" + exception.GetType().Name);
                        }
                        catch (Exception exception)
                        {
                            FailProtection(CleaningSessionCloseReason.ProtectionLost, "display_change_hint", exception);
                            return;
                        }
                    }

                    BeginDisplayTargetRevalidation(
                        displayMessage == NativeMethods.WM_DISPLAYCHANGE ? "display_change" : "dpi_change");
                }));
            }

            base.WndProc(ref message);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!closeReasonAssigned)
            {
                closeReason = CleaningSessionCloseReason.UserRequested;
                closeReasonAssigned = true;
            }

            closing = true;
            UnsubscribeLifecycleEvents();
            protectionTimer.Stop();
            holdTimer.Stop();
            displayRetryTimer.Stop();
            holdTracker.CancelAll();
            Capture = false;
            IsActive = false;
            log.Write("overlay", "window_closing", ApplicationState.Exiting, "reason=" + closeReason);
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            lifetime.Stop();
            log.Write(
                "overlay",
                "input_summary",
                ApplicationState.Exiting,
                inputCounters.ToLogDetails());
            log.Write(
                "overlay",
                "window_closed",
                ApplicationState.Configuring,
                "reason=" + closeReason + ";lifetime_ms=" + lifetime.ElapsedMilliseconds);

            DisposeOwnedResources();
            base.OnFormClosed(e);
            RaiseClosed();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing) DisposeOwnedResources();

            base.Dispose(disposing);
        }

        private void OnProtectionTimerTick(object sender, EventArgs e)
        {
            if (closing) return;
            long elapsed = lifetime.ElapsedMilliseconds;
            if (elapsed < IntroPresentation.DurationMilliseconds)
            {
                Invalidate();
            }
            else if (protectionTimer.Interval != 1000)
            {
                protectionTimer.Interval = 1000;
                Invalidate();
            }

            if (!string.IsNullOrEmpty(pendingDisplayReason)) return;

            try
            {
                ApplyCurrentTarget("periodic_check");
            }
            catch (OverlayBoundsMismatchException exception)
            {
                log.Write(
                    "overlay",
                    "display_transition_retry_scheduled",
                    ApplicationState.Cleaning,
                    "source=periodic_check;error_type=" + exception.GetType().Name);
                BeginDisplayTargetRevalidation("display_change");
            }
            catch (Exception exception)
            {
                FailProtection(CleaningSessionCloseReason.ProtectionLost, "periodic_check", exception);
            }
        }

        private void BeginDisplayTargetRevalidation(string reason)
        {
            if (closing || IsDisposed) return;
            if (string.IsNullOrEmpty(pendingDisplayReason))
            {
                displayRetryDeadlineMilliseconds = lifetime.ElapsedMilliseconds + DisplayRetryTimeoutMilliseconds;
                displayRetryAttempts = 0;
            }

            pendingDisplayReason = reason;
            TryCompleteDisplayTargetRevalidation();
        }

        private void OnDisplayRetryTimerTick(object sender, EventArgs e)
        {
            TryCompleteDisplayTargetRevalidation();
        }

        private void TryCompleteDisplayTargetRevalidation()
        {
            if (closing || IsDisposed || string.IsNullOrEmpty(pendingDisplayReason))
            {
                displayRetryTimer.Stop();
                return;
            }

            displayRetryAttempts++;
            DisplayTarget target;
            bool resolved = false;
            Exception resolutionException = null;
            try
            {
                resolved = displayTargets.TryResolve(targetDeviceName, targetStableIdentity, out target);
            }
            catch (Exception exception)
            {
                target = null;
                resolutionException = exception;
            }

            if (resolved)
            {
                string reason = pendingDisplayReason;
                int attempts = displayRetryAttempts;
                try
                {
                    ApplyTarget(target, reason);
                    ClearDisplayTargetRevalidation();
                    Invalidate();
                    if (attempts > 1)
                    {
                        log.Write(
                            "overlay",
                            "display_target_stabilized",
                            ApplicationState.Cleaning,
                            "reason=" + reason + ";attempts=" + attempts);
                    }
                }
                catch (OverlayBoundsMismatchException exception)
                {
                    resolutionException = exception;
                    resolved = false;
                }
                catch (Exception exception)
                {
                    ClearDisplayTargetRevalidation();
                    FailProtection(CleaningSessionCloseReason.ProtectionLost, reason + "_protection", exception);
                    return;
                }
                if (resolved) return;
            }

            if (lifetime.ElapsedMilliseconds >= displayRetryDeadlineMilliseconds)
            {
                int attempts = displayRetryAttempts;
                string reason = pendingDisplayReason;
                ClearDisplayTargetRevalidation();
                FailProtection(
                    CleaningSessionCloseReason.DisplayTargetLost,
                    reason,
                    resolutionException ?? new InvalidOperationException("目标显示器在显示变化稳定窗口结束后仍不可用。"));
                return;
            }

            if (!displayRetryTimer.Enabled)
            {
                log.Write(
                    "overlay",
                    "display_target_retry_scheduled",
                    ApplicationState.Cleaning,
                    "reason=" + pendingDisplayReason + ";interval_ms=" + DisplayRetryIntervalMilliseconds
                        + ";timeout_ms=" + DisplayRetryTimeoutMilliseconds);
                displayRetryTimer.Start();
            }
        }

        private void ClearDisplayTargetRevalidation()
        {
            displayRetryTimer.Stop();
            pendingDisplayReason = null;
            displayRetryDeadlineMilliseconds = 0;
            displayRetryAttempts = 0;
        }

        private void SubscribeLifecycleEvents()
        {
            if (lifecycleEventsSubscribed) return;
            SystemEvents.SessionSwitch += OnSessionSwitch;
            SystemEvents.PowerModeChanged += OnPowerModeChanged;
            lifecycleEventsSubscribed = true;
        }

        private void UnsubscribeLifecycleEvents()
        {
            if (!lifecycleEventsSubscribed) return;
            SystemEvents.SessionSwitch -= OnSessionSwitch;
            SystemEvents.PowerModeChanged -= OnPowerModeChanged;
            lifecycleEventsSubscribed = false;
        }

        private void OnSessionSwitch(object sender, SessionSwitchEventArgs e)
        {
            log.Write(
                "lifecycle",
                OverlayLifecyclePolicy.RequiresRevalidation(e.Reason) ? "session_returned" : "session_left",
                ApplicationState.Cleaning,
                "reason=" + e.Reason);
            if (OverlayLifecyclePolicy.RequiresRevalidation(e.Reason))
            {
                RevalidateAfterLifecycle("session_" + e.Reason);
            }
        }

        private void OnPowerModeChanged(object sender, PowerModeChangedEventArgs e)
        {
            log.Write(
                "lifecycle",
                OverlayLifecyclePolicy.RequiresRevalidation(e.Mode) ? "power_resumed" : "power_changed",
                ApplicationState.Cleaning,
                "mode=" + e.Mode);
            if (OverlayLifecyclePolicy.RequiresRevalidation(e.Mode))
            {
                RevalidateAfterLifecycle("power_" + e.Mode);
            }
        }

        private void RevalidateAfterLifecycle(string reason)
        {
            if (closing || IsDisposed || !IsHandleCreated) return;
            try
            {
                BeginInvoke(new MethodInvoker(delegate
                {
                    if (closing || IsDisposed) return;
                    try
                    {
                        ApplyCurrentTarget(reason);
                        Activate();
                        Focus();
                        Invalidate();
                        log.Write("lifecycle", "overlay_revalidated", ApplicationState.Cleaning, "reason=" + reason);
                    }
                    catch (Exception exception)
                    {
                        FailProtection(CleaningSessionCloseReason.ProtectionLost, reason, exception);
                    }
                }));
            }
            catch (InvalidOperationException)
            {
                // The form may already be closing while the system event is being delivered.
            }
        }

        private void OnHoldTimerTick(object sender, EventArgs e)
        {
            if (closing)
            {
                holdTimer.Stop();
                return;
            }

            if (holdTracker.Advance(lifetime.ElapsedMilliseconds))
            {
                CompleteHoldToExit("timer");
                return;
            }

            if (!holdTracker.IsHolding) holdTimer.Stop();
            Invalidate(ExitPlaceholderBounds);
        }

        private void HandlePointerForExit(int messageId, PointerSnapshot snapshot)
        {
            bool hasLocation = snapshot.HasLocation;
            bool inside = hasLocation && ExitPlaceholderBounds.Contains(
                PointToClient(new Point(snapshot.ScreenX, snapshot.ScreenY)));
            long contactId = snapshot.Id;
            long now = lifetime.ElapsedMilliseconds;

            if (messageId == NativeMethods.WM_POINTERDOWN)
            {
                if (holdTracker.Begin(contactId, inside, now)) StartHold("pointer_" + snapshot.Type);
                return;
            }

            if (messageId == NativeMethods.WM_POINTERUPDATE)
            {
                if (holdTracker.Move(contactId, inside)) CancelHold("pointer_moved_out");
                return;
            }

            if (messageId == NativeMethods.WM_POINTERUP)
            {
                bool wasHolding = holdTracker.IsHolding;
                if (holdTracker.End(contactId, inside, snapshot.IsCanceled, now))
                {
                    CompleteHoldToExit("pointer_up");
                }
                else if (wasHolding && !holdTracker.IsHolding)
                {
                    CancelHold(snapshot.IsCanceled ? "pointer_canceled" : "pointer_released_early");
                }
                return;
            }

            if (messageId == NativeMethods.WM_POINTERLEAVE
                || messageId == NativeMethods.WM_POINTERCAPTURECHANGED)
            {
                bool wasHolding = holdTracker.IsHolding;
                holdTracker.End(contactId, false, true, now);
                if (wasHolding && !holdTracker.IsHolding) CancelHold("pointer_capture_lost");
            }
        }

        private void HandleMouseForExit(Message message)
        {
            Point clientPoint = NativeMethods.ReadClientPoint(message.LParam);
            bool inside = ExitPlaceholderBounds.Contains(clientPoint);
            long now = lifetime.ElapsedMilliseconds;

            if (message.Msg == NativeMethods.WM_LBUTTONDOWN)
            {
                if (holdTracker.Begin(MouseContactId, inside, now))
                {
                    Capture = true;
                    StartHold("mouse");
                }
                return;
            }

            if (message.Msg == NativeMethods.WM_MOUSEMOVE && holdTracker.IsHolding)
            {
                bool leftButtonPressed = (message.WParam.ToInt64() & LeftMouseButtonMask) != 0;
                if (!leftButtonPressed)
                {
                    holdTracker.End(MouseContactId, inside, true, now);
                    Capture = false;
                    CancelHold("mouse_capture_lost");
                }
                else if (holdTracker.Move(MouseContactId, inside))
                {
                    Capture = false;
                    CancelHold("mouse_moved_out");
                }
                return;
            }

            if (message.Msg == NativeMethods.WM_LBUTTONUP)
            {
                bool wasHolding = holdTracker.IsHolding;
                Capture = false;
                if (holdTracker.End(MouseContactId, inside, false, now))
                {
                    CompleteHoldToExit("mouse_up");
                }
                else if (wasHolding && !holdTracker.IsHolding)
                {
                    CancelHold("mouse_released_early");
                }
            }
        }

        private void StartHold(string source)
        {
            holdTimer.Start();
            log.Write("overlay", "exit_hold_started", ApplicationState.ExitHolding, "source=" + source);
            Invalidate(ExitPlaceholderBounds);
        }

        private void CancelHold(string reason)
        {
            holdTimer.Stop();
            log.Write("overlay", "exit_hold_canceled", ApplicationState.Cleaning, "reason=" + reason);
            Invalidate(ExitPlaceholderBounds);
        }

        private void CompleteHoldToExit(string source)
        {
            holdTimer.Stop();
            log.Write(
                "overlay",
                "exit_hold_completed",
                ApplicationState.Exiting,
                "source=" + source + ";required_ms=" + HoldToExitTracker.RequiredMilliseconds);
            RequestClose(CleaningSessionCloseReason.UserRequested, null, "hold_to_exit");
        }

        private void ApplyCurrentTarget(string reason)
        {
            DisplayTarget target;
            if (!displayTargets.TryResolve(targetDeviceName, targetStableIdentity, out target))
            {
                throw new InvalidOperationException("目标显示器已不可用。");
            }

            ApplyTarget(target, reason);
        }

        private void ApplyTarget(DisplayTarget target, string reason)
        {
            ApplyBounds(target.Bounds, reason, target.DeviceName);
        }

        private void ApplyBounds(Rectangle bounds, string reason, string deviceName)
        {
            SetBounds(bounds.X, bounds.Y, bounds.Width, bounds.Height, BoundsSpecified.All);
            if (IsHandleCreated)
            {
                protection.Apply(Handle, bounds);
            }

            if (!reason.Equals("periodic_check", StringComparison.Ordinal))
            {
                Rectangle exitBounds = ExitPlaceholderBounds;
                log.Write(
                    "overlay",
                    "bounds_applied",
                    ApplicationState.Cleaning,
                    string.Format(
                        CultureInfo.InvariantCulture,
                        "reason={0};screen={1};bounds={2},{3},{4},{5};dpi={6:0.##};exit_bounds={7},{8},{9},{10}",
                        reason,
                        deviceName,
                        bounds.X,
                        bounds.Y,
                        bounds.Width,
                        bounds.Height,
                        NativeMethods.GetScaleForWindow(Handle) * 96.0f,
                        exitBounds.X,
                        exitBounds.Y,
                        exitBounds.Width,
                        exitBounds.Height));
            }
        }

        private void FailProtection(CleaningSessionCloseReason reason, string source, Exception exception)
        {
            log.Write(
                "overlay",
                "protection_failed",
                ApplicationState.Cleaning,
                "source=" + source + ";error_type=" + exception.GetType().Name);
            RequestClose(reason, "清洁模式保护失效，已安全退出。", source);
        }

        private void RequestClose(CleaningSessionCloseReason reason, string userMessage, string source)
        {
            if (closing) return;
            closeReason = reason;
            closeUserMessage = userMessage;
            closeReasonAssigned = true;
            closing = true;
            log.Write("overlay", "close_requested", ApplicationState.Exiting, "reason=" + reason + ";source=" + source);
            Close();
        }

        private void DrawIntro(Graphics graphics)
        {
            int alpha = IntroPresentation.Alpha(lifetime.ElapsedMilliseconds);
            if (alpha <= 0) return;

            Color contrast = ThemePalette.Contrast(BackColor);
            Color drawColor = Color.FromArgb(alpha, contrast);
            float scale = IsHandleCreated ? NativeMethods.GetScaleForWindow(Handle) : 1.0f;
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
                graphics.DrawString("清洁模式已开启，触摸操作已被拦截", introTitleFont, brush, content, format);
                Rectangle body = new Rectangle(content.X, content.Y + (int)Math.Round(70 * scale), content.Width, content.Height);
                graphics.DrawString("长按右上角按钮 3 秒退出，或按 Esc 退出", introBodyFont, brush, body, format);
            }
        }

        private void DrawExitPlaceholder(Graphics graphics)
        {
            Rectangle rectangle = ExitPlaceholderBounds;
            Color contrast = ThemePalette.Contrast(BackColor);
            float scale = IsHandleCreated ? NativeMethods.GetScaleForWindow(Handle) : 1.0f;
            double progress = holdTracker.Progress(lifetime.ElapsedMilliseconds);
            using (SolidBrush background = new SolidBrush(Color.FromArgb(38, contrast)))
            using (SolidBrush progressBackground = new SolidBrush(Color.FromArgb(92, contrast)))
            using (Pen border = new Pen(Color.FromArgb(190, contrast), Math.Max(1.0f, scale)))
            using (SolidBrush foreground = new SolidBrush(contrast))
            using (StringFormat format = new StringFormat())
            {
                graphics.FillRectangle(background, rectangle);
                if (progress > 0)
                {
                    Rectangle progressRectangle = new Rectangle(
                        rectangle.X,
                        rectangle.Y,
                        Math.Min(rectangle.Width, Math.Max(1, (int)Math.Round(rectangle.Width * progress))),
                        rectangle.Height);
                    graphics.FillRectangle(progressBackground, progressRectangle);
                }
                graphics.DrawRectangle(border, rectangle);
                format.Alignment = StringAlignment.Center;
                format.LineAlignment = StringAlignment.Center;
                string text = holdTracker.IsHolding
                    ? string.Format(CultureInfo.InvariantCulture, "继续按住 {0:0.0} 秒", Math.Max(0, (HoldToExitTracker.RequiredMilliseconds * (1.0 - progress)) / 1000.0))
                    : "长按 3 秒退出";
                graphics.DrawString(text, exitFont, foreground, rectangle, format);
            }
        }

        private void RaiseClosed()
        {
            if (closedRaised) return;
            closedRaised = true;
            EventHandler<CleaningSessionClosedEventArgs> handler = SessionClosed;
            if (handler != null)
            {
                handler(this, new CleaningSessionClosedEventArgs(closeReason, closeUserMessage));
            }
        }

        private void DisposeOwnedResources()
        {
            if (resourcesDisposed) return;
            resourcesDisposed = true;
            UnsubscribeLifecycleEvents();
            protectionTimer.Dispose();
            holdTimer.Dispose();
            displayRetryTimer.Dispose();
            introTitleFont.Dispose();
            introBodyFont.Dispose();
            exitFont.Dispose();
        }
    }
}
