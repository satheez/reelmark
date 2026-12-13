using System;
using NAudio.CoreAudioApi;

namespace Reelmark.Core
{
    /// <summary>
    /// Asks Windows whether there is any sound output or microphone at all, before the capture library lists them.
    /// The capture library crashes the whole app (not just an exception) when a PC has no audio devices,
    /// for example a virtual machine or a server.
    /// </summary>
    static class AudioDevices
    {
        public static bool HasOutput() => Count(DataFlow.Render) > 0;

        public static bool HasMicrophone() => Count(DataFlow.Capture) > 0;

        public static int Count(DataFlow flow)
        {
            try
            {
                using (var enumerator = new MMDeviceEnumerator())
                    return enumerator.EnumerateAudioEndPoints(flow, DeviceState.Active).Count;
            }
            catch
            {
                return 0;
            }
        }
    }
}
