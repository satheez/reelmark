using System;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Reelmark.Core;

namespace Reelmark.UI
{
    public enum SourceState
    {
        Live,
        Muted,   // recorded as silence; click to unmute
        Off,     // not captured in this recording
    }

    /// <summary>
    /// The floating bar shown while recording: status, live audio and controls.
    /// Drag any empty part of it to move it; buttons still just click. It never appears in the video.
    /// </summary>
    public partial class ControlBarWindow : Window
    {
        static readonly Brush White = Brushes.White;
        static readonly Brush Dim = new SolidColorBrush(Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF));
        static readonly Brush Red = new SolidColorBrush(Color.FromRgb(0xFF, 0x3B, 0x30));

        readonly DispatcherTimer discardReset = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
        bool confirmingDiscard;
        string time = "0:00";
        SourceState mic = SourceState.Off, system = SourceState.Off;

        public event Action MicClicked;
        public event Action SystemClicked;
        public event Action StopClicked;
        public event Action DiscardConfirmed;
        /// <summary>The user dragged the bar somewhere else.</summary>
        public event Action Moved;

        /// <summary>False on Windows versions that can't hide a window from capture.</summary>
        public bool IsHiddenFromCapture { get; private set; }

        public ControlBarWindow()
        {
            InitializeComponent();
            SourceInitialized += (s, e) =>
            {
                Native.MakeToolWindow(this);
                IsHiddenFromCapture = Native.ExcludeFromCapture(this);
                Native.RoundCorners(this);
            };
            discardReset.Tick += (s, e) => SetConfirmingDiscard(false);
        }

        public void SetTime(string text)
        {
            time = text;
            if (!confirmingDiscard) TimeText.Text = text;
        }

        public void SetSources(SourceState micState, SourceState systemState)
        {
            mic = micState;
            system = systemState;
            Apply(MicIcon, MicWave, MicButton, mic, "\uE720", "\uEC54", // Microphone, MicOff
                  "Recording your microphone. Click to mute.",
                  "Microphone muted. Click to unmute.",
                  "No microphone is available for this recording. Check Settings → Audio and Windows privacy settings.");
            Apply(SystemIcon, SystemWave, SystemButton, system, "\uE767", "\uE74F", // Volume, Mute
                  "Recording sound from your PC. Click to mute.",
                  "System audio muted. Click to unmute.",
                  "No speakers or headphones were found, so there's no system audio to record.");
        }

        static void Apply(System.Windows.Controls.TextBlock icon, Waveform wave, System.Windows.Controls.Button button,
                          SourceState state, string onGlyph, string offGlyph,
                          string liveTip, string mutedTip, string offTip)
        {
            icon.Text = state == SourceState.Live ? onGlyph : offGlyph;
            icon.Foreground = state == SourceState.Muted ? Red : state == SourceState.Off ? Dim : White;
            // While muted the wave stays (flat and faded) so the bar doesn't change width.
            wave.Visibility = state == SourceState.Off ? Visibility.Collapsed : Visibility.Visible;
            wave.Opacity = state == SourceState.Muted ? 0.3 : 1;
            button.ToolTip = state == SourceState.Live ? liveTip : state == SourceState.Muted ? mutedTip : offTip;
            button.Cursor = state == SourceState.Off ? Cursors.Arrow : Cursors.Hand;
        }

        public void SetLevels(float[] micLevels, float[] systemLevels)
        {
            if (mic != SourceState.Off) MicWave.SetLevels(micLevels);
            if (system != SourceState.Off) SystemWave.SetLevels(systemLevels);
            // The icon brightens while sound is coming in.
            if (mic == SourceState.Live) MicIcon.Opacity = micLevels[micLevels.Length - 1] > 0.08f ? 1 : 0.65;
            if (system == SourceState.Live) SystemIcon.Opacity = systemLevels[systemLevels.Length - 1] > 0.08f ? 1 : 0.65;
        }

        // ---- Buttons ----

        void OnMicClick(object sender, RoutedEventArgs e)
        {
            if (mic != SourceState.Off) MicClicked?.Invoke();
        }

        void OnSystemClick(object sender, RoutedEventArgs e)
        {
            if (system != SourceState.Off) SystemClicked?.Invoke();
        }

        void OnStopClick(object sender, RoutedEventArgs e) => StopClicked?.Invoke();

        /// <summary>Discarding needs a second click within 3 seconds, so a stray click can't lose a recording.</summary>
        void OnDiscardClick(object sender, RoutedEventArgs e)
        {
            if (confirmingDiscard)
            {
                SetConfirmingDiscard(false);
                DiscardConfirmed?.Invoke();
            }
            else
            {
                SetConfirmingDiscard(true);
            }
        }

        void SetConfirmingDiscard(bool confirming)
        {
            confirmingDiscard = confirming;
            discardReset.Stop();
            if (confirming)
            {
                TimeText.Text = "Discard?";
                TimeText.Foreground = Red;
                DiscardButton.Background = Red;
                DiscardIcon.Foreground = White;
                DiscardButton.ToolTip = "Click again to delete this recording";
                discardReset.Start();
            }
            else
            {
                TimeText.Text = time;
                TimeText.Foreground = White;
                DiscardButton.Background = Brushes.Transparent;
                DiscardIcon.Foreground = new SolidColorBrush(Color.FromArgb(0xCC, 0xFF, 0xFF, 0xFF));
                DiscardButton.ToolTip = "Discard recording";
            }
        }

        // ---- Dragging ----

        /// <summary>Buttons handle their own clicks, so this only runs for the bar's empty parts.</summary>
        void OnDragStart(object sender, MouseButtonEventArgs e)
        {
            if (e.ChangedButton != MouseButton.Left) return;
            try { DragMove(); } catch (InvalidOperationException) { return; }
            Moved?.Invoke();
        }
    }
}
