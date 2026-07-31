using System;
using System.Collections.Generic;

namespace ScreenCleaningWizard
{
    public enum ApplicationState
    {
        NotStarted,
        Configuring,
        Entering,
        Cleaning,
        ExitHolding,
        Exiting,
        TerminatedUnexpectedly
    }

    public sealed class ApplicationStateMachine
    {
        private static readonly IDictionary<ApplicationState, ApplicationState[]> AllowedTransitions =
            new Dictionary<ApplicationState, ApplicationState[]>
            {
                { ApplicationState.NotStarted, new[] { ApplicationState.Configuring } },
                { ApplicationState.Configuring, new[] { ApplicationState.Entering } },
                { ApplicationState.Entering, new[] { ApplicationState.Cleaning, ApplicationState.Configuring, ApplicationState.TerminatedUnexpectedly } },
                { ApplicationState.Cleaning, new[] { ApplicationState.ExitHolding, ApplicationState.Exiting, ApplicationState.TerminatedUnexpectedly } },
                { ApplicationState.ExitHolding, new[] { ApplicationState.Cleaning, ApplicationState.Exiting, ApplicationState.TerminatedUnexpectedly } },
                { ApplicationState.Exiting, new[] { ApplicationState.Configuring, ApplicationState.TerminatedUnexpectedly } },
                { ApplicationState.TerminatedUnexpectedly, new[] { ApplicationState.Configuring } }
            };

        public ApplicationStateMachine()
        {
            State = ApplicationState.NotStarted;
        }

        public ApplicationState State { get; private set; }

        public bool TryTransition(ApplicationState target)
        {
            if (!CanTransition(State, target))
            {
                return false;
            }

            State = target;
            return true;
        }

        public static bool CanTransition(ApplicationState source, ApplicationState target)
        {
            ApplicationState[] targets;
            if (!AllowedTransitions.TryGetValue(source, out targets))
            {
                return false;
            }

            return Array.IndexOf(targets, target) >= 0;
        }
    }
}
