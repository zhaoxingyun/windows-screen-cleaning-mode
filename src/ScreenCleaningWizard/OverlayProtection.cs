using System;
using System.Drawing;

namespace ScreenCleaningWizard
{
    internal interface IOverlayProtection
    {
        void Apply(IntPtr windowHandle, Rectangle bounds);
    }

    internal sealed class Win32OverlayProtection : IOverlayProtection
    {
        public void Apply(IntPtr windowHandle, Rectangle bounds)
        {
            NativeMethods.ApplyTopMostBounds(windowHandle, bounds);
        }
    }

    internal static class InputMessagePolicy
    {
        public static bool IsGestureMessage(int messageId)
        {
            return messageId == NativeMethods.WM_GESTURE
                || messageId == NativeMethods.WM_GESTURENOTIFY;
        }

        public static bool IsPointerMessage(int messageId)
        {
            return messageId == NativeMethods.WM_POINTERDOWN
                || messageId == NativeMethods.WM_POINTERUPDATE
                || messageId == NativeMethods.WM_POINTERUP
                || messageId == NativeMethods.WM_POINTERENTER
                || messageId == NativeMethods.WM_POINTERLEAVE
                || messageId == NativeMethods.WM_POINTERCAPTURECHANGED
                || messageId == NativeMethods.WM_POINTERWHEEL
                || messageId == NativeMethods.WM_POINTERHWHEEL;
        }

        public static bool IsSuppressedMouseMessage(int messageId)
        {
            return messageId == NativeMethods.WM_CONTEXTMENU
                || (messageId >= NativeMethods.WM_MOUSEMOVE && messageId <= NativeMethods.WM_MOUSEHWHEEL);
        }
    }

    internal static class IntroPresentation
    {
        public const long DurationMilliseconds = 5000;
        public const long FadeMilliseconds = 600;

        public static int Alpha(long elapsedMilliseconds)
        {
            if (elapsedMilliseconds < 0) elapsedMilliseconds = 0;
            if (elapsedMilliseconds >= DurationMilliseconds) return 0;
            long fadeStart = DurationMilliseconds - FadeMilliseconds;
            if (elapsedMilliseconds <= fadeStart) return 255;
            return (int)Math.Round(255.0 * (DurationMilliseconds - elapsedMilliseconds) / FadeMilliseconds);
        }
    }
}
