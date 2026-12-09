using System;
using System.Collections.Generic;
using System.Windows.Interop;

namespace Reelmark.Core
{
    /// <summary>
    /// System-wide shortcuts, the Windows version of the Mac's ⌃⇧1/2/3/0:
    /// Ctrl+Shift+1 full screen, Ctrl+Shift+2 area, Ctrl+Shift+3 window, Ctrl+Shift+0 stop.
    /// </summary>
    sealed class HotkeyManager : IDisposable
    {
        public const uint Ctrl = 0x0002, Shift = 0x0004;
        const uint NoRepeat = 0x4000;
        const int WM_HOTKEY = 0x0312;

        readonly HwndSource source;
        readonly Dictionary<int, Action> actions = new Dictionary<int, Action>();
        readonly List<string> failed = new List<string>();

        public HotkeyManager()
        {
            // A message-only window that receives WM_HOTKEY.
            var parameters = new HwndSourceParameters("Reelmark hotkeys")
            {
                WindowStyle = 0,
                ParentWindow = new IntPtr(-3), // HWND_MESSAGE
            };
            source = new HwndSource(parameters);
            source.AddHook(WndProc);
        }

        /// <summary>Shortcuts another app already uses, so they can be reported.</summary>
        public IReadOnlyList<string> Failed => failed;

        public void Register(int id, uint modifiers, uint virtualKey, string label, Action action)
        {
            if (Native.RegisterHotKey(source.Handle, id, modifiers | NoRepeat, virtualKey)) actions[id] = action;
            else failed.Add(label);
        }

        IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg == WM_HOTKEY && actions.TryGetValue(wParam.ToInt32(), out var action))
            {
                handled = true;
                action();
            }
            return IntPtr.Zero;
        }

        public void Dispose()
        {
            foreach (var id in actions.Keys) Native.UnregisterHotKey(source.Handle, id);
            actions.Clear();
            source.RemoveHook(WndProc);
            source.Dispose();
        }
    }

    /// <summary>The fixed shortcuts and how they're shown.</summary>
    static class Shortcuts
    {
        public const string FullScreen = "Ctrl+Shift+1";
        public const string Area = "Ctrl+Shift+2";
        public const string Window = "Ctrl+Shift+3";
        public const string Stop = "Ctrl+Shift+0";
    }
}
