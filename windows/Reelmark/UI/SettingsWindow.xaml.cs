using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using Reelmark.Core;
using ScreenRecorderLib;
using Forms = System.Windows.Forms;

namespace Reelmark.UI
{
    /// <summary>Settings, grouped like the Mac app: General, Capture, Video, Audio, Camera, Output, Shortcuts, About.</summary>
    public partial class SettingsWindow : Window
    {
        public sealed class Option
        {
            public Option(string label, object value) { Label = label; Value = value; }
            public string Label { get; }
            public object Value { get; }
        }

        public const string WebsiteUrl = "https://github.com/satheez/reelmark";

        static SettingsWindow current;
        readonly AppSettings settings = AppSettings.Current;

        SettingsWindow()
        {
            InitializeComponent();

            CountdownBox.ItemsSource = new[] { new Option("Off", 0), new Option("3 seconds", 3), new Option("5 seconds", 5) };
            FormatBox.ItemsSource = new[]
            {
                new Option("H.264 (MP4)", VideoFormat.H264),
                new Option("HEVC (MP4)", VideoFormat.Hevc),
            };
            FrameRateBox.ItemsSource = new[] { new Option("24 fps", 24), new Option("30 fps", 30), new Option("60 fps", 60) };
            QualityBox.ItemsSource = new[]
            {
                new Option("Standard", VideoQuality.Standard),
                new Option("High", VideoQuality.High),
                new Option("Maximum", VideoQuality.Maximum),
            };
            ResolutionBox.ItemsSource = new[]
            {
                new Option("Native", VideoResolution.Native),
                new Option("1080p", VideoResolution.P1080),
                new Option("720p", VideoResolution.P720),
            };
            CornerBox.ItemsSource = new[]
            {
                new Option("Bottom right", CameraCorner.BottomRight),
                new Option("Bottom left", CameraCorner.BottomLeft),
                new Option("Top right", CameraCorner.TopRight),
                new Option("Top left", CameraCorner.TopLeft),
            };
            SizeBox.ItemsSource = new[]
            {
                new Option("Small", CameraSize.Small),
                new Option("Medium", CameraSize.Medium),
                new Option("Large", CameraSize.Large),
            };
            MicrophoneBox.ItemsSource = Microphones();
            CameraBox.ItemsSource = Cameras();

            VersionText.Text = "Version " + Assembly.GetExecutingAssembly().GetName().Version.ToString(3);
            var failed = RecorderController.Current?.FailedShortcuts;
            if (failed != null && failed.Count > 0)
            {
                ShortcutWarning.Text = $"Another app already uses {string.Join(", ", failed)}, so {(failed.Count == 1 ? "it doesn't" : "they don't")} work in Reelmark.";
                ShortcutWarning.Visibility = Visibility.Visible;
            }

            DataContext = settings;
            UpdateFolderText();
            Nav.SelectedIndex = 0;

            Deactivated += (s, e) => settings.Save();
            Closed += (s, e) =>
            {
                settings.Save();
                if (current == this) current = null;
            };
        }

        public static void Open(string section = null)
        {
            if (current == null)
            {
                current = new SettingsWindow();
                current.Show();
            }
            if (section != null) current.SelectSection(section);
            if (current.WindowState == WindowState.Minimized) current.WindowState = WindowState.Normal;
            current.Activate();
        }

        /// <summary>Screenshots use made-up device names instead of asking the system.</summary>
        static bool sampleDevices;

        /// <summary>For screenshots.</summary>
        internal static SettingsWindow CreateForScreenshot()
        {
            sampleDevices = true;
            return new SettingsWindow();
        }

        internal void SelectSection(string section)
        {
            foreach (ListBoxItem item in Nav.Items)
                if ((string)item.Tag == section) Nav.SelectedItem = item;
        }

        static List<Option> Microphones()
        {
            var list = new List<Option> { new Option("System default", "") };
            if (sampleDevices || !AudioDevices.HasMicrophone()) return list;
            try
            {
                list.AddRange(Recorder.GetSystemAudioCaptureDevices().Select(d => new Option(d.FriendlyName, d.DeviceName)));
            }
            catch { }
            return list;
        }

        static List<Option> Cameras()
        {
            var list = new List<Option> { new Option("First available", "") };
            if (sampleDevices) return list;
            try
            {
                list.AddRange(Recorder.GetSystemVideoCaptureDevices().Select(c => new Option(c.FriendlyName, c.DeviceName)));
            }
            catch { }
            return list;
        }

        void OnNavigate(object sender, SelectionChangedEventArgs e)
        {
            if (!(Nav.SelectedItem is ListBoxItem item)) return;
            var section = (string)item.Tag;
            PageTitleText.Text = section;
            var pages = new Dictionary<string, FrameworkElement>
            {
                ["General"] = GeneralPage, ["Capture"] = CapturePage, ["Video"] = VideoPage, ["Audio"] = AudioPage,
                ["Camera"] = CameraPage, ["Output"] = OutputPage, ["Shortcuts"] = ShortcutsPage, ["About"] = AboutPage,
            };
            foreach (var page in pages) page.Value.Visibility = page.Key == section ? Visibility.Visible : Visibility.Collapsed;
            PageScroller.ScrollToTop();
        }

        void OnLaunchAtLoginChanged(object sender, RoutedEventArgs e)
        {
            // Read the switch itself: the binding may not have updated the setting yet.
            var on = ((CheckBox)sender).IsChecked == true;
            settings.LaunchAtLogin = on;
            StartupRegistration.Apply(on);
            settings.Save();
        }

        void OnMicPrivacy(object sender, RoutedEventArgs e) => OpenUri("ms-settings:privacy-microphone");
        void OnCameraPrivacy(object sender, RoutedEventArgs e) => OpenUri("ms-settings:privacy-webcam");
        void OnOpenWebsite(object sender, RoutedEventArgs e) => OpenUri(WebsiteUrl);
        void OnReportProblem(object sender, RoutedEventArgs e) => OpenUri(WebsiteUrl + "/issues");

        static void OpenUri(string uri)
        {
            try { Process.Start(new ProcessStartInfo(uri) { UseShellExecute = true }); } catch { }
        }

        void OnChangeFolder(object sender, RoutedEventArgs e)
        {
            using (var dialog = new Forms.FolderBrowserDialog
            {
                Description = "Choose where Reelmark saves recordings",
                SelectedPath = settings.EffectiveSaveFolder,
                ShowNewFolderButton = true,
            })
            {
                if (dialog.ShowDialog() != Forms.DialogResult.OK) return;
                settings.SaveFolder = dialog.SelectedPath;
                settings.Save();
                UpdateFolderText();
                LibraryWindow.RefreshIfOpen();
            }
        }

        void OnOpenFolder(object sender, RoutedEventArgs e) => Recordings.OpenFolder(settings.EffectiveSaveFolder);

        void UpdateFolderText() => FolderText.Text = settings.EffectiveSaveFolder;
    }
}
