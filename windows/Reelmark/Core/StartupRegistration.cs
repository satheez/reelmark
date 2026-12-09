using System.Diagnostics;
using Microsoft.Win32;

namespace Reelmark.Core
{
    /// <summary>"Launch at login": an entry under HKCU\...\Run, so no admin rights are needed.</summary>
    static class StartupRegistration
    {
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string ValueName = "Reelmark";

        public static void Apply(bool enabled)
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true)
                                 ?? Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (enabled)
                    {
                        var exe = Process.GetCurrentProcess().MainModule.FileName;
                        key.SetValue(ValueName, $"\"{exe}\" --background");
                    }
                    else if (key.GetValue(ValueName) != null)
                    {
                        key.DeleteValue(ValueName, throwOnMissingValue: false);
                    }
                }
            }
            catch
            {
                // Group policy can block this; the setting simply has no effect then.
            }
        }
    }
}
