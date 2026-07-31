using System;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;

namespace ScreenCleaningWizard
{
    internal enum PointerInputType : uint
    {
        Pointer = 1,
        Touch = 2,
        Pen = 3,
        Mouse = 4,
        TouchPad = 5
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct PointerInfo
    {
        public PointerInputType PointerType;
        public uint PointerId;
        public uint FrameId;
        public uint PointerFlags;
        public IntPtr SourceDevice;
        public IntPtr TargetWindow;
        public NativePoint PixelLocation;
        public NativePoint HimetricLocation;
        public NativePoint PixelLocationRaw;
        public NativePoint HimetricLocationRaw;
        public uint Time;
        public uint HistoryCount;
        public int InputData;
        public uint KeyStates;
        public ulong PerformanceCount;
        public uint ButtonChangeType;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct GestureConfig
    {
        public uint Id;
        public uint Want;
        public uint Block;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct NativeRectangle
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    internal sealed class PointerSnapshot
    {
        public uint Id { get; set; }
        public PointerInputType Type { get; set; }
        public bool IsCanceled { get; set; }
        public bool HasLocation { get; set; }
        public int ScreenX { get; set; }
        public int ScreenY { get; set; }
    }

    internal sealed class OverlayBoundsMismatchException : InvalidOperationException
    {
        public OverlayBoundsMismatchException(string message)
            : base(message)
        {
        }
    }

    internal static class NativeMethods
    {
        public const int WM_CONTEXTMENU = 0x007B;
        public const int WM_DISPLAYCHANGE = 0x007E;
        public const int WM_GESTURE = 0x0119;
        public const int WM_GESTURENOTIFY = 0x011A;
        public const int WM_MOUSEMOVE = 0x0200;
        public const int WM_LBUTTONDOWN = 0x0201;
        public const int WM_LBUTTONUP = 0x0202;
        public const int WM_LBUTTONDBLCLK = 0x0203;
        public const int WM_RBUTTONDOWN = 0x0204;
        public const int WM_RBUTTONUP = 0x0205;
        public const int WM_RBUTTONDBLCLK = 0x0206;
        public const int WM_MBUTTONDOWN = 0x0207;
        public const int WM_MBUTTONUP = 0x0208;
        public const int WM_MBUTTONDBLCLK = 0x0209;
        public const int WM_MOUSEWHEEL = 0x020A;
        public const int WM_XBUTTONDOWN = 0x020B;
        public const int WM_XBUTTONUP = 0x020C;
        public const int WM_XBUTTONDBLCLK = 0x020D;
        public const int WM_MOUSEHWHEEL = 0x020E;
        public const int WM_DPICHANGED = 0x02E0;
        public const int WM_POINTERUPDATE = 0x0245;
        public const int WM_POINTERDOWN = 0x0246;
        public const int WM_POINTERUP = 0x0247;
        public const int WM_POINTERENTER = 0x0249;
        public const int WM_POINTERLEAVE = 0x024A;
        public const int WM_POINTERCAPTURECHANGED = 0x024C;
        public const int WM_POINTERWHEEL = 0x024E;
        public const int WM_POINTERHWHEEL = 0x024F;

        private const uint POINTER_FLAG_CANCELED = 0x00008000;
        private const uint GC_ALLGESTURES = 0x00000001;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_SHOWWINDOW = 0x0040;
        private const long MI_WP_SIGNATURE = 0xFF515700L;
        private const long MI_WP_SIGNATURE_MASK = 0xFFFFFF00L;
        private static readonly IntPtr HwndTopMost = new IntPtr(-1);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetPointerInfo(uint pointerId, out PointerInfo pointerInfo);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetGestureConfig(
            IntPtr windowHandle,
            uint reserved,
            uint configCount,
            [In] GestureConfig[] gestureConfig,
            uint gestureConfigSize);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool CloseGestureInfoHandle(IntPtr gestureInfoHandle);

        [DllImport("user32.dll")]
        private static extern uint GetDpiForWindow(IntPtr windowHandle);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(
            IntPtr windowHandle,
            IntPtr insertAfter,
            int x,
            int y,
            int width,
            int height,
            uint flags);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetWindowRect(IntPtr windowHandle, out NativeRectangle rectangle);

        [DllImport("user32.dll")]
        private static extern IntPtr GetMessageExtraInfo();

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(
            IntPtr windowHandle,
            int attribute,
            ref int value,
            int valueSize);

        public static PointerSnapshot ReadPointer(IntPtr wParam)
        {
            uint pointerId = unchecked((uint)(wParam.ToInt64() & 0xFFFFL));
            PointerInfo info;
            if (GetPointerInfo(pointerId, out info))
            {
                return new PointerSnapshot
                {
                    Id = info.PointerId,
                    Type = info.PointerType,
                    IsCanceled = (info.PointerFlags & POINTER_FLAG_CANCELED) != 0,
                    HasLocation = true,
                    ScreenX = info.PixelLocation.X,
                    ScreenY = info.PixelLocation.Y
                };
            }

            return new PointerSnapshot
            {
                Id = pointerId,
                Type = PointerInputType.Pointer,
                IsCanceled = false,
                HasLocation = false
            };
        }

        public static bool IsPromotedPointerMouseMessage()
        {
            long extraInfo = GetMessageExtraInfo().ToInt64();
            return (extraInfo & MI_WP_SIGNATURE_MASK) == MI_WP_SIGNATURE;
        }

        public static Point ReadClientPoint(IntPtr lParam)
        {
            long packed = lParam.ToInt64();
            int x = unchecked((short)(packed & 0xFFFF));
            int y = unchecked((short)((packed >> 16) & 0xFFFF));
            return new Point(x, y);
        }

        public static bool TryReadDisplayResolution(IntPtr lParam, out Size resolution)
        {
            long packed = lParam.ToInt64();
            int width = unchecked((ushort)(packed & 0xFFFF));
            int height = unchecked((ushort)((packed >> 16) & 0xFFFF));
            resolution = new Size(width, height);
            return width > 0 && height > 0;
        }

        public static float GetScaleForWindow(IntPtr windowHandle)
        {
            try
            {
                uint dpi = GetDpiForWindow(windowHandle);
                return dpi == 0 ? 1.0f : dpi / 96.0f;
            }
            catch (EntryPointNotFoundException)
            {
                return 1.0f;
            }
        }

        public static void BlockAllTouchGestures(IntPtr windowHandle)
        {
            GestureConfig[] config =
            {
                new GestureConfig { Id = 0, Want = 0, Block = GC_ALLGESTURES }
            };

            if (!SetGestureConfig(
                windowHandle,
                0,
                1,
                config,
                unchecked((uint)Marshal.SizeOf(typeof(GestureConfig)))))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "无法屏蔽 Windows Touch 手势。");
            }
        }

        public static void ConsumeGesture(IntPtr gestureInfoHandle)
        {
            if (gestureInfoHandle != IntPtr.Zero)
            {
                CloseGestureInfoHandle(gestureInfoHandle);
            }
        }

        public static void ApplyTopMostBounds(IntPtr windowHandle, Rectangle bounds)
        {
            if (!SetWindowPos(
                windowHandle,
                HwndTopMost,
                bounds.X,
                bounds.Y,
                bounds.Width,
                bounds.Height,
                SWP_NOACTIVATE | SWP_SHOWWINDOW))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "无法保持清洁层全屏置顶。");
            }

            NativeRectangle actual;
            if (!GetWindowRect(windowHandle, out actual))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "无法校验清洁层边界。");
            }

            if (actual.Left != bounds.Left
                || actual.Top != bounds.Top
                || actual.Right != bounds.Right
                || actual.Bottom != bounds.Bottom)
            {
                throw new OverlayBoundsMismatchException("清洁层边界未完整覆盖目标显示器。");
            }
        }

        public static bool TrySetImmersiveDarkMode(IntPtr windowHandle, bool enabled)
        {
            if (windowHandle == IntPtr.Zero) return false;
            int value = enabled ? 1 : 0;
            try
            {
                const int DwmwaUseImmersiveDarkMode = 20;
                if (DwmSetWindowAttribute(windowHandle, DwmwaUseImmersiveDarkMode, ref value, sizeof(int)) == 0)
                {
                    return true;
                }

                const int DwmwaUseImmersiveDarkModeBefore20H1 = 19;
                return DwmSetWindowAttribute(windowHandle, DwmwaUseImmersiveDarkModeBefore20H1, ref value, sizeof(int)) == 0;
            }
            catch (DllNotFoundException)
            {
                return false;
            }
            catch (EntryPointNotFoundException)
            {
                return false;
            }
        }
    }
}
