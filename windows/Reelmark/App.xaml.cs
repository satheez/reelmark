using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Windows;
using System.Windows.Threading;
using Reelmark.Core;
using Reelmark.Testing;
using Reelmark.UI;
using ScreenRecorderLib;

namespace Reelmark
{
    /// <summary>
    /// Reelmark lives in the system tray. Command-line options, used by the build checks:
    ///   --self-test [folder]    records 3 seconds of the main display and checks the file
    ///   --screenshots [folder]  saves pictures of the app's windows for the README
    ///   --background            started at login: no "running" tip
    /// </summary>
    public partial class App : Application
    {
        const string VcRedistUrl = "https://aka.ms/vs/17/release/vc_redist.x64.exe";

        static TrayIcon tray;
        /// <summary>Running --self-test or --screenshots: never show a message box, since nobody can click it.</summary>
        static bool testMode;
        Mutex singleInstance;
        HotkeyManager hotkeys;
        RecorderController controller;

        public static void ShowTrayTip(string title, string text) => tray?.ShowTip(title, text);

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);
            DispatcherUnhandledException += OnUnhandledException;
            var args = e.Args;

            testMode = args.Length > 0 && (args[0] == "--self-test" || args[0] == "--screenshots");
            if (args.Length > 0 && args[0] == "--self-test")
            {
                SelfTest.Run(this, args.Length > 1 ? args[1] : Path.Combine(Path.GetTempPath(), "Reelmark self-test"));
                return;
            }
            if (args.Length > 0 && args[0] == "--screenshots")
            {
                Screenshots.Run(this, args.Length > 1 ? args[1] : "screenshots");
                return;
            }

            singleInstance = new Mutex(true, @"Local\Reelmark.SingleInstance", out bool isFirst);
            if (!isFirst)
            {
                MessageBox.Show("Reelmark is already running. Look for its icon in the system tray, near the clock.",
                    "Reelmark", MessageBoxButton.OK, MessageBoxImage.Information);
                singleInstance.Dispose();
                singleInstance = null;
                Shutdown();
                return;
            }

            if (!RecorderAvailable(out var problem))
            {
                var answer = MessageBox.Show(
                    "Reelmark needs the Microsoft Visual C++ Redistributable (x64), which is missing or damaged.\n\n" +
                    "Download and install it, then open Reelmark again. Open the download page now?\n\n" +
                    $"Details: {problem}",
                    "Reelmark can't start", MessageBoxButton.YesNo, MessageBoxImage.Error);
                if (answer == MessageBoxResult.Yes)
                {
                    try { Process.Start(new ProcessStartInfo(VcRedistUrl) { UseShellExecute = true }); } catch { }
                }
                Shutdown(1);
                return;
            }

            controller = new RecorderController(Dispatcher);
            tray = new TrayIcon(controller);

            hotkeys = new HotkeyManager();
            const uint mods = HotkeyManager.Ctrl | HotkeyManager.Shift;
            hotkeys.Register(1, mods, 0x31, Shortcuts.FullScreen, controller.RecordFullScreen); // Ctrl+Shift+1
            hotkeys.Register(2, mods, 0x32, Shortcuts.Area, controller.RecordArea);             // Ctrl+Shift+2
            hotkeys.Register(3, mods, 0x33, Shortcuts.Window, controller.RecordWindow);         // Ctrl+Shift+3
            hotkeys.Register(4, mods, 0x30, Shortcuts.Stop, controller.Stop);                   // Ctrl+Shift+0
            controller.FailedShortcuts = hotkeys.Failed;

            var settings = AppSettings.Current;
            StartupRegistration.Apply(settings.LaunchAtLogin);
            if (!settings.WelcomeShown)
            {
                settings.WelcomeShown = true;
                settings.Save();
                tray.ShowTip("Reelmark is ready",
                    "Press Ctrl+Shift+1 to record the screen, or click this icon for more options.");
            }
            else if (!args.Contains("--background"))
            {
                tray.ShowTip("Reelmark is running", "Click the tray icon, or press Ctrl+Shift+1 to record.");
            }
        }

        /// <summary>
        /// ScreenRecorderLib is a mixed C++/.NET library that needs the Visual C++ runtime. Reelmark ships a copy
        /// next to the .exe, but if it's missing the library fails to load; detect that up front with a clear message.
        /// </summary>
        static bool RecorderAvailable(out string problem)
        {
            try
            {
                Probe();
                problem = null;
                return true;
            }
            catch (Exception e)
            {
                problem = e.GetBaseException().Message;
                return false;
            }
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Probe() => Recorder.GetDisplays();

        void OnUnhandledException(object sender, DispatcherUnhandledExceptionEventArgs e)
        {
            try
            {
                var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Reelmark");
                Directory.CreateDirectory(folder);
                File.AppendAllText(Path.Combine(folder, "errors.log"), $"{DateTime.Now:u} {e.Exception}\n\n");
            }
            catch { }
            if (testMode)
            {
                Console.Error.WriteLine(e.Exception);
                e.Handled = true;
                Shutdown(4);
                return;
            }
            MessageBox.Show("Something went wrong: " + e.Exception.GetBaseException().Message +
                            "\n\nReelmark keeps running. Details are in %APPDATA%\\Reelmark\\errors.log.",
                "Reelmark", MessageBoxButton.OK, MessageBoxImage.Warning);
            e.Handled = true;
        }

        protected override void OnExit(ExitEventArgs e)
        {
            controller?.Shutdown();
            hotkeys?.Dispose();
            tray?.Dispose();
            tray = null;
            AppSettings.Current.Save();
            if (singleInstance != null)
            {
                try { singleInstance.ReleaseMutex(); } catch { }
                singleInstance.Dispose();
            }
            base.OnExit(e);
        }
    }
}
