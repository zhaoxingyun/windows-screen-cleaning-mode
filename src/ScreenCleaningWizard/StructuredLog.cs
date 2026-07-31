using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace ScreenCleaningWizard
{
    internal sealed class StructuredLog : IDisposable
    {
        private readonly object sync = new object();
        private readonly StreamWriter writer;
        private readonly Stopwatch stopwatch;

        public StructuredLog(string directory)
        {
            Directory.CreateDirectory(directory);
            FilePath = Path.Combine(
                directory,
                "application-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff", CultureInfo.InvariantCulture) + "-" + Process.GetCurrentProcess().Id + ".csv");
            writer = new StreamWriter(FilePath, false, new UTF8Encoding(true));
            writer.WriteLine("utc_time,elapsed_ms,source,event_name,state,details");
            writer.Flush();
            stopwatch = Stopwatch.StartNew();
        }

        public string FilePath { get; private set; }

        public void Write(string source, string eventName, ApplicationState state, string details)
        {
            lock (sync)
            {
                writer.WriteLine(string.Join(",", new[]
                {
                    Escape(DateTime.UtcNow.ToString("O", CultureInfo.InvariantCulture)),
                    stopwatch.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture),
                    Escape(source),
                    Escape(eventName),
                    Escape(state.ToString()),
                    Escape(details ?? string.Empty)
                }));
                writer.Flush();
            }
        }

        public void Dispose()
        {
            lock (sync)
            {
                stopwatch.Stop();
                writer.Dispose();
            }
        }

        private static string Escape(string value)
        {
            string safe = value ?? string.Empty;
            if (safe.IndexOfAny(new[] { ',', '"', '\r', '\n' }) < 0) return safe;
            return "\"" + safe.Replace("\"", "\"\"") + "\"";
        }
    }
}
