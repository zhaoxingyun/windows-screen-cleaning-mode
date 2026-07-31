using System;

namespace ScreenCleaningWizard.M0
{
    internal sealed class HoldToExitTracker
    {
        private readonly long requiredMilliseconds;
        private long activePointerId;
        private long startedAtMilliseconds;
        private bool active;

        public HoldToExitTracker(long requiredMilliseconds)
        {
            if (requiredMilliseconds <= 0)
            {
                throw new ArgumentOutOfRangeException("requiredMilliseconds");
            }

            this.requiredMilliseconds = requiredMilliseconds;
            Reset();
        }

        public bool IsActive
        {
            get { return active; }
        }

        public long ActivePointerId
        {
            get { return activePointerId; }
        }

        public bool Begin(long pointerId, long nowMilliseconds)
        {
            if (active)
            {
                return activePointerId == pointerId;
            }

            active = true;
            activePointerId = pointerId;
            startedAtMilliseconds = nowMilliseconds;
            return true;
        }

        public void Update(long pointerId, bool remainsInside)
        {
            if (active && activePointerId == pointerId && !remainsInside)
            {
                Reset();
            }
        }

        public void End(long pointerId)
        {
            if (active && activePointerId == pointerId)
            {
                Reset();
            }
        }

        public double Progress(long nowMilliseconds)
        {
            if (!active)
            {
                return 0.0;
            }

            long elapsed = Math.Max(0, nowMilliseconds - startedAtMilliseconds);
            return Math.Min(1.0, elapsed / (double)requiredMilliseconds);
        }

        public bool IsComplete(long nowMilliseconds)
        {
            return active && nowMilliseconds - startedAtMilliseconds >= requiredMilliseconds;
        }

        public void Reset()
        {
            active = false;
            activePointerId = long.MinValue;
            startedAtMilliseconds = 0;
        }
    }
}
