using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace ScreenCleaningWizard
{
    internal interface IDeviceCapabilityService
    {
        int MaximumTouchPoints { get; }
    }

    internal sealed class Win32DeviceCapabilityService : IDeviceCapabilityService
    {
        private const int SmMaximumTouches = 95;

        public int MaximumTouchPoints
        {
            get { return Math.Max(0, GetSystemMetrics(SmMaximumTouches)); }
        }

        [DllImport("user32.dll")]
        private static extern int GetSystemMetrics(int index);
    }

    internal sealed class FixedDeviceCapabilityService : IDeviceCapabilityService
    {
        public FixedDeviceCapabilityService(int maximumTouchPoints)
        {
            if (maximumTouchPoints < 0) throw new ArgumentOutOfRangeException("maximumTouchPoints");
            MaximumTouchPoints = maximumTouchPoints;
        }

        public int MaximumTouchPoints { get; private set; }
    }

    internal interface INoTouchConfirmationService
    {
        bool ConfirmContinue(IWin32Window owner);
    }

    internal sealed class WinFormsNoTouchConfirmationService : INoTouchConfirmationService
    {
        public bool ConfirmContinue(IWin32Window owner)
        {
            DialogResult result = MessageBox.Show(
                owner,
                "未检测到触摸屏。你仍可使用鼠标进入清洁模式，并通过右上角长按、Esc 或 Alt+F4 退出。是否继续？",
                "未检测到触摸屏",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2);
            return result == DialogResult.Yes;
        }
    }
}
