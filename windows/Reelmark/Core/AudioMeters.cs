using System;
using NAudio.CoreAudioApi;

namespace Reelmark.Core
{
    /// <summary>
    /// Reads the live peak level of the speakers (what the system audio track records) and of the
    /// microphone, from the same meters the Windows volume mixer uses.
    /// </summary>
    sealed class AudioMeters : IDisposable
    {
        readonly MMDeviceEnumerator enumerator;
        MMDevice output;
        MMDevice microphone;

        public AudioMeters(string microphoneId)
        {
            try
            {
                enumerator = new MMDeviceEnumerator();
                output = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            }
            catch
            {
                output = null; // no speakers or headphones
            }
            try
            {
                microphone = !string.IsNullOrEmpty(microphoneId)
                    ? enumerator?.GetDevice(microphoneId)
                    : enumerator?.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console);
            }
            catch
            {
                microphone = null; // no microphone
            }
        }

        /// <summary>Peak levels since the last read, 0–1.</summary>
        public float SystemPeak => Read(output);
        public float MicrophonePeak => Read(microphone);

        static float Read(MMDevice device)
        {
            try { return device?.AudioMeterInformation.MasterPeakValue ?? 0f; }
            catch { return 0f; } // device unplugged mid-recording
        }

        public void Dispose()
        {
            output?.Dispose();
            microphone?.Dispose();
            enumerator?.Dispose();
            output = null;
            microphone = null;
        }
    }

    /// <summary>
    /// Recent levels for the recording bar's waves, updated about 20 times a second.
    ///
    /// The system-audio wave shows the sound as it is. The microphone wave follows your voice: it ignores
    /// steady background sound (a fan, the room, music from the speakers, which the mic does hear) by tracking
    /// that background and only showing what rises clearly above it. Same behaviour as the Mac app.
    /// </summary>
    sealed class MeterModel
    {
        public const int BarCount = 14;
        public const float Silence = -120f;

        public readonly float[] MicLevels = new float[BarCount];
        public readonly float[] SystemLevels = new float[BarCount];

        float micSmoothed, systemSmoothed;
        float micBackground = -70f;

        public void Reset()
        {
            Array.Clear(MicLevels, 0, BarCount);
            Array.Clear(SystemLevels, 0, BarCount);
            micSmoothed = systemSmoothed = 0;
            micBackground = -70f;
        }

        public void ClearMic()
        {
            Array.Clear(MicLevels, 0, BarCount);
            micSmoothed = 0;
        }

        public void ClearSystem()
        {
            Array.Clear(SystemLevels, 0, BarCount);
            systemSmoothed = 0;
        }

        public static float ToDecibels(float peak) =>
            peak <= 0f ? Silence : Math.Max(20f * (float)Math.Log10(peak), Silence);

        /// <summary>Peaks are 0–1. A muted source is left flat.</summary>
        public void Push(float systemPeak, float micPeak, bool systemLive, bool micLive)
        {
            // Peak meters read a few dB hotter than the RMS levels the Mac uses, so the ranges sit higher.
            float systemLevel = Normalize(ToDecibels(systemPeak), -45f, -4f);

            float micDb = ToDecibels(micPeak);
            if (micLive) TrackMicBackground(micDb);
            float gate = Math.Max(micBackground + 9f, -45f); // a voice must be clearly louder than the background
            float micLevel = Normalize(micDb, gate, Math.Max(gate + 26f, -4f));

            // Rise at once, fall quickly, so the wave stops soon after the sound does.
            micSmoothed = Math.Max(micLevel, micSmoothed * 0.55f);
            systemSmoothed = Math.Max(systemLevel, systemSmoothed * 0.55f);
            if (micLive) Shift(MicLevels, micSmoothed);
            if (systemLive) Shift(SystemLevels, systemSmoothed);
        }

        /// <summary>
        /// Follows the mic level down quickly and up slowly. Speech comes and goes with short pauses, so the
        /// estimate stays under it; steady sound doesn't pause, so the estimate climbs to meet it.
        /// </summary>
        void TrackMicBackground(float db)
        {
            if (db <= Silence) return;
            if (db < micBackground) micBackground += (db - micBackground) * 0.25f;
            else micBackground += Math.Max((db - micBackground) * 0.03f, 0.05f);
        }

        static float Normalize(float db, float floor, float ceiling)
        {
            float value = (db - floor) / (ceiling - floor);
            return value < 0f ? 0f : value > 1f ? 1f : value;
        }

        static void Shift(float[] levels, float newest)
        {
            Array.Copy(levels, 1, levels, 0, levels.Length - 1);
            levels[levels.Length - 1] = newest;
        }
    }
}
