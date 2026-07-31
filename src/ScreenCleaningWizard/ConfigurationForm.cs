using System;
using System.Drawing;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal sealed class ConfigurationForm : Form
    {
        private readonly ConfigurationController controller;
        private readonly StructuredLog log;
        private readonly int smokeAutoCloseMilliseconds;
        private readonly int acceptanceAutoStartMilliseconds;
        private readonly IDeviceCapabilityService deviceCapabilities;
        private readonly INoTouchConfirmationService noTouchConfirmation;
        private readonly IApplicationThemeSource themeSource;
        private readonly bool ownsThemeSource;
        private readonly TableLayoutPanel shell;
        private readonly Panel navigationPanel;
        private readonly Panel navigationSelection;
        private readonly Panel navigationAccent;
        private readonly Label navigationTitle;
        private readonly Label navigationSubtitle;
        private readonly Label navigationItem;
        private readonly TableLayoutPanel contentHost;
        private readonly TableLayoutPanel contentScrollLayout;
        private readonly Panel scrollPanel;
        private readonly FluentScrollBar verticalScrollBar;
        private readonly TableLayoutPanel root;
        private readonly Panel actionPanel;
        private readonly Label breadcrumbLabel;
        private readonly Label titleLabel;
        private readonly Label descriptionLabel;
        private readonly FluentCard instructionCard;
        private readonly Label instructionCardTitle;
        private readonly Label instructionCardDescription;
        private readonly Label footerLabel;
        private readonly FluentCard themeCard;
        private readonly FluentCard colorCard;
        private readonly FluentCard brightnessCard;
        private readonly Label themeCardTitle;
        private readonly Label colorCardTitle;
        private readonly Label brightnessCardTitle;
        private readonly Label themeCardDescription;
        private readonly Label colorCardDescription;
        private readonly Label brightnessCardDescription;
        private readonly TableLayoutPanel themeLayout;
        private readonly FluentChoiceButton systemThemeButton;
        private readonly FluentChoiceButton lightThemeButton;
        private readonly FluentChoiceButton darkThemeButton;
        private readonly FluentSlider colorSlider;
        private readonly FluentSlider brightnessSlider;
        private readonly PreviewPanel preview;
        private readonly FluentPrimaryButton startButton;
        private readonly Label statusLabel;
        private readonly Label errorLabel;
        private AppThemePalette currentPalette;
        private Timer smokeTimer;
        private Timer acceptanceAutoStartTimer;
        private bool updatingControls;
        private readonly Icon windowIcon;

        public ConfigurationForm(
            ConfigurationController controller,
            StructuredLog log,
            int smokeAutoCloseMilliseconds,
            string startupNotice = null,
            int acceptanceAutoStartMilliseconds = 0,
            IDeviceCapabilityService deviceCapabilities = null,
            INoTouchConfirmationService noTouchConfirmation = null,
            IApplicationThemeSource applicationThemeSource = null)
        {
            if (controller == null) throw new ArgumentNullException("controller");
            if (log == null) throw new ArgumentNullException("log");
            this.controller = controller;
            this.log = log;
            this.smokeAutoCloseMilliseconds = smokeAutoCloseMilliseconds;
            this.acceptanceAutoStartMilliseconds = acceptanceAutoStartMilliseconds;
            this.deviceCapabilities = deviceCapabilities ?? new Win32DeviceCapabilityService();
            this.noTouchConfirmation = noTouchConfirmation ?? new WinFormsNoTouchConfirmationService();
            themeSource = applicationThemeSource ?? new WindowsApplicationThemeSource();
            ownsThemeSource = applicationThemeSource == null;

            Text = "屏幕清洁模式";
            Name = "ConfigurationForm";
            AccessibleName = "屏幕清洁模式配置页";
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(1040, 760);
            MinimumSize = new Size(860, 650);
            Font = new Font(SystemFonts.MessageBoxFont, SystemFonts.MessageBoxFont.Style);
            windowIcon = Icon.ExtractAssociatedIcon(typeof(ConfigurationForm).Assembly.Location);
            if (windowIcon != null) Icon = windowIcon;
            KeyPreview = true;

            shell = new TableLayoutPanel
            {
                Name = "ApplicationShell",
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                Margin = Padding.Empty,
                Padding = Padding.Empty
            };
            shell.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 220));
            shell.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            shell.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            Controls.Add(shell);

            navigationPanel = new Panel
            {
                Name = "SettingsNavigation",
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                Padding = new Padding(22, 30, 22, 24)
            };
            shell.Controls.Add(navigationPanel, 0, 0);

            navigationTitle = new Label
            {
                Text = "屏幕清洁",
                AutoSize = true,
                Location = new Point(24, 31),
                Font = new Font(Font.FontFamily, 15.0f, FontStyle.Bold, GraphicsUnit.Point),
                AccessibleName = "屏幕清洁"
            };
            navigationSubtitle = new Label
            {
                Text = "Windows 清洁工具",
                AutoSize = true,
                Location = new Point(25, 62),
                Font = new Font(Font.FontFamily, 8.5f, FontStyle.Regular, GraphicsUnit.Point)
            };
            navigationSelection = new Panel
            {
                Name = "SelectedNavigationItem",
                Location = new Point(14, 122),
                Size = new Size(192, 46),
                AccessibleName = "清洁模式，当前页面"
            };
            using (System.Drawing.Drawing2D.GraphicsPath navigationPath = FluentGeometry.RoundedRectangle(
                new Rectangle(0, 0, navigationSelection.Width, navigationSelection.Height),
                6))
            {
                navigationSelection.Region = new Region(navigationPath);
            }
            navigationAccent = new Panel
            {
                Location = new Point(0, 12),
                Size = new Size(3, 22)
            };
            navigationItem = new Label
            {
                Text = "清洁模式",
                AutoSize = false,
                Location = new Point(20, 0),
                Size = new Size(160, 46),
                TextAlign = ContentAlignment.MiddleLeft,
                Font = new Font(Font.FontFamily, 9.5f, FontStyle.Bold, GraphicsUnit.Point)
            };
            navigationSelection.Controls.Add(navigationAccent);
            navigationSelection.Controls.Add(navigationItem);
            navigationPanel.Controls.Add(navigationTitle);
            navigationPanel.Controls.Add(navigationSubtitle);
            navigationPanel.Controls.Add(navigationSelection);

            contentHost = new TableLayoutPanel
            {
                Name = "SettingsContentHost",
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                Padding = Padding.Empty,
                ColumnCount = 1,
                RowCount = 2
            };
            contentHost.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            contentHost.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            contentHost.RowStyles.Add(new RowStyle(SizeType.Absolute, 92));
            shell.Controls.Add(contentHost, 1, 0);

            actionPanel = new Panel
            {
                Name = "SettingsActionArea",
                Dock = DockStyle.Fill,
                Padding = new Padding(40, 15, 40, 17)
            };
            contentHost.Controls.Add(actionPanel, 0, 1);

            TableLayoutPanel actionLayout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                Margin = Padding.Empty,
                Padding = Padding.Empty
            };
            actionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            actionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 190));
            actionLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            actionPanel.Controls.Add(actionLayout);

            Panel statusPanel = new Panel { Dock = DockStyle.Fill, Margin = Padding.Empty };
            statusLabel = new Label
            {
                Name = "StateLabel",
                Text = "准备就绪",
                AutoSize = true,
                Location = new Point(0, 5),
                Font = new Font(Font.FontFamily, 9.5f, FontStyle.Bold, GraphicsUnit.Point),
                AccessibleName = "当前状态"
            };
            errorLabel = new Label
            {
                Name = "ErrorMessage",
                Text = string.Empty,
                AutoSize = false,
                Location = new Point(0, 30),
                Size = new Size(480, 25),
                AutoEllipsis = true,
                AccessibleName = "错误提示",
                AccessibleRole = AccessibleRole.Alert
            };
            statusPanel.Controls.Add(statusLabel);
            statusPanel.Controls.Add(errorLabel);
            actionLayout.Controls.Add(statusPanel, 0, 0);

            startButton = new FluentPrimaryButton
            {
                Name = "StartCleaningButton",
                Text = "开始清洁",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, 3, 0, 3),
                Font = new Font(Font.FontFamily, 10.5f, FontStyle.Bold, GraphicsUnit.Point),
                AccessibleName = "开始清洁",
                AccessibleDescription = "使用当前背景色和亮度进入清洁模式",
                TabIndex = 5
            };
            actionLayout.Controls.Add(startButton, 1, 0);

            scrollPanel = new Panel
            {
                Name = "ConfigurationScrollArea",
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                AutoScroll = false
            };
            verticalScrollBar = new FluentScrollBar
            {
                Name = "SettingsVerticalScrollBar",
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                TabIndex = 6
            };
            contentScrollLayout = new TableLayoutPanel
            {
                Name = "SettingsScrollableViewport",
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                Padding = Padding.Empty,
                ColumnCount = 2,
                RowCount = 1
            };
            contentScrollLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            contentScrollLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 14));
            contentScrollLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            contentScrollLayout.Controls.Add(scrollPanel, 0, 0);
            contentScrollLayout.Controls.Add(verticalScrollBar, 1, 0);
            contentHost.Controls.Add(contentScrollLayout, 0, 0);

            root = new TableLayoutPanel
            {
                Name = "ConfigurationContent",
                Location = Point.Empty,
                Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                Padding = new Padding(40, 26, 40, 28),
                ColumnCount = 1,
                RowCount = 9
            };
            for (int row = 0; row < root.RowCount; row++) root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            scrollPanel.Controls.Add(root);
            verticalScrollBar.ValueChanged += delegate
            {
                root.Location = new Point(0, -verticalScrollBar.Value);
            };
            root.SizeChanged += delegate { UpdateScrollRange(); };
            scrollPanel.SizeChanged += delegate { FitContentWidth(); };

            breadcrumbLabel = new Label
            {
                Name = "SettingsBreadcrumb",
                Text = "设置  ›  清洁模式",
                AutoSize = true,
                Margin = new Padding(0, 0, 0, 12),
                AccessibleName = "设置，清洁模式"
            };
            root.Controls.Add(breadcrumbLabel, 0, 0);

            titleLabel = new Label
            {
                Name = "ProductTitle",
                Text = "屏幕清洁",
                AutoSize = true,
                Font = new Font(Font.FontFamily, 24.0f, FontStyle.Bold, GraphicsUnit.Point),
                Margin = new Padding(0, 0, 0, 4),
                AccessibleName = "屏幕清洁"
            };
            root.Controls.Add(titleLabel, 0, 1);

            descriptionLabel = new Label
            {
                Name = "ProductDescription",
                Text = "保持设备开机并隔离擦拭产生的触摸操作，安全地清洁屏幕。",
                AutoSize = true,
                Margin = new Padding(0, 0, 0, 20),
                AccessibleName = "清洁模式说明"
            };
            root.Controls.Add(descriptionLabel, 0, 2);

            instructionCard = new FluentCard
            {
                Name = "ScreenSelectionInstruction",
                AccessibleName = "屏幕选择说明",
                Dock = DockStyle.Top,
                Height = 72,
                Padding = new Padding(20, 12, 20, 12),
                Margin = new Padding(0, 0, 0, 14)
            };
            TableLayoutPanel instructionLayout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                Margin = Padding.Empty,
                Padding = Padding.Empty
            };
            instructionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 142));
            instructionLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100.0f));
            instructionLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            instructionCardTitle = new Label
            {
                Name = "ScreenSelectionInstructionTitle",
                Text = "屏幕选择说明",
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Font = new Font(Font.FontFamily, 10.0f, FontStyle.Bold, GraphicsUnit.Point)
            };
            instructionCardDescription = new Label
            {
                Name = "ScreenSelectionInstructionText",
                Text = "要清洁哪块屏幕，就要把设置窗口放在对应屏幕的展示范围内。",
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                AccessibleName = "要清洁哪块屏幕，就要把设置窗口放在对应屏幕的展示范围内"
            };
            instructionLayout.Controls.Add(instructionCardTitle, 0, 0);
            instructionLayout.Controls.Add(instructionCardDescription, 1, 0);
            instructionCard.Controls.Add(instructionLayout);
            root.Controls.Add(instructionCard, 0, 3);

            preview = new PreviewPanel
            {
                Name = "CurrentPreview",
                Dock = DockStyle.Top,
                Height = 144,
                Margin = new Padding(0, 0, 0, 18)
            };
            root.Controls.Add(preview, 0, 4);

            Control themeControl;
            themeCard = CreateSettingCard(
                "应用主题",
                "选择应用界面的显示方式",
                "应用主题选择",
                out themeCardTitle,
                out themeCardDescription,
                out themeControl);
            themeLayout = (TableLayoutPanel)themeControl;
            systemThemeButton = CreateChoice("SystemThemeOption", "跟随系统", "应用主题：跟随系统", 0);
            lightThemeButton = CreateChoice("LightThemeOption", "明亮", "应用主题：明亮", 1);
            darkThemeButton = CreateChoice("DarkThemeOption", "暗黑", "应用主题：暗黑", 2);
            themeLayout.Controls.Add(systemThemeButton, 0, 0);
            themeLayout.Controls.Add(lightThemeButton, 1, 0);
            themeLayout.Controls.Add(darkThemeButton, 2, 0);
            root.Controls.Add(themeCard, 0, 5);

            colorSlider = new FluentSlider
            {
                Name = "BackgroundColorSlider",
                Labels = new[] { "黑色", "灰色", "白色" },
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                AccessibleName = "清洁背景颜色",
                TabIndex = 3
            };
            colorCard = CreateSettingCard(
                "清洁背景",
                "选择清洁模式使用的背景颜色",
                "背景色滑动设置",
                colorSlider,
                out colorCardTitle,
                out colorCardDescription);
            root.Controls.Add(colorCard, 0, 6);

            brightnessSlider = new FluentSlider
            {
                Name = "BackgroundBrightnessSlider",
                Labels = new[] { "低", "中", "高" },
                Dock = DockStyle.Fill,
                Margin = Padding.Empty,
                AccessibleName = "清洁背景亮度",
                TabIndex = 4
            };
            brightnessCard = CreateSettingCard(
                "背景亮度",
                "仅调整清洁背景，不会修改系统亮度",
                "背景亮度滑动设置，不会修改系统显示亮度",
                brightnessSlider,
                out brightnessCardTitle,
                out brightnessCardDescription);
            root.Controls.Add(brightnessCard, 0, 7);

            footerLabel = new Label
            {
                Name = "SystemSettingsNotice",
                Text = "应用主题与清洁背景彼此独立，不会更改 Windows 主题或系统显示亮度。",
                AutoSize = true,
                Margin = new Padding(2, 7, 0, 0),
                AccessibleName = "系统设置说明"
            };
            root.Controls.Add(footerLabel, 0, 8);

            systemThemeButton.CheckedChanged += delegate { if (!updatingControls && systemThemeButton.Checked) SelectApplicationTheme(ApplicationThemePreference.System); };
            lightThemeButton.CheckedChanged += delegate { if (!updatingControls && lightThemeButton.Checked) SelectApplicationTheme(ApplicationThemePreference.Light); };
            darkThemeButton.CheckedChanged += delegate { if (!updatingControls && darkThemeButton.Checked) SelectApplicationTheme(ApplicationThemePreference.Dark); };
            colorSlider.ValueChanged += delegate
            {
                if (!updatingControls) controller.SelectBackground(BackgroundFromSlider(colorSlider.Value));
            };
            brightnessSlider.ValueChanged += delegate
            {
                if (!updatingControls) controller.SelectBrightness((BackgroundBrightnessOption)brightnessSlider.Value);
            };
            startButton.Click += OnStartClick;
            controller.Changed += OnControllerChanged;
            themeSource.Changed += OnSystemThemeChanged;
            WireMouseWheel(root);
            UpdateVisualState();
            if (!string.IsNullOrWhiteSpace(startupNotice))
            {
                errorLabel.Text = startupNotice;
                log.Write("configuration", "startup_notice_shown", controller.State, "type=previous_abnormal_end");
            }

            AutoScaleDimensions = new SizeF(96.0f, 96.0f);
            AutoScaleMode = AutoScaleMode.Dpi;
            AcceptButton = startButton;
        }

        internal CleaningConfiguration CurrentConfiguration { get { return controller.Configuration; } }
        internal ApplicationState CurrentState { get { return controller.State; } }
        internal Color PreviewColor { get { return preview.PreviewColor; } }
        internal Button StartButtonForTesting { get { return startButton; } }
        internal EffectiveApplicationTheme EffectiveThemeForTesting
        {
            get { return ApplicationThemeResolver.Resolve(controller.Configuration.ApplicationTheme, themeSource.Current); }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyApplicationTheme();
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            FitToCurrentWorkingArea();
            verticalScrollBar.Value = 0;
            ApplyApplicationTheme();
            log.Write(
                "configuration",
                "configuration_shown",
                controller.State,
                "default=" + controller.Configuration
                    + ";effective_theme=" + EffectiveThemeForTesting
                    + ";bounds=" + Bounds.X + "," + Bounds.Y + "," + Bounds.Width + "," + Bounds.Height
                    + ";content=" + root.Width + "x" + root.Height
                    + ";scroll=fluent/" + verticalScrollBar.Visible + ";scroll_maximum=" + verticalScrollBar.Maximum);
            if (smokeAutoCloseMilliseconds > 0)
            {
                smokeTimer = new Timer { Interval = Math.Max(100, smokeAutoCloseMilliseconds) };
                smokeTimer.Tick += delegate { smokeTimer.Stop(); Close(); };
                smokeTimer.Start();
            }

            if (acceptanceAutoStartMilliseconds > 0)
            {
                acceptanceAutoStartTimer = new Timer { Interval = acceptanceAutoStartMilliseconds };
                acceptanceAutoStartTimer.Tick += delegate
                {
                    acceptanceAutoStartTimer.Stop();
                    log.Write("configuration", "acceptance_auto_start_triggered", controller.State, string.Empty);
                    startButton.PerformClick();
                };
                acceptanceAutoStartTimer.Start();
            }
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            FitContentWidth();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (smokeTimer != null) smokeTimer.Dispose();
            if (acceptanceAutoStartTimer != null) acceptanceAutoStartTimer.Dispose();
            controller.Changed -= OnControllerChanged;
            themeSource.Changed -= OnSystemThemeChanged;
            if (ownsThemeSource)
            {
                IDisposable disposable = themeSource as IDisposable;
                if (disposable != null) disposable.Dispose();
            }

            log.Write("application", "app_closed", controller.State, string.Empty);
            base.OnFormClosed(e);
            if (windowIcon != null) windowIcon.Dispose();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            controller.CloseActiveSession();
            base.OnFormClosing(e);
        }

        private void FitToCurrentWorkingArea()
        {
            Rectangle workingArea = Screen.FromControl(this).WorkingArea;
            int fittedWidth = Math.Min(Width, workingArea.Width);
            int fittedHeight = Math.Min(Height, workingArea.Height);
            int fittedX = Math.Max(workingArea.Left, Math.Min(Left, workingArea.Right - fittedWidth));
            int fittedY = Math.Max(workingArea.Top, Math.Min(Top, workingArea.Bottom - fittedHeight));
            Bounds = new Rectangle(fittedX, fittedY, fittedWidth, fittedHeight);
            FitContentWidth();
        }

        private void FitContentWidth()
        {
            if (scrollPanel == null || root == null || scrollPanel.ClientSize.Width <= 0) return;
            int availableWidth = Math.Max(1, scrollPanel.ClientSize.Width);
            root.MaximumSize = new Size(availableWidth, 0);
            root.Width = availableWidth;
            UpdateScrollRange();
        }

        private void UpdateScrollRange()
        {
            if (scrollPanel == null || root == null || verticalScrollBar == null || contentScrollLayout == null) return;
            int maximum = Math.Max(0, root.Height - scrollPanel.ClientSize.Height);
            verticalScrollBar.ViewportSize = Math.Max(1, scrollPanel.ClientSize.Height);
            verticalScrollBar.Maximum = maximum;
            bool showScrollBar = maximum > 0;
            verticalScrollBar.Visible = showScrollBar;
            contentScrollLayout.ColumnStyles[1].Width = showScrollBar ? 14 : 0;
            root.Location = new Point(0, -verticalScrollBar.Value);
        }

        private void OnContentMouseWheel(object sender, MouseEventArgs e)
        {
            verticalScrollBar.ScrollBy(e.Delta > 0 ? -72 : 72);
        }

        private void WireMouseWheel(Control control)
        {
            control.MouseWheel += OnContentMouseWheel;
            foreach (Control child in control.Controls) WireMouseWheel(child);
        }

        private async void OnStartClick(object sender, EventArgs e)
        {
            int maximumTouchPoints = deviceCapabilities.MaximumTouchPoints;
            if (maximumTouchPoints <= 0)
            {
                log.Write("device", "touch_not_detected", controller.State, "maximum_touch_points=0");
                bool continueWithoutTouch = noTouchConfirmation.ConfirmContinue(this);
                log.Write("device", continueWithoutTouch ? "no_touch_continue_confirmed" : "no_touch_continue_canceled", controller.State, string.Empty);
                if (!continueWithoutTouch) return;
            }

            log.Write("configuration", "start_requested", controller.State, "configuration=" + controller.Configuration);
            bool succeeded = await controller.StartCleaningAsync();
            log.Write("configuration", succeeded ? "start_succeeded" : "start_failed", controller.State, "configuration=" + controller.Configuration);
            if (controller.LastConfigurationSaveAttempted)
            {
                log.Write(
                    "configuration",
                    controller.LastConfigurationSaveSucceeded ? "configuration_saved" : "configuration_save_failed",
                    controller.State,
                    "file=" + System.IO.Path.GetFileName(controller.ConfigurationFilePath));
            }
        }

        private void SelectApplicationTheme(ApplicationThemePreference preference)
        {
            if (!controller.SelectApplicationTheme(preference)) return;
            log.Write("theme", "application_theme_selected", controller.State, "preference=" + preference + ";saved=" + controller.LastThemeSaveSucceeded);
        }

        private void OnSystemThemeChanged(object sender, EventArgs e)
        {
            if (IsDisposed || Disposing) return;
            if (InvokeRequired)
            {
                BeginInvoke(new Action(delegate { OnSystemThemeChanged(sender, e); }));
                return;
            }

            if (controller.Configuration.ApplicationTheme != ApplicationThemePreference.System) return;
            ApplyApplicationTheme();
            log.Write("theme", "system_theme_changed", controller.State, "effective_theme=" + EffectiveThemeForTesting);
        }

        private void OnControllerChanged(object sender, EventArgs e)
        {
            UpdateVisualState();
            if (controller.State == ApplicationState.Configuring && Visible && !IsDisposed) Activate();
        }

        private void UpdateVisualState()
        {
            CleaningConfiguration configuration = controller.Configuration;
            preview.Configuration = configuration;
            updatingControls = true;
            try
            {
                SetChecked(systemThemeButton, configuration.ApplicationTheme == ApplicationThemePreference.System);
                SetChecked(lightThemeButton, configuration.ApplicationTheme == ApplicationThemePreference.Light);
                SetChecked(darkThemeButton, configuration.ApplicationTheme == ApplicationThemePreference.Dark);
                colorSlider.Value = SliderFromBackground(configuration.Background);
                brightnessSlider.Value = (int)configuration.Brightness;
            }
            finally
            {
                updatingControls = false;
            }

            bool configurable = controller.State == ApplicationState.Configuring;
            systemThemeButton.Enabled = configurable;
            lightThemeButton.Enabled = configurable;
            darkThemeButton.Enabled = configurable;
            colorSlider.Enabled = configurable;
            brightnessSlider.Enabled = configurable;
            startButton.Enabled = configurable;
            statusLabel.Text = StateText(controller.State);
            errorLabel.Text = controller.ErrorMessage ?? string.Empty;
            ApplyApplicationTheme();
        }

        private void ApplyApplicationTheme()
        {
            EffectiveApplicationTheme effective = EffectiveThemeForTesting;
            currentPalette = AppThemePalette.For(effective);
            BackColor = currentPalette.PageBackground;
            ForeColor = currentPalette.TextPrimary;
            shell.BackColor = currentPalette.PageBackground;
            contentHost.BackColor = currentPalette.PageBackground;
            scrollPanel.BackColor = currentPalette.PageBackground;
            contentScrollLayout.BackColor = currentPalette.PageBackground;
            root.BackColor = currentPalette.PageBackground;
            actionPanel.BackColor = currentPalette.PageBackground;
            navigationPanel.BackColor = currentPalette.SurfaceSecondary;
            navigationSelection.BackColor = currentPalette.SelectionBackground;
            navigationAccent.BackColor = currentPalette.Accent;
            navigationTitle.ForeColor = currentPalette.TextPrimary;
            navigationSubtitle.ForeColor = currentPalette.TextSecondary;
            navigationItem.ForeColor = currentPalette.TextPrimary;
            breadcrumbLabel.ForeColor = currentPalette.TextSecondary;
            titleLabel.ForeColor = currentPalette.TextPrimary;
            descriptionLabel.ForeColor = currentPalette.TextSecondary;
            instructionCardTitle.ForeColor = currentPalette.Accent;
            instructionCardDescription.ForeColor = currentPalette.TextPrimary;
            footerLabel.ForeColor = currentPalette.TextSecondary;
            statusLabel.ForeColor = currentPalette.TextPrimary;
            errorLabel.ForeColor = currentPalette.Error;
            themeCardTitle.ForeColor = currentPalette.TextPrimary;
            colorCardTitle.ForeColor = currentPalette.TextPrimary;
            brightnessCardTitle.ForeColor = currentPalette.TextPrimary;
            themeCardDescription.ForeColor = currentPalette.TextSecondary;
            colorCardDescription.ForeColor = currentPalette.TextSecondary;
            brightnessCardDescription.ForeColor = currentPalette.TextSecondary;
            themeCard.Palette = currentPalette;
            colorCard.Palette = currentPalette;
            brightnessCard.Palette = currentPalette;
            instructionCard.Palette = currentPalette;
            SetChildrenBackColor(instructionCard, currentPalette.Surface);
            SetChildrenBackColor(themeCard, currentPalette.Surface);
            SetChildrenBackColor(colorCard, currentPalette.Surface);
            SetChildrenBackColor(brightnessCard, currentPalette.Surface);
            ApplyChoicePalette(systemThemeButton, lightThemeButton, darkThemeButton);
            colorSlider.Palette = currentPalette;
            brightnessSlider.Palette = currentPalette;
            verticalScrollBar.Palette = currentPalette;
            startButton.Palette = currentPalette;
            preview.BorderColor = currentPalette.Border;
            preview.SurfaceColor = currentPalette.PageBackground;
            if (IsHandleCreated) NativeMethods.TrySetImmersiveDarkMode(Handle, effective == EffectiveApplicationTheme.Dark);
            Invalidate(true);
        }

        private void ApplyChoicePalette(params FluentChoiceButton[] buttons)
        {
            foreach (FluentChoiceButton button in buttons) button.Palette = currentPalette;
        }

        private static FluentCard CreateSettingCard(
            string title,
            string description,
            string accessibleName,
            out Label titleLabel,
            out Label descriptionLabel,
            out Control control)
        {
            TableLayoutPanel choices = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 3,
                RowCount = 1,
                Margin = Padding.Empty,
                Padding = Padding.Empty
            };
            choices.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.333f));
            choices.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.333f));
            choices.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 33.334f));
            choices.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));
            control = choices;
            return CreateSettingCard(title, description, accessibleName, choices, out titleLabel, out descriptionLabel);
        }

        private static FluentCard CreateSettingCard(
            string title,
            string description,
            string accessibleName,
            Control settingControl,
            out Label titleLabel,
            out Label descriptionLabel)
        {
            FluentCard card = new FluentCard
            {
                AccessibleName = accessibleName,
                Dock = DockStyle.Top,
                Height = 108,
                Padding = new Padding(20, 14, 20, 14)
            };
            TableLayoutPanel cardLayout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                Margin = Padding.Empty,
                Padding = Padding.Empty
            };
            cardLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 43.0f));
            cardLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 57.0f));
            cardLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100.0f));

            Panel textPanel = new Panel { Dock = DockStyle.Fill, Margin = Padding.Empty };
            titleLabel = new Label
            {
                Text = title,
                AutoSize = true,
                Location = new Point(0, 9),
                Font = new Font(SystemFonts.MessageBoxFont.FontFamily, 10.5f, FontStyle.Bold, GraphicsUnit.Point)
            };
            descriptionLabel = new Label
            {
                Text = description,
                AutoSize = true,
                Location = new Point(0, 38),
                Font = new Font(SystemFonts.MessageBoxFont.FontFamily, 8.5f, FontStyle.Regular, GraphicsUnit.Point)
            };
            textPanel.Controls.Add(titleLabel);
            textPanel.Controls.Add(descriptionLabel);
            settingControl.Margin = new Padding(8, 2, 0, 2);
            cardLayout.Controls.Add(textPanel, 0, 0);
            cardLayout.Controls.Add(settingControl, 1, 0);
            card.Controls.Add(cardLayout);
            return card;
        }

        private static FluentChoiceButton CreateChoice(string name, string text, string accessibleName, int tabIndex)
        {
            return new FluentChoiceButton
            {
                Name = name,
                Text = text,
                AccessibleName = accessibleName,
                AccessibleDescription = "按空格键选择" + text,
                Dock = DockStyle.Fill,
                Margin = new Padding(4, 10, 4, 10),
                TabStop = true,
                TabIndex = tabIndex
            };
        }

        private static int SliderFromBackground(BackgroundColorOption background)
        {
            if (background == BackgroundColorOption.Black) return 0;
            if (background == BackgroundColorOption.Gray) return 1;
            return 2;
        }

        private static BackgroundColorOption BackgroundFromSlider(int value)
        {
            if (value <= 0) return BackgroundColorOption.Black;
            if (value == 1) return BackgroundColorOption.Gray;
            return BackgroundColorOption.White;
        }

        private static void SetChecked(RadioButton button, bool value)
        {
            if (button.Checked != value) button.Checked = value;
            button.Invalidate();
        }

        private static void SetChildrenBackColor(Control parent, Color color)
        {
            foreach (Control child in parent.Controls)
            {
                child.BackColor = color;
                SetChildrenBackColor(child, color);
            }
        }

        private static string StateText(ApplicationState state)
        {
            if (state == ApplicationState.Entering) return "正在进入清洁模式…";
            if (state == ApplicationState.Cleaning) return "清洁中";
            if (state == ApplicationState.Exiting) return "正在退出…";
            return "准备就绪";
        }
    }
}
