using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Reelmark.Core;
using Reelmark.UI;

namespace Reelmark.Testing
{
    /// <summary>
    /// "Reelmark.exe --screenshots [folder]": opens each window with sample content and saves a PNG of it,
    /// for the README. The GitHub build runs this on a real Windows machine.
    /// </summary>
    static class Screenshots
    {
        const double Scale = 2; // crisp on high-resolution displays

        static string logFile;

        /// <summary>Writes each step to screenshots.log straight away, so a crash still shows how far it got.</summary>
        static void Log(string line)
        {
            try { File.AppendAllText(logFile, line + Environment.NewLine); } catch { }
        }

        public static void Run(Application app, string folder)
        {
            Directory.CreateDirectory(folder);
            logFile = Path.Combine(folder, "screenshots.log");
            File.WriteAllText(logFile, "");
            Log("Starting");
            app.Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() =>
            {
                try
                {
                    Log("Settings window");
                    var settings = SettingsWindow.CreateForScreenshot();
                    foreach (var section in new[] { "General", "Capture", "Video", "Audio", "Camera", "Output", "Shortcuts", "About" })
                    {
                        settings.SelectSection(section);
                        Save(settings, Path.Combine(folder, $"windows-settings-{section.ToLowerInvariant()}.png"), cornerRadius: 8);
                    }
                    settings.Close();

                    Log("Recording bar");
                    var bar = new ControlBarWindow();
                    bar.SetSources(SourceState.Live, SourceState.Live);
                    bar.SetTime("1:24");
                    bar.SetLevels(Wave(0.9f, 1.3f), Wave(0.55f, 0.6f));
                    Save(bar, Path.Combine(folder, "windows-recording-bar.png"), cornerRadius: 10);
                    bar.Close();

                    Log("Recordings window");
                    var library = LibraryWindow.CreateDemo(SampleRecordings());
                    Save(library, Path.Combine(folder, "windows-library.png"), cornerRadius: 8);
                    library.Close();

                    Log("Preview card");
                    var toast = PreviewToast.CreateDemo("Reelmark 2026-12-09 at 15.04.12", SampleThumbnail(0), "0:42", 18_400_000);
                    Save(toast, Path.Combine(folder, "windows-preview.png"), cornerRadius: 0);
                    toast.Close();

                    Log("PASS");
                    app.Shutdown(0);
                }
                catch (Exception e)
                {
                    Log("FAIL: " + e);
                    app.Shutdown(1);
                }
            }));
        }

        /// <summary>Shows the window off-screen, lets it lay out, and renders its content (window background included).</summary>
        static void Save(Window window, string path, double cornerRadius)
        {
            if (!window.IsVisible)
            {
                window.ShowActivated = false;
                window.WindowStartupLocation = WindowStartupLocation.Manual;
                window.Left = -30000;
                window.Top = -30000;
                window.Show();
            }
            window.UpdateLayout();
            Settle();

            // Transparent windows (the preview card) are drawn whole, with their margin and shadow;
            // others as their content, clipped to rounded corners below.
            var content = window.AllowsTransparency
                ? (FrameworkElement)VisualTreeHelper.GetChild(window, 0)
                : (FrameworkElement)window.Content;
            var size = new Size(Math.Ceiling(content.ActualWidth), Math.Ceiling(content.ActualHeight));
            var bounds = new Rect(size);
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                if (cornerRadius > 0) dc.PushClip(new RectangleGeometry(bounds, cornerRadius, cornerRadius));
                if (!window.AllowsTransparency && window.Background != null) dc.DrawRectangle(window.Background, null, bounds);
                // An absolute viewbox maps the element's own area exactly, whatever its margins or shadows.
                dc.DrawRectangle(new VisualBrush(content) { Stretch = Stretch.Fill, Viewbox = bounds, ViewboxUnits = BrushMappingMode.Absolute },
                                 null, bounds);
                if (cornerRadius > 0)
                {
                    dc.Pop();
                    var edge = new Pen(new SolidColorBrush(Color.FromArgb(0x26, 0, 0, 0)), 1);
                    dc.DrawRoundedRectangle(null, edge, new Rect(0.5, 0.5, size.Width - 1, size.Height - 1), cornerRadius, cornerRadius);
                }
            }

            var bitmap = new RenderTargetBitmap((int)(size.Width * Scale), (int)(size.Height * Scale),
                                                96 * Scale, 96 * Scale, PixelFormats.Pbgra32);
            bitmap.Render(visual);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using (var stream = File.Create(path)) encoder.Save(stream);
            Log("Saved " + Path.GetFileName(path));
        }

        /// <summary>Runs queued layout, binding and render work.</summary>
        static void Settle()
        {
            for (int i = 0; i < 3; i++)
            {
                var frame = new DispatcherFrame();
                Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ContextIdle,
                    new Action(() => frame.Continue = false));
                Dispatcher.PushFrame(frame);
            }
        }

        static float[] Wave(float amplitude, float speed)
        {
            var levels = new float[MeterModel.BarCount];
            for (int i = 0; i < levels.Length; i++)
                levels[i] = Math.Max(0, amplitude * (float)Math.Abs(Math.Sin(i * speed * 0.7)) * (0.4f + 0.6f * i / levels.Length));
            return levels;
        }

        static List<RecordingItem> SampleRecordings()
        {
            var today = DateTime.Today;
            return new List<RecordingItem>
            {
                new RecordingItem("Product demo", today.AddHours(15).AddMinutes(4), 18_400_000, "0:42", SampleThumbnail(0)),
                new RecordingItem("Bug report – checkout", today.AddHours(11).AddMinutes(20), 6_200_000, "0:18", SampleThumbnail(1)),
                new RecordingItem("Design review", today.AddHours(9).AddMinutes(48), 96_000_000, "4:05", SampleThumbnail(2)),
                new RecordingItem("Onboarding walkthrough", today.AddDays(-1).AddHours(16), 142_000_000, "7:31", SampleThumbnail(3)),
                new RecordingItem("Release notes video", today.AddDays(-1).AddHours(10), 41_000_000, "2:12", SampleThumbnail(4)),
            };
        }

        /// <summary>A made-up screen: a coloured desktop with a window on it.</summary>
        static BitmapSource SampleThumbnail(int variant)
        {
            var palettes = new[]
            {
                (Color.FromRgb(0x2B, 0x5F, 0xD9), Color.FromRgb(0x8E, 0x5C, 0xF7)),
                (Color.FromRgb(0x0F, 0x9D, 0x8A), Color.FromRgb(0x2B, 0x6C, 0xB0)),
                (Color.FromRgb(0xF0, 0x7B, 0x3F), Color.FromRgb(0xD9, 0x3A, 0x6A)),
                (Color.FromRgb(0x3A, 0x3D, 0x4A), Color.FromRgb(0x6B, 0x70, 0x86)),
                (Color.FromRgb(0x5B, 0x8D, 0xEF), Color.FromRgb(0x47, 0xC2, 0xB1)),
            };
            var (from, to) = palettes[variant % palettes.Length];
            const int w = 480, h = 300;
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                dc.DrawRectangle(new LinearGradientBrush(from, to, 35), null, new Rect(0, 0, w, h));
                var window = new Rect(60 + variant * 6, 44, 360, 212);
                dc.DrawRoundedRectangle(Brushes.White, null, window, 10, 10);
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb(0xF1, 0xF1, 0xF3)), null,
                    new Rect(window.X, window.Y, window.Width, 26), 10, 10);
                var line = new SolidColorBrush(Color.FromRgb(0xDD, 0xDF, 0xE4));
                for (int i = 0; i < 5; i++)
                    dc.DrawRoundedRectangle(line, null, new Rect(window.X + 20, window.Y + 46 + i * 28, 200 - i * 22, 10), 5, 5);
                dc.DrawRoundedRectangle(new SolidColorBrush(from), null, new Rect(window.Right - 130, window.Y + 46, 110, 120), 8, 8);
            }
            var bitmap = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(visual);
            bitmap.Freeze();
            return bitmap;
        }
    }
}
