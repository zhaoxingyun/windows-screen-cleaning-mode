using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace ScreenCleaningWizard.M0
{
    internal sealed class PrototypeLog : IDisposable
    {
        private readonly object syncRoot = new object();
        private readonly StreamWriter writer;
        private readonly Stopwatch stopwatch;
        private bool disposed;

        public PrototypeLog(string directory, string mode)
        {
            Directory.CreateDirectory(directory);
            FilePath = Path.Combine(
                directory,
                string.Format(
                    CultureInfo.InvariantCulture,
                    "{0}-{1}-{2}.csv",
                    mode,
                    DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff", CultureInfo.InvariantCulture),
                    Process.GetCurrentProcess().Id));

            writer = new StreamWriter(FilePath, false, new UTF8Encoding(true));
            writer.AutoFlush = true;
            writer.WriteLine("utc_time,elapsed_ms,source,event_name,pointer_id,pointer_type,x,y,details");
            stopwatch = Stopwatch.StartNew();
        }

        public string FilePath { get; private set; }

        public long ElapsedMilliseconds
        {
            get { return stopwatch.ElapsedMilliseconds; }
        }

        public void Write(string source, string eventName, long pointerId, string pointerType, int x, int y, string details)
        {
            lock (syncRoot)
            {
                if (disposed)
                {
                    return;
                }

                writer.WriteLine(string.Join(",", new string[]
                {
                    Escape(DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture)),
                    stopwatch.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture),
                    Escape(source),
                    Escape(eventName),
                    pointerId.ToString(CultureInfo.InvariantCulture),
                    Escape(pointerType),
                    x.ToString(CultureInfo.InvariantCulture),
                    y.ToString(CultureInfo.InvariantCulture),
                    Escape(details)
                }));
            }
        }

        public void Write(string source, string eventName, string details)
        {
            Write(source, eventName, -1, string.Empty, 0, 0, details);
        }

        public void Dispose()
        {
            lock (syncRoot)
            {
                if (disposed)
                {
                    return;
                }

                disposed = true;
                stopwatch.Stop();
                writer.Dispose();
            }
        }

        private static string Escape(string value)
        {
            string safe = value ?? string.Empty;
            if (safe.IndexOfAny(new char[] { ',', '"', '\r', '\n' }) < 0)
            {
                return safe;
            }

            return "\"" + safe.Replace("\"", "\"\"") + "\"";
        }
    }
}
