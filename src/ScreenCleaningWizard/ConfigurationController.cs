using System;
using System.Threading.Tasks;

namespace ScreenCleaningWizard
{
    public sealed class ConfigurationController
    {
        private readonly ICleaningSessionLauncher launcher;
        private readonly ApplicationStateMachine stateMachine;
        private readonly ICleaningConfigurationStore configurationStore;
        private ICleaningSession activeSession;
        private CleaningConfiguration persistedConfiguration;

        public ConfigurationController(ICleaningSessionLauncher launcher)
            : this(launcher, CleaningConfiguration.Default, NullCleaningConfigurationStore.Instance)
        {
        }

        internal ConfigurationController(
            ICleaningSessionLauncher launcher,
            CleaningConfiguration initialConfiguration,
            ICleaningConfigurationStore configurationStore)
        {
            if (launcher == null) throw new ArgumentNullException("launcher");
            if (initialConfiguration == null) throw new ArgumentNullException("initialConfiguration");
            if (configurationStore == null) throw new ArgumentNullException("configurationStore");
            this.launcher = launcher;
            this.configurationStore = configurationStore;
            stateMachine = new ApplicationStateMachine();
            if (!stateMachine.TryTransition(ApplicationState.Configuring))
            {
                throw new InvalidOperationException("无法初始化配置状态。");
            }

            Configuration = initialConfiguration;
            persistedConfiguration = initialConfiguration;
        }

        public event EventHandler Changed;

        public CleaningConfiguration Configuration { get; private set; }
        public ApplicationState State { get { return stateMachine.State; } }
        public string ErrorMessage { get; private set; }
        internal bool LastConfigurationSaveAttempted { get; private set; }
        internal bool LastConfigurationSaveSucceeded { get; private set; }
        internal bool LastThemeSaveAttempted { get; private set; }
        internal bool LastThemeSaveSucceeded { get; private set; }
        internal string ConfigurationFilePath { get { return configurationStore.FilePath; } }

        public bool SelectBackground(BackgroundColorOption background)
        {
            if (State != ApplicationState.Configuring) return false;
            Configuration = Configuration.WithBackground(background);
            ErrorMessage = null;
            LastConfigurationSaveAttempted = false;
            LastConfigurationSaveSucceeded = false;
            RaiseChanged();
            return true;
        }

        public bool SelectBrightness(BackgroundBrightnessOption brightness)
        {
            if (State != ApplicationState.Configuring) return false;
            Configuration = Configuration.WithBrightness(brightness);
            ErrorMessage = null;
            RaiseChanged();
            return true;
        }

        public bool SelectApplicationTheme(ApplicationThemePreference applicationTheme)
        {
            if (State != ApplicationState.Configuring) return false;
            if (!Enum.IsDefined(typeof(ApplicationThemePreference), applicationTheme)) return false;

            Configuration = Configuration.WithApplicationTheme(applicationTheme);
            ErrorMessage = null;
            LastThemeSaveAttempted = true;
            CleaningConfiguration saveCandidate = persistedConfiguration.WithApplicationTheme(applicationTheme);
            LastThemeSaveSucceeded = configurationStore.TrySave(saveCandidate);
            if (LastThemeSaveSucceeded)
            {
                persistedConfiguration = saveCandidate;
            }

            RaiseChanged();
            return true;
        }

        public async Task<bool> StartCleaningAsync()
        {
            if (!stateMachine.TryTransition(ApplicationState.Entering))
            {
                return false;
            }

            ErrorMessage = null;
            RaiseChanged();

            try
            {
                CleaningStartResult result = await launcher.StartAsync(Configuration).ConfigureAwait(true);
                if (result != null && result.Succeeded && result.Session != null && result.Session.IsActive)
                {
                    activeSession = result.Session;
                    activeSession.SessionClosed += OnSessionClosed;
                    if (!stateMachine.TryTransition(ApplicationState.Cleaning))
                    {
                        activeSession.SessionClosed -= OnSessionClosed;
                        activeSession.Close();
                        activeSession = null;
                        return FinishFailedStart();
                    }

                    LastConfigurationSaveAttempted = true;
                    LastConfigurationSaveSucceeded = configurationStore.TrySave(Configuration);
                    if (LastConfigurationSaveSucceeded)
                    {
                        persistedConfiguration = Configuration;
                    }
                    RaiseChanged();
                    return true;
                }
            }
            catch
            {
                // UI receives only the approved safe message below; technical details belong in local logs.
            }

            return FinishFailedStart();
        }

        public void CloseActiveSession()
        {
            ICleaningSession session = activeSession;
            if (session != null && session.IsActive)
            {
                session.Close();
            }
        }

        internal ApplicationStateMachine StateMachineForTesting
        {
            get { return stateMachine; }
        }

        private void RaiseChanged()
        {
            EventHandler handler = Changed;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        private bool FinishFailedStart()
        {
            if (stateMachine.State == ApplicationState.Entering)
            {
                stateMachine.TryTransition(ApplicationState.Configuring);
            }

            ErrorMessage = "无法进入清洁模式，请重试。";
            RaiseChanged();
            return false;
        }

        private void OnSessionClosed(object sender, CleaningSessionClosedEventArgs e)
        {
            if (!ReferenceEquals(sender, activeSession)) return;
            activeSession.SessionClosed -= OnSessionClosed;
            activeSession = null;

            if (stateMachine.State == ApplicationState.Cleaning || stateMachine.State == ApplicationState.ExitHolding)
            {
                stateMachine.TryTransition(ApplicationState.Exiting);
                RaiseChanged();
                stateMachine.TryTransition(ApplicationState.Configuring);
            }
            else if (stateMachine.State == ApplicationState.Entering)
            {
                stateMachine.TryTransition(ApplicationState.Configuring);
            }

            ErrorMessage = e.UserMessage;
            RaiseChanged();
        }
    }
}
