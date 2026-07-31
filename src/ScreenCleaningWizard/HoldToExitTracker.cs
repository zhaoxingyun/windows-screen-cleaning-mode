using System;
using System.Collections.Generic;

namespace ScreenCleaningWizard
{
    internal sealed class HoldToExitTracker
    {
        public const long RequiredMilliseconds = 3000;

        private readonly HashSet<long> activeContacts = new HashSet<long>();
        private long? holdingContact;
        private long startedAtMilliseconds;

        public bool IsHolding
        {
            get { return holdingContact.HasValue && !IsCompleted; }
        }

        public bool IsCompleted { get; private set; }

        public int ActiveContactCount
        {
            get { return activeContacts.Count; }
        }

        public bool Begin(long contactId, bool insideExitArea, long nowMilliseconds)
        {
            if (IsCompleted || activeContacts.Contains(contactId)) return false;
            bool isFirstContact = activeContacts.Count == 0;
            activeContacts.Add(contactId);
            if (!isFirstContact || !insideExitArea || holdingContact.HasValue) return false;

            holdingContact = contactId;
            startedAtMilliseconds = NormalizeTime(nowMilliseconds);
            return true;
        }

        public bool Move(long contactId, bool insideExitArea)
        {
            if (!IsHolding || holdingContact.Value != contactId || insideExitArea) return false;
            holdingContact = null;
            return true;
        }

        public bool End(long contactId, bool insideExitArea, bool canceled, long nowMilliseconds)
        {
            bool isHoldingContact = IsHolding && holdingContact.Value == contactId;
            bool completed = isHoldingContact
                && !canceled
                && insideExitArea
                && ElapsedMilliseconds(nowMilliseconds) >= RequiredMilliseconds;

            activeContacts.Remove(contactId);
            if (completed)
            {
                IsCompleted = true;
                holdingContact = null;
                return true;
            }

            if (isHoldingContact) holdingContact = null;
            return false;
        }

        public bool Advance(long nowMilliseconds)
        {
            if (!IsHolding || ElapsedMilliseconds(nowMilliseconds) < RequiredMilliseconds) return false;
            IsCompleted = true;
            holdingContact = null;
            return true;
        }

        public double Progress(long nowMilliseconds)
        {
            if (IsCompleted) return 1.0;
            if (!IsHolding) return 0.0;
            return Math.Min(1.0, ElapsedMilliseconds(nowMilliseconds) / (double)RequiredMilliseconds);
        }

        public void CancelAll()
        {
            activeContacts.Clear();
            holdingContact = null;
            IsCompleted = false;
        }

        private long ElapsedMilliseconds(long nowMilliseconds)
        {
            return Math.Max(0, NormalizeTime(nowMilliseconds) - startedAtMilliseconds);
        }

        private static long NormalizeTime(long milliseconds)
        {
            return Math.Max(0, milliseconds);
        }
    }
}
