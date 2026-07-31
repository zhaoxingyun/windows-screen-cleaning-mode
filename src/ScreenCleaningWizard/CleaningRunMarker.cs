using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace ScreenCleaningWizard
{
    internal interface ICleaningRunMarker
    {
        string FilePath { get; }
        bool ConsumePreviousAbnormalEnd();
        bool TryMarkActive();
        bool TryClear();
    }

    internal sealed class FileCleaningRunMarker : ICleaningRunMarker
    {
        private const string MarkerFileName = "cleaning-active.marker";

        public FileCleaningRunMarker(string stateDirectory)
        {
            if (string.IsNullOrWhiteSpace(stateDirectory)) throw new ArgumentException("状态目录不能为空。", "stateDirectory");
            FilePath = Path.Combine(Path.GetFullPath(stateDirectory), MarkerFileName);
        }

        public string FilePath { get; private set; }

        public bool ConsumePreviousAbnormalEnd()
        {
            if (!File.Exists(FilePath)) return false;

            try
            {
                File.Delete(FilePath);
            }
            catch
            {
                // The warning is still valid even when the stale marker cannot be removed.
            }

            return true;
        }

        public bool TryMarkActive()
        {
            try
            {
                string directory = Path.GetDirectoryName(FilePath);
                Directory.CreateDirectory(directory);
                string content = string.Format(
                    CultureInfo.InvariantCulture,
                    "process_id={0}\r\nstarted_utc={1}\r\n",
                    Process.GetCurrentProcess().Id,
                    DateTime.UtcNow.ToString("O", CultureInfo.InvariantCulture));
                File.WriteAllText(FilePath, content, new UTF8Encoding(false));
                return true;
            }
            catch
            {
                return false;
            }
        }

        public bool TryClear()
        {
            try
            {
                if (File.Exists(FilePath)) File.Delete(FilePath);
                return !File.Exists(FilePath);
            }
            catch
            {
                return false;
            }
        }
    }
}
