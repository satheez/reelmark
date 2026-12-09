using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using Reelmark.Core;

namespace Reelmark.UI
{
    /// <summary>Every recording in the save folder, grouped by day, with thumbnails and search.</summary>
    public partial class LibraryWindow : Window
    {
        internal sealed class DayGroup
        {
            public string Title { get; set; }
            public List<RecordingItem> Items { get; set; }
        }

        static LibraryWindow current;

        readonly DispatcherTimer reloadDelay = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        List<RecordingItem> items = new List<RecordingItem>();
        FileSystemWatcher watcher;
        string folder;
        RecordingItem anchor;
        Point pressedAt;
        readonly bool demo;

        LibraryWindow(List<RecordingItem> demoItems = null)
        {
            InitializeComponent();
            demo = demoItems != null;
            reloadDelay.Tick += (s, e) => { reloadDelay.Stop(); Reload(); };
            KeyDown += OnKey;
            Closed += (s, e) => { watcher?.Dispose(); if (current == this) current = null; };
            if (demo)
            {
                items = demoItems;
                folder = AppSettings.Current.EffectiveSaveFolder;
                ShowItems(items);
            }
            else
            {
                Reload();
            }
        }

        /// <summary>Opens the window, or brings it to the front.</summary>
        public static void Open()
        {
            if (current == null)
            {
                current = new LibraryWindow();
                current.Show();
            }
            else
            {
                current.Reload();
                if (current.WindowState == WindowState.Minimized) current.WindowState = WindowState.Normal;
            }
            current.Activate();
        }

        /// <summary>Refreshes the open window, e.g. after a recording is saved.</summary>
        public static void RefreshIfOpen() => current?.ScheduleReload();

        /// <summary>For screenshots: a window filled with sample recordings.</summary>
        internal static LibraryWindow CreateDemo(List<RecordingItem> samples) => new LibraryWindow(samples);

        void ScheduleReload()
        {
            reloadDelay.Stop();
            reloadDelay.Start();
        }

        void Reload()
        {
            if (demo) return;
            var settings = AppSettings.Current;
            if (folder != settings.EffectiveSaveFolder) Watch(settings.EffectiveSaveFolder);
            var selected = new HashSet<string>(items.Where(i => i.IsSelected).Select(i => i.Path), StringComparer.OrdinalIgnoreCase);
            items = RecordingItem.Scan(folder, RecorderController.Current?.ActiveOutputPath);
            foreach (var item in items)
            {
                item.IsSelected = selected.Contains(item.Path);
                Thumbnails.Request(item, Dispatcher);
            }
            ShowItems(items);
        }

        /// <summary>Watches the folder, so files added, renamed or deleted in Explorer show up here.</summary>
        void Watch(string path)
        {
            folder = path;
            watcher?.Dispose();
            watcher = null;
            try
            {
                Directory.CreateDirectory(path);
                watcher = new FileSystemWatcher(path) { IncludeSubdirectories = false, EnableRaisingEvents = true };
                FileSystemEventHandler changed = (s, e) =>
                {
                    // The recording in progress changes all the time and isn't listed until it's finished.
                    if (string.Equals(e.FullPath, RecorderController.Current?.ActiveOutputPath, StringComparison.OrdinalIgnoreCase)) return;
                    Dispatcher.BeginInvoke(new Action(ScheduleReload));
                };
                watcher.Created += changed;
                watcher.Deleted += changed;
                watcher.Changed += changed;
                watcher.Renamed += (s, e) => Dispatcher.BeginInvoke(new Action(ScheduleReload));
            }
            catch
            {
                // The folder may be on a disconnected drive; the list just won't update by itself.
            }
        }

        void ShowItems(List<RecordingItem> all)
        {
            var query = SearchBox.Text.Trim();
            var visible = query.Length == 0
                ? all
                : all.Where(i => i.Name.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0).ToList();

            Groups.ItemsSource = visible
                .GroupBy(i => i.Created.Date)
                .OrderByDescending(g => g.Key)
                .Select(g => new DayGroup { Title = DayTitle(g.Key), Items = g.ToList() })
                .ToList();

            var location = ShortPath(folder);
            if (all.Count == 0)
            {
                SummaryText.Text = location;
                EmptyText.Text = $"Recordings you make are saved to {location} and appear here.";
            }
            else
            {
                var count = all.Count == 1 ? "1 recording" : $"{all.Count} recordings";
                SummaryText.Text = $"{count} · {Recordings.FormatSize(all.Sum(i => i.Bytes))} · {location}";
            }
            EmptyState.Visibility = all.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            NoResults.Visibility = all.Count > 0 && visible.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            SearchPlaceholder.Visibility = query.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        }

        static string DayTitle(DateTime day)
        {
            var today = DateTime.Today;
            if (day == today) return "Today";
            if (day == today.AddDays(-1)) return "Yesterday";
            return day.Year == today.Year
                ? day.ToString("dddd, d MMMM", CultureInfo.CurrentCulture)
                : day.ToString("d MMMM yyyy", CultureInfo.CurrentCulture);
        }

        /// <summary>"Videos\Reelmark" for folders in the user's own folder; the full path otherwise.</summary>
        static string ShortPath(string path)
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile).TrimEnd('\\') + "\\";
            return path != null && path.StartsWith(home, StringComparison.OrdinalIgnoreCase)
                ? path.Substring(home.Length)
                : path ?? "";
        }

        void OnSearch(object sender, System.Windows.Controls.TextChangedEventArgs e) => ShowItems(items);

        // ---- Selection, opening and dragging ----

        List<RecordingItem> Selected => items.Where(i => i.IsSelected).ToList();

        static RecordingItem ItemOf(object sender) => (sender as FrameworkElement)?.DataContext as RecordingItem;

        void OnCardDown(object sender, MouseButtonEventArgs e)
        {
            var item = ItemOf(sender);
            if (item == null) return;
            if (e.ClickCount == 2)
            {
                Recordings.Open(item.Path);
                return;
            }
            pressedAt = e.GetPosition(this);
            var mods = Keyboard.Modifiers;
            if (mods.HasFlag(ModifierKeys.Control))
            {
                item.IsSelected = !item.IsSelected;
                anchor = item;
            }
            else if (mods.HasFlag(ModifierKeys.Shift) && anchor != null)
            {
                var visible = VisibleItems();
                int a = visible.IndexOf(anchor), b = visible.IndexOf(item);
                if (a >= 0 && b >= 0)
                    for (int i = 0; i < visible.Count; i++) visible[i].IsSelected = i >= Math.Min(a, b) && i <= Math.Max(a, b);
            }
            else if (!item.IsSelected)
            {
                foreach (var other in items) other.IsSelected = other == item;
                anchor = item;
            }
            Focus();
        }

        void OnCardMove(object sender, MouseEventArgs e)
        {
            if (e.LeftButton != MouseButtonState.Pressed) return;
            var p = e.GetPosition(this);
            if (Math.Abs(p.X - pressedAt.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(p.Y - pressedAt.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            var paths = Selected.Select(i => i.Path).ToArray();
            if (paths.Length == 0) return;
            DragDrop.DoDragDrop((DependencyObject)sender, new DataObject(DataFormats.FileDrop, paths), DragDropEffects.Copy);
        }

        List<RecordingItem> VisibleItems() =>
            ((IEnumerable<DayGroup>)Groups.ItemsSource ?? Enumerable.Empty<DayGroup>()).SelectMany(g => g.Items).ToList();

        void OnKey(object sender, KeyEventArgs e)
        {
            if (SearchBox.IsKeyboardFocusWithin) return;
            var selected = Selected;
            switch (e.Key)
            {
                case Key.Delete when selected.Count > 0:
                    Trash(selected);
                    break;
                case Key.Enter when selected.Count > 0:
                    foreach (var item in selected) Recordings.Open(item.Path);
                    break;
                case Key.F2 when selected.Count == 1:
                    Rename(selected[0]);
                    break;
                case Key.C when Keyboard.Modifiers == ModifierKeys.Control && selected.Count > 0:
                    Recordings.CopyToClipboard(selected.Select(i => i.Path));
                    break;
                case Key.A when Keyboard.Modifiers == ModifierKeys.Control:
                    foreach (var item in VisibleItems()) item.IsSelected = true;
                    break;
                default:
                    return;
            }
            e.Handled = true;
        }

        // ---- Context menu ----

        /// <summary>Acting on a selected card acts on the whole selection; otherwise just that card.</summary>
        List<RecordingItem> Targets(object sender)
        {
            var item = ItemOf(sender);
            if (item == null) return new List<RecordingItem>();
            return item.IsSelected ? Selected : new List<RecordingItem> { item };
        }

        void OnOpenItem(object sender, RoutedEventArgs e)
        {
            foreach (var item in Targets(sender)) Recordings.Open(item.Path);
        }

        void OnRenameItem(object sender, RoutedEventArgs e)
        {
            var item = ItemOf(sender);
            if (item != null) Rename(item);
        }

        void OnRevealItem(object sender, RoutedEventArgs e)
        {
            var item = ItemOf(sender);
            if (item != null) Recordings.ShowInFolder(item.Path);
        }

        void OnCopyItem(object sender, RoutedEventArgs e) => Recordings.CopyToClipboard(Targets(sender).Select(i => i.Path));

        void OnTrashItem(object sender, RoutedEventArgs e) => Trash(Targets(sender));

        void Rename(RecordingItem item)
        {
            var newName = RenameWindow.Ask(this, item.Name);
            if (newName == null) return;
            try
            {
                Recordings.Rename(item.Path, newName);
                Reload();
            }
            catch (Exception error)
            {
                MessageBox.Show(this, error.Message, "Couldn't rename", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }

        void Trash(List<RecordingItem> targets)
        {
            foreach (var item in targets) Recordings.MoveToRecycleBin(item.Path);
            Reload();
        }

        // ---- Header and empty state ----

        void OnOpenFolder(object sender, RoutedEventArgs e) => Recordings.OpenFolder(AppSettings.Current.EffectiveSaveFolder);
        void OnRecordFullScreen(object sender, RoutedEventArgs e) => RecorderController.Current?.RecordFullScreen();
        void OnRecordArea(object sender, RoutedEventArgs e) => RecorderController.Current?.RecordArea();
    }
}
