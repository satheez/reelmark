using System;
using System.IO;
using System.Xml.Serialization;

namespace Reelmark.Core
{
    public enum VideoFormat { H264, Hevc }
    public enum VideoQuality { Standard, High, Maximum }
    public enum VideoResolution { Native, P1080, P720 }
    public enum CameraCorner { BottomRight, BottomLeft, TopRight, TopLeft }
    public enum CameraSize { Small, Medium, Large }

    /// <summary>
    /// Everything the user can change, saved as XML in %APPDATA%\Reelmark\settings.xml.
    /// Defaults match the Mac app.
    /// </summary>
    public class AppSettings
    {
        // General
        public bool LaunchAtLogin { get; set; }
        public int CountdownSeconds { get; set; } = 3;
        public bool PlaySounds { get; set; } = true;

        // Capture
        public bool ShowCursor { get; set; } = true;
        public bool HighlightClicks { get; set; }
        public bool ShowBorder { get; set; } = true;
        public bool RememberArea { get; set; } = true;

        // Video
        public VideoFormat Format { get; set; } = VideoFormat.H264;
        public int FrameRate { get; set; } = 30;
        public VideoQuality Quality { get; set; } = VideoQuality.High;
        public VideoResolution Resolution { get; set; } = VideoResolution.Native;

        // Audio
        public bool RecordSystemAudio { get; set; } = true;
        public bool RecordMicrophone { get; set; }
        /// <summary>Audio endpoint ID, or empty for the system default microphone.</summary>
        public string MicrophoneDevice { get; set; } = "";

        // Camera
        public bool ShowCamera { get; set; }
        public string CameraDevice { get; set; } = "";
        public CameraCorner CameraCorner { get; set; } = CameraCorner.BottomRight;
        public CameraSize CameraSize { get; set; } = CameraSize.Medium;

        // Output
        public string SaveFolder { get; set; } = DefaultSaveFolder;
        public string FileNamePattern { get; set; } = "Reelmark {date} at {time}";

        // Remembered state
        /// <summary>Where the recording bar was last dragged to, in screen pixels.</summary>
        public int? ControlBarX { get; set; }
        public int? ControlBarY { get; set; }
        /// <summary>Last area, as "x,y,width,height" in pixels relative to its display.</summary>
        public string LastArea { get; set; } = "";
        public string LastAreaDisplay { get; set; } = "";
        public bool WelcomeShown { get; set; }

        [XmlIgnore]
        public static string DefaultSaveFolder =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "Reelmark");

        [XmlIgnore]
        public string EffectiveSaveFolder => string.IsNullOrWhiteSpace(SaveFolder) ? DefaultSaveFolder : SaveFolder;

        [XmlIgnore]
        public int CameraHeight
        {
            get
            {
                switch (CameraSize)
                {
                    case CameraSize.Small: return 180;
                    case CameraSize.Large: return 360;
                    default: return 260;
                }
            }
        }

        /// <summary>Quality for the encoder's quality-based mode (0–100).</summary>
        [XmlIgnore]
        public int EncoderQuality
        {
            get
            {
                switch (Quality)
                {
                    case VideoQuality.Standard: return 60;
                    case VideoQuality.Maximum: return 90;
                    default: return 75;
                }
            }
        }

        // ---- Loading and saving ----

        static readonly string SettingsFolder =
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Reelmark");
        static readonly string SettingsPath = Path.Combine(SettingsFolder, "settings.xml");

        static AppSettings current;
        public static AppSettings Current => current ?? (current = Load());

        static AppSettings Load()
        {
            try
            {
                if (File.Exists(SettingsPath))
                {
                    using (var stream = File.OpenRead(SettingsPath))
                    {
                        var loaded = (AppSettings)new XmlSerializer(typeof(AppSettings)).Deserialize(stream);
                        if (loaded != null)
                        {
                            loaded.Normalize();
                            return loaded;
                        }
                    }
                }
            }
            catch
            {
                // A damaged settings file shouldn't stop the app; start from the defaults.
            }
            return new AppSettings();
        }

        void Normalize()
        {
            if (CountdownSeconds != 0 && CountdownSeconds != 3 && CountdownSeconds != 5) CountdownSeconds = 3;
            if (FrameRate != 24 && FrameRate != 30 && FrameRate != 60) FrameRate = 30;
            if (string.IsNullOrWhiteSpace(FileNamePattern)) FileNamePattern = "Reelmark {date} at {time}";
            if (MicrophoneDevice == null) MicrophoneDevice = "";
            if (CameraDevice == null) CameraDevice = "";
        }

        /// <summary>Writes to a temporary file first, so a crash mid-save can't leave a half-written file.</summary>
        public void Save()
        {
            try
            {
                Directory.CreateDirectory(SettingsFolder);
                var temp = SettingsPath + ".tmp";
                using (var stream = File.Create(temp))
                {
                    new XmlSerializer(typeof(AppSettings)).Serialize(stream, this);
                }
                if (File.Exists(SettingsPath)) File.Replace(temp, SettingsPath, null);
                else File.Move(temp, SettingsPath);
            }
            catch
            {
                // Settings are a convenience; failing to save them must never interrupt a recording.
            }
        }
    }
}
