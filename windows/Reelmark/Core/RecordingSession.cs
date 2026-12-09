using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Threading;
using ScreenRecorderLib;

namespace Reelmark.Core
{
    public enum AudioKind { System, Microphone }

    /// <summary>What to record: a whole display, part of a display, or one window.</summary>
    public sealed class RecordingTarget
    {
        /// <summary>Display device name, e.g. \\.\DISPLAY1. Empty when recording a window.</summary>
        public string DisplayDevice { get; private set; } = "";
        /// <summary>Part of the display in pixels, relative to its top-left; null for the whole display.</summary>
        public Int32Rect? Area { get; private set; }
        public IntPtr Window { get; private set; }
        /// <summary>Size of what's recorded in pixels, when known (not for windows).</summary>
        public Int32Rect PixelBounds { get; private set; }

        public bool IsWindow => Window != IntPtr.Zero;

        public static RecordingTarget Display(string device, Int32Rect displayBounds) =>
            new RecordingTarget { DisplayDevice = device, PixelBounds = displayBounds };

        public static RecordingTarget Region(string device, Int32Rect area) =>
            new RecordingTarget { DisplayDevice = device, Area = area, PixelBounds = area };

        public static RecordingTarget ForWindow(IntPtr handle) => new RecordingTarget { Window = handle };
    }

    /// <summary>
    /// One recording, built on ScreenRecorderLib: Windows' own capture (Desktop Duplication or
    /// Windows.Graphics.Capture) and Media Foundation's hardware H.264/HEVC encoder, written as a
    /// fragmented MP4 so a crash still leaves a playable file.
    ///
    /// Events are raised on the UI thread.
    /// </summary>
    sealed class RecordingSession : IDisposable
    {
        readonly Dispatcher dispatcher;
        Recorder recorder;
        LoopbackAudioSource systemAudio;
        CaptureAudioSource microphone;
        bool cancelled;
        bool finished;

        public RecordingSession(Dispatcher dispatcher) { this.dispatcher = dispatcher; }

        public string OutputPath { get; private set; }
        public bool HasSystemAudio => systemAudio != null;
        public bool HasMicrophone => microphone != null;

        /// <summary>The file was written. Argument: its path.</summary>
        public event Action<string> Completed;
        /// <summary>Recording failed. Argument: the error message.</summary>
        public event Action<string> Failed;
        /// <summary>The first frames are being recorded.</summary>
        public event Action Started;
        /// <summary>Stopped with Discard; the file has been deleted.</summary>
        public event Action Discarded;

        /// <param name="includeMicrophone">Capture the mic at all, so it can be unmuted mid-recording.</param>
        public void Start(RecordingTarget target, string outputPath, AppSettings settings,
                          bool systemMuted, bool includeMicrophone, bool microphoneMuted)
        {
            OutputPath = outputPath;
            Directory.CreateDirectory(Path.GetDirectoryName(outputPath));

            var options = new RecorderOptions
            {
                SourceOptions = new SourceOptions
                {
                    RecordingSources = new List<RecordingSourceBase> { CreateSource(target, settings) },
                },
                OutputOptions = new OutputOptions
                {
                    RecorderMode = RecorderMode.Video,
                    Stretch = StretchMode.Uniform,
                    OutputFrameSize = OutputSize(target, settings.Resolution),
                },
                AudioOptions = CreateAudio(settings, systemMuted, includeMicrophone, microphoneMuted),
                VideoEncoderOptions = new VideoEncoderOptions
                {
                    Encoder = settings.Format == VideoFormat.Hevc
                        ? (IVideoEncoder)new H265VideoEncoder { BitrateMode = H265BitrateControlMode.Quality, EncoderProfile = H265Profile.Main }
                        : new H264VideoEncoder { BitrateMode = H264BitrateControlMode.Quality, EncoderProfile = H264Profile.High },
                    Framerate = settings.FrameRate,
                    Quality = settings.EncoderQuality,
                    IsFixedFramerate = false,           // only new frames when the screen changes: smaller files
                    IsHardwareEncodingEnabled = true,
                    IsFragmentedMp4Enabled = true,      // playable even if the app or PC crashes mid-recording
                    IsMp4FastStartEnabled = false,
                    IsLowLatencyEnabled = false,
                    IsThrottlingDisabled = false,
                },
                MouseOptions = new MouseOptions
                {
                    IsMousePointerEnabled = settings.ShowCursor,
                    IsMouseClicksDetected = settings.HighlightClicks,
                    MouseLeftClickDetectionColor = "#FFD60A",
                    MouseRightClickDetectionColor = "#0A84FF",
                    MouseClickDetectionRadius = 22,
                    MouseClickDetectionDuration = 150,
                    MouseClickDetectionMode = MouseDetectionMode.Hook,
                },
                OverlayOptions = new OverLayOptions { Overlays = CreateOverlays(target, settings) },
            };

            recorder = Recorder.CreateRecorder(options);
            recorder.OnRecordingComplete += (s, e) => OnUiThread(() => Finish(e.FilePath, null));
            recorder.OnRecordingFailed += (s, e) => OnUiThread(() => Finish(e.FilePath, e.Error ?? "Recording failed."));
            recorder.OnStatusChanged += (s, e) =>
            {
                if (e.Status == RecorderStatus.Recording) OnUiThread(() => Started?.Invoke());
            };
            recorder.Record(outputPath);
        }

        public void Stop() => recorder?.Stop();

        /// <summary>Stops and deletes the file once it's closed.</summary>
        public void Discard()
        {
            cancelled = true;
            recorder?.Stop();
        }

        /// <summary>A muted source is recorded as silence, so it can be unmuted any time.</summary>
        public void SetMuted(AudioKind kind, bool muted)
        {
            AudioSourceBase source = kind == AudioKind.System ? (AudioSourceBase)systemAudio : microphone;
            if (source == null || recorder == null) return;
            source.Volume = muted ? 0f : 1f;
            try { recorder.GetDynamicOptionsBuilder().SetUpdatedAudioSource(source).Apply(); }
            catch { /* the recording may be finishing */ }
        }

        // ---- Building the options ----

        static RecordingSourceBase CreateSource(RecordingTarget target, AppSettings settings)
        {
            if (target.IsWindow)
            {
                return new WindowRecordingSource(target.Window)
                {
                    IsCursorCaptureEnabled = settings.ShowCursor,
                    IsBorderRequired = false, // no yellow capture border around the window
                };
            }
            var display = new DisplayRecordingSource(target.DisplayDevice)
            {
                RecorderApi = RecorderApi.DesktopDuplication,
                IsCursorCaptureEnabled = settings.ShowCursor,
                IsBorderRequired = false,
            };
            if (target.Area is Int32Rect area)
                display.SourceRect = new ScreenRect(area.X, area.Y, area.Width, area.Height);
            return display;
        }

        /// <summary>Scales down to 1080p or 720p if chosen; native size otherwise (or when unknown).</summary>
        static ScreenSize OutputSize(RecordingTarget target, VideoResolution resolution)
        {
            int maxHeight = resolution == VideoResolution.P1080 ? 1080 : resolution == VideoResolution.P720 ? 720 : 0;
            var bounds = target.PixelBounds;
            if (maxHeight == 0 || bounds.Height <= maxHeight || bounds.Width <= 0) return null;
            double scale = (double)maxHeight / bounds.Height;
            int width = (int)Math.Round(bounds.Width * scale) & ~1; // encoders need even sizes
            return new ScreenSize(width, maxHeight);
        }

        AudioOptions CreateAudio(AppSettings settings, bool systemMuted, bool includeMicrophone, bool microphoneMuted)
        {
            var sources = new List<AudioSourceBase>();

            // System audio is always captured (when the PC has a sound output), so it can be switched on mid-recording.
            systemAudio = HasSoundOutput() ? LoopbackAudioSource.Default : null;
            if (systemAudio != null)
            {
                systemAudio.Volume = systemMuted ? 0f : 1f;
                sources.Add(systemAudio);
            }

            if (includeMicrophone)
            {
                var deviceName = settings.MicrophoneDevice;
                var exists = !string.IsNullOrEmpty(deviceName) &&
                             Recorder.GetSystemAudioCaptureDevices().Any(d => d.DeviceName == deviceName);
                microphone = exists ? new CaptureAudioSource(deviceName) : CaptureAudioSource.Default;
                if (microphone != null)
                {
                    microphone.Volume = microphoneMuted ? 0f : 1f;
                    sources.Add(microphone);
                }
            }

            return new AudioOptions
            {
                IsAudioEnabled = sources.Count > 0,
                AudioSources = sources,
                Bitrate = AudioBitrate.bitrate_192kbps,
                Channels = AudioChannels.Stereo,
            };
        }

        static bool HasSoundOutput()
        {
            try { return Recorder.GetSystemAudioLoopbackDevices().Count > 0; }
            catch { return false; }
        }

        static List<RecordingOverlayBase> CreateOverlays(RecordingTarget target, AppSettings settings)
        {
            var overlays = new List<RecordingOverlayBase>();
            // The camera goes into the video's corner. Window recordings only include that window.
            if (!settings.ShowCamera || target.IsWindow) return overlays;
            var cameras = Recorder.GetSystemVideoCaptureDevices();
            if (cameras == null || cameras.Count == 0) return overlays;

            // The chosen camera, or the first one if it's unplugged or none was chosen.
            var device = cameras.Any(c => c.DeviceName == settings.CameraDevice)
                ? settings.CameraDevice
                : cameras[0].DeviceName;
            var camera = new VideoCaptureOverlay(device);
            camera.AnchorPoint = ToAnchor(settings.CameraCorner);
            camera.Offset = new ScreenSize(24, 24);
            camera.Size = new ScreenSize(0, settings.CameraHeight); // width follows the camera's shape
            overlays.Add(camera);
            return overlays;
        }

        static Anchor ToAnchor(CameraCorner corner)
        {
            switch (corner)
            {
                case CameraCorner.BottomLeft: return Anchor.BottomLeft;
                case CameraCorner.TopRight: return Anchor.TopRight;
                case CameraCorner.TopLeft: return Anchor.TopLeft;
                default: return Anchor.BottomRight;
            }
        }

        // ---- Finishing ----

        void Finish(string path, string error)
        {
            if (finished) return;
            finished = true;
            var file = string.IsNullOrEmpty(path) ? OutputPath : path;

            if (cancelled)
            {
                TryDelete(file);
                Discarded?.Invoke();
            }
            else if (error != null)
            {
                Failed?.Invoke(error);
            }
            else
            {
                Completed?.Invoke(file);
            }
            Dispose();
        }

        static void TryDelete(string file)
        {
            try { if (File.Exists(file)) File.Delete(file); } catch { /* still open; harmless */ }
        }

        void OnUiThread(Action action) => dispatcher.BeginInvoke(DispatcherPriority.Normal, action);

        public void Dispose()
        {
            var r = recorder;
            recorder = null;
            if (r == null) return;
            // Disposing from inside the recorder's own callback can deadlock; let it unwind first.
            dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => { try { r.Dispose(); } catch { } }));
        }
    }
}
