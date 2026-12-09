using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using ScreenRecorderLib;

namespace Reelmark.UI
{
    /// <summary>Lists open windows to record one of them. Returns its handle, or zero if cancelled.</summary>
    public partial class WindowPickerWindow : Window
    {
        public sealed class Entry
        {
            public IntPtr Handle { get; set; }
            public string Title { get; set; }
            public string App { get; set; }
            public BitmapSource Icon { get; set; }
        }

        readonly List<Entry> all;
        public IntPtr SelectedWindow { get; private set; }

        public WindowPickerWindow()
        {
            InitializeComponent();
            all = LoadWindows();
            WindowList.ItemsSource = all;
            Loaded += (s, e) => SearchBox.Focus();
        }

        /// <summary>Shows the picker and returns the chosen window, or zero.</summary>
        public static IntPtr Pick()
        {
            var picker = new WindowPickerWindow();
            return picker.ShowDialog() == true ? picker.SelectedWindow : IntPtr.Zero;
        }

        static List<Entry> LoadWindows()
        {
            int ownProcess = Process.GetCurrentProcess().Id;
            var entries = new List<Entry>();
            foreach (var window in Recorder.GetWindows())
            {
                try
                {
                    if (!window.IsValidWindow() || window.IsMinmimized()) continue;
                    if (string.IsNullOrWhiteSpace(window.Title) || window.Pid == ownProcess) continue;
                    var entry = new Entry { Handle = window.Handle, Title = window.Title.Trim(), App = "" };
                    if (window.Pid is int pid)
                    {
                        try
                        {
                            var process = Process.GetProcessById(pid);
                            entry.App = process.ProcessName;
                            entry.Icon = IconFor(process);
                        }
                        catch
                        {
                            // Elevated or protected processes don't reveal their details; the title is enough.
                        }
                    }
                    entries.Add(entry);
                }
                catch
                {
                    // A window that closed while listing.
                }
            }
            return entries;
        }

        static BitmapSource IconFor(Process process)
        {
            try
            {
                var file = process.MainModule?.FileName;
                if (file == null) return null;
                using (var icon = System.Drawing.Icon.ExtractAssociatedIcon(file))
                {
                    if (icon == null) return null;
                    var image = Imaging.CreateBitmapSourceFromHIcon(icon.Handle, Int32Rect.Empty,
                        BitmapSizeOptions.FromEmptyOptions());
                    image.Freeze();
                    return image;
                }
            }
            catch
            {
                return null;
            }
        }

        void OnSearch(object sender, TextChangedEventArgs e)
        {
            var query = SearchBox.Text.Trim();
            WindowList.ItemsSource = query.Length == 0
                ? all
                : all.Where(w => w.Title.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0 ||
                                 w.App.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
        }

        void OnSelectionChanged(object sender, SelectionChangedEventArgs e) => RecordButton.IsEnabled = WindowList.SelectedItem != null;

        void OnDoubleClick(object sender, MouseButtonEventArgs e)
        {
            if (WindowList.SelectedItem != null) OnRecord(sender, e);
        }

        void OnRecord(object sender, RoutedEventArgs e)
        {
            if (WindowList.SelectedItem is Entry entry)
            {
                SelectedWindow = entry.Handle;
                DialogResult = true;
            }
        }

        void OnCancel(object sender, RoutedEventArgs e) => DialogResult = false;
    }
}
