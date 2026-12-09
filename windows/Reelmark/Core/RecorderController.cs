using System;
using System.Collections.Generic;
using System.IO;
using System.Media;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using Reelmark.UI;
using ScreenRecorderLib;
using Forms = System.Windows.Forms;

namespace Reelmark.Core
{
    /// <summary>Runs a recording from start to finish: choosing what to record, countdown, the bar, saving.</summary>
    sealed class RecorderController
    {
        enum State { Idle, Preparing, Recording, Finishing }

        /// <summary>What was asked for, kept so a recording can be restarted without the microphone.</summary>
        sealed class Plan
        {
            public RecordingTarget Target;
            public Forms.Screen Screen;
            public Int32Rect? Outline;
            public bool OutlineOutside;
        }

        public static RecorderController Current { get; private set; }

        readonly Dispatcher dispatcher;
        readonly MeterModel levels = new MeterModel();
        State state = State.Idle;
        RecordingSession session;
        ControlBarWindow bar;
        RecordingBorder border;
        AudioMeters meters;
        DispatcherTimer timer;
        DateTime startedAt;
        int ticks;
        SourceState micState, systemState;
        Plan plan;
        bool retriedWithoutMic;
        bool stoppedForLowDisk;

        public RecorderController(Dispatcher dispatcher)
        {
            this.dispatcher = dispatcher;
            Current = this;
        }

        public event Action StateChanged;
        /// <summary>The elapsed time changed (once a second while recording).</summary>
        public event Action Tick;

        public bool IsIdle => state == State.Idle;
        public bool IsRecording => state == State.Recording;
        public string ElapsedText { get; private set; } = "0:00";
        /// <summary>The file being written, so the library can leave it out until it's finished.</summary>
        public string ActiveOutputPath { get; private set; }
        public IReadOnlyList<string> FailedShortcuts { get; set; } = new List<string>();

        static AppSettings Settings => AppSettings.Current;

        // ---- Entry points ----

        public async void RecordFullScreen()
        {
            if (!BeginPreparing()) return;
            var screen = ScreenUnderMouse();
            var bounds = ToRect(screen.Bounds);
            await StartAsync(new Plan
            {
                Target = RecordingTarget.Display(screen.DeviceName, new Int32Rect(0, 0, bounds.Width, bounds.Height)),
                Screen = screen,
                Outline = bounds,
                OutlineOutside = false,
            }, countdown: true);
        }

        public async void RecordArea()
        {
            if (!BeginPreparing()) return;
            var selection = await AreaSelector.Select(Settings);
            if (selection == null)
            {
                SetState(State.Idle);
                return;
            }
            Settings.LastArea = AreaSelector.FormatArea(selection.PixelArea);
            Settings.LastAreaDisplay = selection.Screen.DeviceName;
            Settings.Save();

            var area = selection.PixelArea;
            var screenBounds = selection.Screen.Bounds;
            await StartAsync(new Plan
            {
                Target = RecordingTarget.Region(selection.Screen.DeviceName, area),
                Screen = selection.Screen,
                Outline = new Int32Rect(screenBounds.X + area.X, screenBounds.Y + area.Y, area.Width, area.Height),
                OutlineOutside = true,
            }, countdown: true);
        }

        public async void RecordWindow()
        {
            if (!BeginPreparing()) return;
            var handle = WindowPickerWindow.Pick();
            if (handle == IntPtr.Zero)
            {
                SetState(State.Idle);
                return;
            }
            await StartAsync(new Plan
            {
                Target = RecordingTarget.ForWindow(handle),
                Screen = Forms.Screen.FromHandle(handle),
                Outline = null, // the window moves; it's outlined by its own frame
            }, countdown: true);
        }

        public void Stop()
        {
            if (state != State.Recording) return;
            SetState(State.Finishing);
            TearDownRecordingUi();
            session?.Stop();
        }

        public void Discard()
        {
            if (state != State.Recording) return;
            SetState(State.Finishing);
            TearDownRecordingUi();
            session?.Discard();
        }

        /// <summary>Mutes or unmutes one audio source mid-recording. A muted source is recorded as silence.</summary>
        public void ToggleMute(AudioKind kind)
        {
            if (state != State.Recording || session == null) return;
            if (kind == AudioKind.Microphone)
            {
                if (micState == SourceState.Off) return;
                micState = micState == SourceState.Live ? SourceState.Muted : SourceState.Live;
                session.SetMuted(AudioKind.Microphone, micState == SourceState.Muted);
                levels.ClearMic();
            }
            else
            {
                if (systemState == SourceState.Off) return;
                systemState = systemState == SourceState.Live ? SourceState.Muted : SourceState.Live;
                session.SetMuted(AudioKind.System, systemState == SourceState.Muted);
                levels.ClearSystem();
            }
            bar?.SetSources(micState, systemState);
            bar?.SetLevels(levels.MicLevels, levels.SystemLevels);
        }

        /// <summary>Called when the app quits: finish any recording so the file is saved.</summary>
        public void Shutdown()
        {
            if (state == State.Recording) session?.Stop();
            TearDownRecordingUi();
        }

        // ---- Starting ----

        bool BeginPreparing()
        {
            // Like on the Mac, any record shortcut also stops a recording in progress.
            if (state == State.Recording)
            {
                Stop();
                return false;
            }
            if (state != State.Idle) return false;
            if (!Recordings.ConfirmEnoughSpace(Settings)) return false;
            PreviewToast.Dismiss();
            retriedWithoutMic = false;
            stoppedForLowDisk = false;
            SetState(State.Preparing);
            return true;
        }

        async Task StartAsync(Plan newPlan, bool countdown)
        {
            plan = newPlan;
            if (countdown && !await CountdownWindow.Run(Settings.CountdownSeconds, ToRect(plan.Screen.Bounds)))
            {
                SetState(State.Idle);
                return;
            }

            string path;
            try { path = Recordings.NextPath(Settings); }
            catch (Exception e)
            {
                ShowError("Reelmark can't save to the recordings folder.", e.Message + "\n\nChoose another folder in Settings → Output.");
                SetState(State.Idle);
                return;
            }

            // The start sound plays before capture begins, so it isn't in the video.
            PlaySound("Speech On.wav", wait: true);

            // The microphone is captured whenever there is one, so it can be switched on from the bar
            // mid-recording. With "Record microphone" off it starts muted (recorded as silence).
            bool includeMic = !retriedWithoutMic && HasMicrophone();
            session = new RecordingSession(dispatcher);
            session.Completed += OnCompleted;
            session.Failed += OnFailed;
            session.Discarded += OnDiscarded;
            try
            {
                ActiveOutputPath = path;
                session.Start(plan.Target, path, Settings,
                              systemMuted: !Settings.RecordSystemAudio,
                              includeMicrophone: includeMic,
                              microphoneMuted: !Settings.RecordMicrophone);
            }
            catch (Exception e)
            {
                session = null;
                ActiveOutputPath = null;
                ShowError("Recording couldn't start.", Explain(e.Message));
                SetState(State.Idle);
                return;
            }

            micState = session.HasMicrophone ? (Settings.RecordMicrophone ? SourceState.Live : SourceState.Muted) : SourceState.Off;
            systemState = session.HasSystemAudio ? (Settings.RecordSystemAudio ? SourceState.Live : SourceState.Muted) : SourceState.Off;
            meters?.Dispose();
            meters = new AudioMeters(Settings.MicrophoneDevice);
            levels.Reset();
            startedAt = DateTime.Now;
            ElapsedText = "0:00";
            ticks = 0;

            ShowBar(plan.Screen);
            if (Settings.ShowBorder && plan.Outline is Int32Rect outline)
            {
                border = new RecordingBorder();
                if (!border.Show(outline, plan.OutlineOutside)) border = null;
            }

            timer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(50) };
            timer.Tick += OnTick;
            timer.Start();
            SetState(State.Recording);
        }

        static bool HasMicrophone()
        {
            try { return Recorder.GetSystemAudioCaptureDevices().Count > 0; }
            catch { return false; }
        }

        void ShowBar(Forms.Screen screen)
        {
            bar = new ControlBarWindow();
            bar.MicClicked += () => ToggleMute(AudioKind.Microphone);
            bar.SystemClicked += () => ToggleMute(AudioKind.System);
            bar.StopClicked += Stop;
            bar.DiscardConfirmed += Discard;
            bar.Moved += SaveBarPosition;
            bar.SetSources(micState, systemState);
            bar.SetTime("0:00");
            var window = bar;
            window.ContentRendered += (s, e) => PlaceBar(window, screen);
            window.Show();
        }

        /// <summary>Bottom centre of the screen, or wherever it was last dragged to if that's still on a screen.</summary>
        static void PlaceBar(ControlBarWindow window, Forms.Screen screen)
        {
            var bounds = Native.PixelBounds(window);
            int width = bounds.Right - bounds.Left, height = bounds.Bottom - bounds.Top;
            var area = screen.WorkingArea;
            int margin = (int)Math.Round(20 * Native.ScaleAt(area.X + area.Width / 2, area.Y + area.Height / 2));
            int x = area.X + (area.Width - width) / 2, y = area.Bottom - height - margin;

            if (Settings.ControlBarX is int savedX && Settings.ControlBarY is int savedY)
            {
                var saved = new System.Drawing.Rectangle(savedX, savedY, width, height);
                foreach (var s in Forms.Screen.AllScreens)
                {
                    if (s.WorkingArea.Contains(saved))
                    {
                        x = savedX;
                        y = savedY;
                        break;
                    }
                }
            }
            Native.MoveTo(window, x, y);
        }

        void SaveBarPosition()
        {
            if (bar == null) return;
            var bounds = Native.PixelBounds(bar);
            Settings.ControlBarX = bounds.Left;
            Settings.ControlBarY = bounds.Top;
            Settings.Save();
        }

        // ---- While recording ----

        void OnTick(object sender, EventArgs e)
        {
            if (state != State.Recording) return;
            var seconds = (int)(DateTime.Now - startedAt).TotalSeconds;
            var text = seconds >= 3600
                ? $"{seconds / 3600}:{seconds / 60 % 60:00}:{seconds % 60:00}"
                : $"{seconds / 60}:{seconds % 60:00}";
            if (text != ElapsedText)
            {
                ElapsedText = text;
                bar?.SetTime(text);
                Tick?.Invoke();
            }

            if (meters != null)
            {
                levels.Push(meters.SystemPeak, meters.MicrophonePeak,
                            systemState == SourceState.Live, micState == SourceState.Live);
                bar?.SetLevels(levels.MicLevels, levels.SystemLevels);
            }

            // Every 5 seconds: stop and keep the recording before the disk fills up.
            if (++ticks % 100 == 0)
            {
                var free = Recordings.FreeSpace(Settings.EffectiveSaveFolder);
                if (free != null && free < Recordings.StopBelow)
                {
                    stoppedForLowDisk = true;
                    Stop();
                }
            }
        }

        // ---- Finishing ----

        void OnCompleted(string path)
        {
            session = null;
            ActiveOutputPath = null;
            TearDownRecordingUi();
            SetState(State.Idle);
            PlaySound("Speech Off.wav", wait: false);
            PreviewToast.Present(path, plan?.Screen);
            LibraryWindow.RefreshIfOpen();
            if (stoppedForLowDisk)
            {
                MessageBox.Show("Reelmark saved everything recorded so far. Free up some space before recording again.",
                    "Recording stopped: disk almost full", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }

        void OnFailed(string error)
        {
            var failedPath = ActiveOutputPath;
            session = null;
            ActiveOutputPath = null;
            TearDownRecordingUi();

            // Windows privacy settings can block the microphone for desktop apps, which stops the whole
            // recording. If that happens right at the start, try again without it.
            bool early = (DateTime.Now - startedAt).TotalSeconds < 5;
            if (early && micState != SourceState.Off && !retriedWithoutMic && plan != null)
            {
                retriedWithoutMic = true;
                TryDelete(failedPath);
                App.ShowTrayTip("Recording without the microphone",
                    "Windows didn't let Reelmark use the microphone. Check Settings → Privacy & security → Microphone.");
                _ = StartAsync(plan, countdown: false);
                return;
            }

            SetState(State.Idle);
            ShowError("The recording stopped because of an error.", Explain(error));
            LibraryWindow.RefreshIfOpen();
        }

        void OnDiscarded()
        {
            session = null;
            ActiveOutputPath = null;
            TearDownRecordingUi();
            SetState(State.Idle);
            LibraryWindow.RefreshIfOpen();
        }

        void TearDownRecordingUi()
        {
            timer?.Stop();
            timer = null;
            bar?.Close();
            bar = null;
            border?.Hide();
            border = null;
            meters?.Dispose();
            meters = null;
        }

        void SetState(State newState)
        {
            state = newState;
            StateChanged?.Invoke();
        }

        // ---- Helpers ----

        static Forms.Screen ScreenUnderMouse()
        {
            Native.GetCursorPos(out var cursor);
            return Forms.Screen.FromPoint(new System.Drawing.Point(cursor.X, cursor.Y));
        }

        static Int32Rect ToRect(System.Drawing.Rectangle r) => new Int32Rect(r.X, r.Y, r.Width, r.Height);

        static void PlaySound(string file, bool wait)
        {
            if (!Settings.PlaySounds) return;
            try
            {
                var path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media", file);
                if (!File.Exists(path)) return;
                var player = new SoundPlayer(path);
                if (wait) player.PlaySync();
                else player.Play();
            }
            catch
            {
                // No sound device: carry on silently.
            }
        }

        static void TryDelete(string path)
        {
            try { if (path != null && File.Exists(path)) File.Delete(path); } catch { }
        }

        static string Explain(string error)
        {
            var hint = "If this keeps happening, update your graphics driver and make sure Windows is up to date. " +
                       "Windows N editions also need the Media Feature Pack.";
            return string.IsNullOrWhiteSpace(error) ? hint : error.Trim() + "\n\n" + hint;
        }

        static void ShowError(string title, string message) =>
            MessageBox.Show(message, title, MessageBoxButton.OK, MessageBoxImage.Warning);
    }
}
