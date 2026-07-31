using System;
using System.Threading.Tasks;

namespace ScreenCleaningWizard
{
    public enum CleaningSessionCloseReason
    {
        UserRequested,
        ProtectionLost,
        DisplayTargetLost,
        ApplicationShutdown,
        Unexpected
    }

    public sealed class CleaningSessionClosedEventArgs : EventArgs
    {
        public CleaningSessionClosedEventArgs(CleaningSessionCloseReason reason, string userMessage)
        {
            Reason = reason;
            UserMessage = userMessage;
        }

        public CleaningSessionCloseReason Reason { get; private set; }
        public string UserMessage { get; private set; }
    }

    public interface ICleaningSession
    {
        event EventHandler<CleaningSessionClosedEventArgs> SessionClosed;

        bool IsActive { get; }
        void Close();
    }

    public sealed class CleaningStartResult
    {
        private CleaningStartResult(bool succeeded, ICleaningSession session)
        {
            Succeeded = succeeded;
            Session = session;
        }

        public bool Succeeded { get; private set; }
        public ICleaningSession Session { get; private set; }

        public static CleaningStartResult Success(ICleaningSession session)
        {
            if (session == null) throw new ArgumentNullException("session");
            return new CleaningStartResult(true, session);
        }

        public static CleaningStartResult Failure()
        {
            return new CleaningStartResult(false, null);
        }
    }

    public interface ICleaningSessionLauncher
    {
        Task<CleaningStartResult> StartAsync(CleaningConfiguration configuration);
    }

    internal sealed class WinFormsCleaningSessionLauncher : ICleaningSessionLauncher
    {
        private readonly StructuredLog log;
        private readonly IDisplayTargetService displayTargets;
        private readonly IOverlayProtection overlayProtection;
        private readonly ICleaningRunMarker runMarker;
        private readonly bool automationVisible;
        private CleaningOverlayForm activeSession;

        public WinFormsCleaningSessionLauncher(StructuredLog log)
            : this(log, false)
        {
        }

        public WinFormsCleaningSessionLauncher(StructuredLog log, bool automationVisible)
            : this(
                log,
                new WinFormsDisplayTargetService(),
                new Win32OverlayProtection(),
                new FileCleaningRunMarker(PathForDefaultState()),
                automationVisible)
        {
        }

        internal WinFormsCleaningSessionLauncher(StructuredLog log, ICleaningRunMarker runMarker, bool automationVisible)
            : this(log, new WinFormsDisplayTargetService(), new Win32OverlayProtection(), runMarker, automationVisible)
        {
        }

        internal WinFormsCleaningSessionLauncher(
            StructuredLog log,
            IDisplayTargetService displayTargets,
            IOverlayProtection overlayProtection,
            bool automationVisible = false)
            : this(
                log,
                displayTargets,
                overlayProtection,
                new FileCleaningRunMarker(PathForDefaultState()),
                automationVisible)
        {
        }

        internal WinFormsCleaningSessionLauncher(
            StructuredLog log,
            IDisplayTargetService displayTargets,
            IOverlayProtection overlayProtection,
            ICleaningRunMarker runMarker,
            bool automationVisible = false)
        {
            if (log == null) throw new ArgumentNullException("log");
            if (displayTargets == null) throw new ArgumentNullException("displayTargets");
            if (overlayProtection == null) throw new ArgumentNullException("overlayProtection");
            if (runMarker == null) throw new ArgumentNullException("runMarker");
            this.log = log;
            this.displayTargets = displayTargets;
            this.overlayProtection = overlayProtection;
            this.runMarker = runMarker;
            this.automationVisible = automationVisible;
        }

        public Task<CleaningStartResult> StartAsync(CleaningConfiguration configuration)
        {
            if (activeSession != null && activeSession.IsActive)
            {
                log.Write("overlay", "duplicate_start_rejected", ApplicationState.Cleaning, string.Empty);
                return Task.FromResult(CleaningStartResult.Failure());
            }

            CleaningOverlayForm candidate = null;
            try
            {
                DisplayTarget target = displayTargets.SelectCurrent();
                candidate = new CleaningOverlayForm(configuration, target, displayTargets, overlayProtection, log, automationVisible);
                candidate.SessionClosed += OnSessionClosed;
                activeSession = candidate;
                bool markerWritten = runMarker.TryMarkActive();
                log.Write(
                    "recovery",
                    markerWritten ? "cleaning_marker_created" : "cleaning_marker_write_failed",
                    ApplicationState.Entering,
                    "file=" + System.IO.Path.GetFileName(runMarker.FilePath));
                candidate.StartSession();
                if (!candidate.IsActive)
                {
                    throw new InvalidOperationException("清洁层未保持活动状态。");
                }

                return Task.FromResult(CleaningStartResult.Success(candidate));
            }
            catch (Exception exception)
            {
                if (candidate != null)
                {
                    candidate.SessionClosed -= OnSessionClosed;
                    if (!candidate.IsDisposed) candidate.Dispose();
                }

                activeSession = null;
                bool markerCleared = runMarker.TryClear();
                log.Write(
                    "recovery",
                    markerCleared ? "cleaning_marker_cleared" : "cleaning_marker_clear_failed",
                    ApplicationState.Configuring,
                    "source=start_failed;file=" + System.IO.Path.GetFileName(runMarker.FilePath));
                log.Write(
                    "overlay",
                    "start_failed",
                    ApplicationState.Entering,
                    "error_type=" + exception.GetType().Name + ";error=" + exception.Message);
                return Task.FromResult(CleaningStartResult.Failure());
            }
        }

        internal int ActiveSessionCount
        {
            get { return activeSession != null && activeSession.IsActive ? 1 : 0; }
        }

        private void OnSessionClosed(object sender, CleaningSessionClosedEventArgs e)
        {
            CleaningOverlayForm session = sender as CleaningOverlayForm;
            if (session != null) session.SessionClosed -= OnSessionClosed;
            if (ReferenceEquals(activeSession, session)) activeSession = null;
            bool markerCleared = runMarker.TryClear();
            log.Write(
                "recovery",
                markerCleared ? "cleaning_marker_cleared" : "cleaning_marker_clear_failed",
                ApplicationState.Configuring,
                "source=session_closed;reason=" + e.Reason + ";file=" + System.IO.Path.GetFileName(runMarker.FilePath));
        }

        private static string PathForDefaultState()
        {
            return System.IO.Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ScreenCleaningWizard",
                "state");
        }
    }
}
