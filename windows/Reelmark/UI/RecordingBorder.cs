using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Reelmark.Core;

namespace Reelmark.UI
{
    /// <summary>
    /// A blinking red outline around the area being recorded, so you can see what's in the video.
    /// It's four thin solid windows (one per edge) rather than one see-through window, because Windows can
    /// reliably keep solid windows out of the capture. Clicks pass straight through it.
    /// </summary>
    sealed class RecordingBorder
    {
        static readonly Brush Bright = Frozen(Color.FromRgb(0xFF, 0x3B, 0x30));
        static readonly Brush Faint = Frozen(Color.FromRgb(0x80, 0x22, 0x1D));

        readonly List<Window> strips = new List<Window>();
        readonly DispatcherTimer blink = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        bool bright = true;

        /// <summary>
        /// Outlines a rectangle in screen pixels. With <paramref name="outside"/> the strips sit just outside it
        /// (for areas); otherwise just inside (for a whole display). Returns false if Windows can't hide the
        /// border from the recording, in which case nothing is shown.
        /// </summary>
        public bool Show(Int32Rect area, bool outside)
        {
            Hide();
            int t = Math.Max(3, (int)Math.Round(3 * Native.ScaleAt(area.X + area.Width / 2, area.Y + area.Height / 2)));
            int x = area.X, y = area.Y, w = area.Width, h = area.Height;
            var edges = outside
                ? new[]
                {
                    new Int32Rect(x - t, y - t, w + 2 * t, t),   // top
                    new Int32Rect(x - t, y + h, w + 2 * t, t),   // bottom
                    new Int32Rect(x - t, y, t, h),               // left
                    new Int32Rect(x + w, y, t, h),               // right
                }
                : new[]
                {
                    new Int32Rect(x, y, w, t),
                    new Int32Rect(x, y + h - t, w, t),
                    new Int32Rect(x, y + t, t, h - 2 * t),
                    new Int32Rect(x + w - t, y + t, t, h - 2 * t),
                };

            foreach (var edge in edges)
            {
                var strip = new Window
                {
                    WindowStyle = WindowStyle.None,
                    ResizeMode = ResizeMode.NoResize,
                    ShowInTaskbar = false,
                    ShowActivated = false,
                    Topmost = true,
                    Background = Bright,
                    WindowStartupLocation = WindowStartupLocation.Manual,
                    Left = -10000,
                    Top = -10000,
                    Width = 10,
                    Height = 10,
                    Title = "Reelmark border",
                };
                var hwnd = Native.Handle(strip);
                Native.MakeToolWindow(strip, clickThrough: true);
                if (!Native.ExcludeFromCapture(strip))
                {
                    strip.Close();
                    Hide();
                    return false;
                }
                HwndSource.FromHwnd(hwnd)?.AddHook(PassClicksThrough);
                Native.MoveTo(strip, edge.X, edge.Y, edge.Width, edge.Height);
                strip.Show();
                strips.Add(strip);
            }

            blink.Tick += OnBlink;
            blink.Start();
            return true;
        }

        public void Hide()
        {
            blink.Stop();
            blink.Tick -= OnBlink;
            foreach (var strip in strips) strip.Close();
            strips.Clear();
        }

        void OnBlink(object sender, EventArgs e)
        {
            bright = !bright;
            foreach (var strip in strips) strip.Background = bright ? Bright : Faint;
        }

        /// <summary>Answers "transparent" to hit tests, so clicks reach whatever is underneath.</summary>
        static IntPtr PassClicksThrough(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            const int WM_NCHITTEST = 0x0084, HTTRANSPARENT = -1;
            if (msg != WM_NCHITTEST) return IntPtr.Zero;
            handled = true;
            return new IntPtr(HTTRANSPARENT);
        }

        static Brush Frozen(Color color)
        {
            var brush = new SolidColorBrush(color);
            brush.Freeze();
            return brush;
        }
    }
}
