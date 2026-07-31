using System;
using System.Collections.Generic;
using System.Globalization;

namespace ScreenCleaningWizard
{
    internal sealed class InputAggregateCounters
    {
        private readonly HashSet<uint> activeTouchPointers = new HashSet<uint>();

        public long PointerMessages { get; private set; }
        public long PointerDown { get; private set; }
        public long PointerUpdate { get; private set; }
        public long PointerUpOrCanceled { get; private set; }
        public long TouchMessages { get; private set; }
        public long PenMessages { get; private set; }
        public long PointerMouseMessages { get; private set; }
        public long OtherPointerMessages { get; private set; }
        public long GestureMessages { get; private set; }
        public long MouseMessages { get; private set; }
        public int MaximumActiveTouchPoints { get; private set; }

        public void RecordPointer(int messageId, PointerSnapshot snapshot)
        {
            if (snapshot == null) throw new ArgumentNullException("snapshot");
            PointerMessages++;
            if (snapshot.Type == PointerInputType.Touch) TouchMessages++;
            else if (snapshot.Type == PointerInputType.Pen) PenMessages++;
            else if (snapshot.Type == PointerInputType.Mouse) PointerMouseMessages++;
            else OtherPointerMessages++;

            if (messageId == NativeMethods.WM_POINTERDOWN)
            {
                PointerDown++;
                if (snapshot.Type == PointerInputType.Touch && !snapshot.IsCanceled)
                {
                    activeTouchPointers.Add(snapshot.Id);
                    MaximumActiveTouchPoints = Math.Max(MaximumActiveTouchPoints, activeTouchPointers.Count);
                }
            }
            else if (messageId == NativeMethods.WM_POINTERUPDATE)
            {
                PointerUpdate++;
            }
            else if (messageId == NativeMethods.WM_POINTERUP
                || messageId == NativeMethods.WM_POINTERLEAVE
                || messageId == NativeMethods.WM_POINTERCAPTURECHANGED
                || snapshot.IsCanceled)
            {
                PointerUpOrCanceled++;
                activeTouchPointers.Remove(snapshot.Id);
            }
        }

        public void RecordGesture()
        {
            GestureMessages++;
        }

        public void RecordMouse()
        {
            MouseMessages++;
        }

        public string ToLogDetails()
        {
            return string.Format(
                CultureInfo.InvariantCulture,
                "pointer_messages={0};pointer_down={1};pointer_update={2};pointer_up_or_canceled={3};pointer_touch={4};pointer_pen={5};pointer_mouse={6};pointer_other={7};max_active_touch_points={8};gesture_messages={9};mouse_messages={10}",
                PointerMessages,
                PointerDown,
                PointerUpdate,
                PointerUpOrCanceled,
                TouchMessages,
                PenMessages,
                PointerMouseMessages,
                OtherPointerMessages,
                MaximumActiveTouchPoints,
                GestureMessages,
                MouseMessages);
        }
    }
}
