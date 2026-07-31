using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace ScreenCleaningWizard.M0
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

    internal sealed class PointerSnapshot
    {
        public uint Id { get; set; }
        public PointerInputType Type { get; set; }
        public int ScreenX { get; set; }
        public int ScreenY { get; set; }
        public bool IsCanceled { get; set; }
    }

    internal static class NativeMethods
    {
        public const int WM_DISPLAYCHANGE = 0x007E;
        public const int WM_GESTURE = 0x0119;
        public const int WM_GESTURENOTIFY = 0x011A;
        public const int WM_DPICHANGED = 0x02E0;
        public const int WM_POINTERUPDATE = 0x0245;
        public const int WM_POINTERDOWN = 0x0246;
        public const int WM_POINTERUP = 0x0247;
        public const int WM_POINTERENTER = 0x0249;
        public const int WM_POINTERLEAVE = 0x024A;
        public const int WM_POINTERCAPTURECHANGED = 0x024C;

        private const uint POINTER_FLAG_CANCELED = 0x00008000;
        private const uint GC_ALLGESTURES = 0x00000001;
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_SHOWWINDOW = 0x0040;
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

        public static PointerSnapshot ReadPointer(IntPtr wParam, IntPtr lParam)
        {
            uint pointerId = unchecked((uint)(wParam.ToInt64() & 0xFFFFL));
            PointerInfo info;
            if (GetPointerInfo(pointerId, out info))
            {
                return new PointerSnapshot
                {
                    Id = info.PointerId,
                    Type = info.PointerType,
                    ScreenX = info.PixelLocation.X,
                    ScreenY = info.PixelLocation.Y,
                    IsCanceled = (info.PointerFlags & POINTER_FLAG_CANCELED) != 0
                };
            }

            long packed = lParam.ToInt64();
            return new PointerSnapshot
            {
                Id = pointerId,
                Type = PointerInputType.Pointer,
                ScreenX = unchecked((short)(packed & 0xFFFFL)),
                ScreenY = unchecked((short)((packed >> 16) & 0xFFFFL)),
                IsCanceled = false
            };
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
            GestureConfig[] config = new GestureConfig[]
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
            if (gestureInfoHandle != IntPtr.Zero && !CloseGestureInfoHandle(gestureInfoHandle))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "无法释放 Windows Touch 手势句柄。");
            }
        }

        public static void EnsureTopMost(IntPtr windowHandle)
        {
            if (!SetWindowPos(
                windowHandle,
                HwndTopMost,
                0,
                0,
                0,
                0,
                SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE | SWP_SHOWWINDOW))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(), "无法保持清洁层置顶。");
            }
        }
    }
}
