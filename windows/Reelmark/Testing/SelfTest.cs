using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Threading;
using Reelmark.Core;
using ScreenRecorderLib;
using Forms = System.Windows.Forms;

namespace Reelmark.Testing
{
    /// <summary>
    /// "Reelmark.exe --self-test [folder]": records 3 seconds of the main display through the app's own recording
    /// code, then checks the file. Exit code 0 means it worked. Writes self-test.log next to the video.
    /// Used by the GitHub build on a real Windows machine.
    /// </summary>
    static class SelfTest
    {
        public static void Run(Application app, string folder)
        {
            Directory.CreateDirectory(folder);
            var logPath = Path.Combine(folder, "self-test.log");
            var log = new StringBuilder();
            void Write(string line)
            {
                log.AppendLine($"{DateTime.Now:HH:mm:ss.fff}  {line}");
                File.WriteAllText(logPath, log.ToString());
            }

            try
            {
                Write($"Windows {Environment.OSVersion.Version}, .NET Framework {Environment.Version}, 64-bit: {Environment.Is64BitProcess}");
                Write("Displays: " + string.Join(", ", Recorder.GetDisplays().Select(d => d.DeviceName)));
                Write($"Audio outputs: {Recorder.GetSystemAudioLoopbackDevices().Count}, " +
                      $"microphones: {Recorder.GetSystemAudioCaptureDevices().Count}, " +
                      $"cameras: {Recorder.GetSystemVideoCaptureDevices().Count}");

                var screen = Forms.Screen.PrimaryScreen;
                var path = Path.Combine(folder, "self-test.mp4");
                if (File.Exists(path)) File.Delete(path);
                var settings = new AppSettings { FrameRate = 30, ShowBorder = false, ShowCamera = false };

                var session = new RecordingSession(app.Dispatcher);
                session.Completed += file =>
                {
                    var size = File.Exists(file) ? new FileInfo(file).Length : 0;
                    Write($"Saved {file}: {size:N0} bytes");
                    var ok = size > 10_000;
                    Write(ok ? "PASS" : "FAIL: the file is empty");
                    app.Shutdown(ok ? 0 : 1);
                };
                session.Failed += error =>
                {
                    Write("FAIL: " + error);
                    app.Shutdown(1);
                };

                session.Start(
                    RecordingTarget.Display(screen.DeviceName, new Int32Rect(0, 0, screen.Bounds.Width, screen.Bounds.Height)),
                    path, settings, systemMuted: false, includeMicrophone: false, microphoneMuted: true);
                Write($"Recording {screen.DeviceName} ({screen.Bounds.Width}×{screen.Bounds.Height}) for 3 seconds");

                var stop = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
                stop.Tick += (s, e) =>
                {
                    stop.Stop();
                    Write("Stopping");
                    session.Stop();
                };
                stop.Start();

                var timeout = new DispatcherTimer { Interval = TimeSpan.FromSeconds(45) };
                timeout.Tick += (s, e) =>
                {
                    Write("FAIL: timed out waiting for the file");
                    app.Shutdown(2);
                };
                timeout.Start();
            }
            catch (Exception e)
            {
                Write("FAIL: " + e);
                app.Shutdown(3);
            }
        }
    }
}
