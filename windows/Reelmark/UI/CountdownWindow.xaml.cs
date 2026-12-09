using System;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using Reelmark.Core;

namespace Reelmark.UI
{
    /// <summary>3-2-1 before recording starts. Esc or a click cancels.</summary>
    public partial class CountdownWindow : Window
    {
        readonly TaskCompletionSource<bool> result = new TaskCompletionSource<bool>();
        readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        int remaining;

        CountdownWindow(int seconds)
        {
            InitializeComponent();
            remaining = seconds;
            Number.Text = seconds.ToString();
            timer.Tick += (s, e) =>
            {
                remaining--;
                if (remaining <= 0) Finish(true);
                else Number.Text = remaining.ToString();
            };
            KeyDown += (s, e) => { if (e.Key == Key.Escape) Finish(false); };
            MouseLeftButtonUp += (s, e) => Finish(false);
            SourceInitialized += (s, e) => Native.ExcludeFromCapture(this);
        }

        /// <summary>Shows the countdown centred on a screen (pixel bounds). False if cancelled.</summary>
        public static Task<bool> Run(int seconds, Int32Rect screen)
        {
            if (seconds <= 0) return Task.FromResult(true);
            var window = new CountdownWindow(seconds);
            var scale = Native.ScaleAt(screen.X + screen.Width / 2, screen.Y + screen.Height / 2);
            int size = (int)Math.Round(200 * scale);
            Native.MoveTo(window, screen.X + (screen.Width - size) / 2, screen.Y + (screen.Height - size) / 2, size, size);
            window.Show();
            window.Activate(); // so Esc reaches it
            window.timer.Start();
            return window.result.Task;
        }

        void Finish(bool completed)
        {
            if (result.Task.IsCompleted) return;
            timer.Stop();
            Close();
            result.SetResult(completed);
        }
    }
}
