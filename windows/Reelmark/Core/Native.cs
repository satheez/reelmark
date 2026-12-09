using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Reelmark.Core
{
    /// <summary>Win32 calls WPF doesn't cover.</summary>
    static class Native
    {
        // ---- Window placement and styles ----

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT { public int X, Y; }

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
        static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int index);

        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
        static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int index, IntPtr value);

        [DllImport("user32.dll")]
        public static extern bool GetCursorPos(out POINT point);

        const uint SWP_NOSIZE = 0x0001, SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010;
        const int GWL_EXSTYLE = -20;
        const long WS_EX_TOOLWINDOW = 0x00000080, WS_EX_NOACTIVATE = 0x08000000, WS_EX_TRANSPARENT = 0x00000020;

        public static IntPtr Handle(Window window) => new WindowInteropHelper(window).EnsureHandle();

        /// <summary>Moves (and optionally sizes) a window in real screen pixels.</summary>
        public static void MoveTo(Window window, int x, int y, int width = 0, int height = 0)
        {
            var flags = SWP_NOZORDER | SWP_NOACTIVATE | (width <= 0 ? SWP_NOSIZE : 0);
            var hwnd = Handle(window);
            SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, flags);
            // Moving onto a screen with a different scale makes WPF resize the window for that scale;
            // set the exact place and size once more afterwards.
            SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, flags);
        }

        public static RECT PixelBounds(Window window)
        {
            GetWindowRect(Handle(window), out var rect);
            return rect;
        }

        /// <summary>Keeps a floating window out of Alt+Tab, and stops it taking focus from the app being recorded.</summary>
        public static void MakeToolWindow(Window window, bool clickThrough = false)
        {
            var hwnd = Handle(window);
            var style = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64() | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
            if (clickThrough) style |= WS_EX_TRANSPARENT;
            SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(style));
        }

        // ---- Keeping Reelmark's own windows out of recordings ----

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint affinity);

        const uint WDA_EXCLUDEFROMCAPTURE = 0x00000011;

        /// <summary>
        /// Hides a window from screen capture (Windows 10 2004 and later); it stays visible on screen.
        /// Returns false on older Windows, where the window would show up in the video.
        /// </summary>
        public static bool ExcludeFromCapture(Window window)
        {
            try { return SetWindowDisplayAffinity(Handle(window), WDA_EXCLUDEFROMCAPTURE); }
            catch { return false; }
        }

        // ---- Rounded corners on Windows 11 ----

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        const int DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2;

        public static void RoundCorners(Window window)
        {
            try
            {
                var preference = DWMWCP_ROUND;
                DwmSetWindowAttribute(Handle(window), DWMWA_WINDOW_CORNER_PREFERENCE, ref preference, sizeof(int));
            }
            catch
            {
                // Windows 10: square corners.
            }
        }

        // ---- Monitors ----

        [DllImport("user32.dll")]
        static extern IntPtr MonitorFromPoint(POINT point, uint flags);

        [DllImport("shcore.dll")]
        static extern int GetDpiForMonitor(IntPtr monitor, int dpiType, out uint dpiX, out uint dpiY);

        /// <summary>Display scale (1.0 = 100%) of the monitor containing a screen point.</summary>
        public static double ScaleAt(int x, int y)
        {
            try
            {
                var monitor = MonitorFromPoint(new POINT { X = x, Y = y }, 2 /* MONITOR_DEFAULTTONEAREST */);
                if (GetDpiForMonitor(monitor, 0 /* MDT_EFFECTIVE_DPI */, out var dpiX, out _) == 0 && dpiX > 0)
                    return dpiX / 96.0;
            }
            catch
            {
                // Fall through to 100%.
            }
            return 1.0;
        }

        // ---- Global hotkeys ----

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint virtualKey);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        // ---- GDI ----

        [DllImport("gdi32.dll")]
        public static extern bool DeleteObject(IntPtr handle);
    }
}
