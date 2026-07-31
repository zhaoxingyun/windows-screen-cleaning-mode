using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal sealed class DisplayTarget
    {
        public DisplayTarget(string deviceName, Rectangle bounds, bool primary)
            : this(deviceName, bounds, primary, deviceName)
        {
        }

        public DisplayTarget(string deviceName, Rectangle bounds, bool primary, string stableIdentity)
        {
            if (string.IsNullOrWhiteSpace(deviceName)) throw new ArgumentException("显示器设备名不能为空。", "deviceName");
            if (bounds.Width <= 0 || bounds.Height <= 0) throw new ArgumentOutOfRangeException("bounds");
            DeviceName = deviceName;
            Bounds = bounds;
            Primary = primary;
            StableIdentity = string.IsNullOrWhiteSpace(stableIdentity) ? deviceName : stableIdentity;
        }

        public string DeviceName { get; private set; }
        public Rectangle Bounds { get; private set; }
        public bool Primary { get; private set; }
        public string StableIdentity { get; private set; }
    }

    internal interface IDisplayTargetService
    {
        DisplayTarget SelectCurrent();
        bool TryResolve(string deviceName, string stableIdentity, out DisplayTarget target);
    }

    internal static class DisplayTargetSelector
    {
        public static DisplayTarget Select(IEnumerable<DisplayTarget> targets, Point cursor)
        {
            if (targets == null) throw new ArgumentNullException("targets");
            DisplayTarget[] candidates = targets.ToArray();
            if (candidates.Length == 0) throw new InvalidOperationException("未检测到可用显示器。");

            DisplayTarget atCursor = candidates.FirstOrDefault(item => item.Bounds.Contains(cursor));
            if (atCursor != null) return atCursor;
            DisplayTarget primary = candidates.FirstOrDefault(item => item.Primary);
            return primary ?? candidates[0];
        }
    }

    internal static class DisplayTargetResolver
    {
        public static DisplayTarget Resolve(
            IEnumerable<DisplayTarget> targets,
            string deviceName,
            string stableIdentity)
        {
            if (targets == null) throw new ArgumentNullException("targets");
            DisplayTarget[] candidates = targets.ToArray();
            bool hasHardwareIdentity = !string.IsNullOrWhiteSpace(stableIdentity)
                && !stableIdentity.Equals(deviceName, StringComparison.OrdinalIgnoreCase);
            if (hasHardwareIdentity)
            {
                return candidates.FirstOrDefault(item =>
                    item.StableIdentity.Equals(stableIdentity, StringComparison.OrdinalIgnoreCase));
            }

            return candidates.FirstOrDefault(item =>
                item.DeviceName.Equals(deviceName, StringComparison.OrdinalIgnoreCase));
        }
    }

    internal sealed class WinFormsDisplayTargetService : IDisplayTargetService
    {
        public DisplayTarget SelectCurrent()
        {
            return DisplayTargetSelector.Select(ReadTargets(), Cursor.Position);
        }

        public bool TryResolve(string deviceName, string stableIdentity, out DisplayTarget target)
        {
            target = DisplayTargetResolver.Resolve(ReadTargets(), deviceName, stableIdentity);
            return target != null;
        }

        private static DisplayTarget[] ReadTargets()
        {
            return Screen.AllScreens
                .Select(screen => new DisplayTarget(
                    screen.DeviceName,
                    screen.Bounds,
                    screen.Primary,
                    ReadStableIdentity(screen.DeviceName)))
                .ToArray();
        }

        private static string ReadStableIdentity(string deviceName)
        {
            DisplayDevice display = new DisplayDevice();
            display.Size = Marshal.SizeOf(typeof(DisplayDevice));
            if (!EnumDisplayDevices(deviceName, 0, ref display, 0)) return deviceName;
            string deviceId = display.DeviceId ?? string.Empty;
            string deviceKey = display.DeviceKey ?? string.Empty;
            if (string.IsNullOrWhiteSpace(deviceId) && string.IsNullOrWhiteSpace(deviceKey)) return deviceName;
            return deviceId + "|" + deviceKey;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DisplayDevice
        {
            public int Size;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string DeviceName;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceString;

            public int StateFlags;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceId;

            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceKey;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplayDevices(
            string deviceName,
            uint deviceIndex,
            ref DisplayDevice displayDevice,
            uint flags);
    }
}
