using System;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Reelmark.Core;
using Forms = System.Windows.Forms;

namespace Reelmark.UI
{
    /// <summary>
    /// The card that appears in the corner after a recording: open it, drag it into another app,
    /// show it in its folder, copy it, or move it to the Recycle Bin. Hides itself after 10 seconds unless hovered.
    /// </summary>
    public partial class PreviewToast : Window
    {
        static PreviewToast current;

        readonly string path;
        readonly DispatcherTimer hideTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(10) };
        Point pressedAt;
        bool pressed;

        PreviewToast(string path, BitmapSource thumbnail, string duration, long bytes)
        {
            InitializeComponent();
            this.path = path;
            NameText.Text = System.IO.Path.GetFileNameWithoutExtension(path);
            DetailsText.Text = $"{System.IO.Path.GetExtension(path).TrimStart('.').ToUpperInvariant()} · {Recordings.FormatSize(bytes)}";
            if (thumbnail != null)
            {
                Thumb.Background = new ImageBrush(thumbnail) { Stretch = Stretch.UniformToFill };
                FilmIcon.Visibility = Visibility.Collapsed;
            }
            if (!string.IsNullOrEmpty(duration))
            {
                DurationText.Text = duration;
                DurationBadge.Visibility = Visibility.Visible;
            }

            hideTimer.Tick += (s, e) => Close();
            MouseEnter += (s, e) => { hideTimer.Stop(); CloseButton.Visibility = Visibility.Visible; };
            MouseLeave += (s, e) => { hideTimer.Start(); CloseButton.Visibility = Visibility.Collapsed; };
            SourceInitialized += (s, e) => Native.MakeToolWindow(this);
            Closed += (s, e) => { hideTimer.Stop(); if (current == this) current = null; };
        }

        /// <summary>Shows the card for a file in the bottom-right corner of a display.</summary>
        public static void Present(string path, Forms.Screen screen)
        {
            current?.Close();
            long bytes = 0;
            try { bytes = new System.IO.FileInfo(path).Length; } catch { }
            var toast = new PreviewToast(path, Thumbnails.Load(path, 600), Thumbnails.ReadDuration(path), bytes);
            current = toast;
            var area = (screen ?? Forms.Screen.PrimaryScreen).WorkingArea;
            toast.ContentRendered += (s, e) =>
            {
                var size = Native.PixelBounds(toast);
                Native.MoveTo(toast, area.Right - (size.Right - size.Left), area.Bottom - (size.Bottom - size.Top));
            };
            toast.Show();
            toast.hideTimer.Start();
        }

        public static void Dismiss() => current?.Close();

        /// <summary>A sample card for screenshots.</summary>
        internal static PreviewToast CreateDemo(string name, BitmapSource thumbnail, string duration, long bytes) =>
            new PreviewToast(name + ".mp4", thumbnail, duration, bytes);

        // ---- Thumbnail: click opens, drag shares ----

        void OnThumbDown(object sender, MouseButtonEventArgs e)
        {
            pressed = true;
            pressedAt = e.GetPosition(this);
            Thumb.CaptureMouse();
        }

        void OnThumbMove(object sender, MouseEventArgs e)
        {
            if (!pressed || e.LeftButton != MouseButtonState.Pressed) return;
            var p = e.GetPosition(this);
            if (Math.Abs(p.X - pressedAt.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(p.Y - pressedAt.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            pressed = false;
            Thumb.ReleaseMouseCapture();
            DragDrop.DoDragDrop(Thumb, new DataObject(DataFormats.FileDrop, new[] { path }), DragDropEffects.Copy);
        }

        void OnThumbUp(object sender, MouseButtonEventArgs e)
        {
            Thumb.ReleaseMouseCapture();
            if (!pressed) return;
            pressed = false;
            Recordings.Open(path);
            Close();
        }

        // ---- Buttons ----

        void OnOpen(object sender, RoutedEventArgs e) { Recordings.Open(path); Close(); }
        void OnReveal(object sender, RoutedEventArgs e) { Recordings.ShowInFolder(path); Close(); }
        void OnCopy(object sender, RoutedEventArgs e) { Recordings.CopyToClipboard(new[] { path }); Close(); }
        void OnClose(object sender, RoutedEventArgs e) => Close();

        void OnDelete(object sender, RoutedEventArgs e)
        {
            hideTimer.Stop();
            if (Recordings.MoveToRecycleBin(path)) Close();
        }
    }
}
