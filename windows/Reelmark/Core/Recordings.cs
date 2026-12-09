using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Reelmark.Core
{
    /// <summary>File names, file actions and free space for the recordings folder.</summary>
    static class Recordings
    {
        public static readonly string[] VideoExtensions = { ".mp4", ".mov" };

        /// <summary>"Reelmark 2026-12-09 at 15.04.12.mp4", or "... (2).mp4" if that exists. Same as the Mac app.</summary>
        public static string NextPath(AppSettings settings)
        {
            var folder = settings.EffectiveSaveFolder;
            Directory.CreateDirectory(folder);
            var now = DateTime.Now;
            var name = settings.FileNamePattern
                .Replace("{date}", now.ToString("yyyy-MM-dd"))
                .Replace("{time}", now.ToString("HH.mm.ss"));
            foreach (var c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '-');
            name = name.Trim();
            if (name.Length == 0 || name.StartsWith(".")) name = "Reelmark " + name;

            var path = Path.Combine(folder, name + ".mp4");
            for (int n = 2; File.Exists(path); n++) path = Path.Combine(folder, $"{name} ({n}).mp4");
            return path;
        }

        public static void Open(string path)
        {
            try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
            catch (Exception e) { MessageBox.Show(e.Message, "Reelmark", MessageBoxButton.OK, MessageBoxImage.Warning); }
        }

        public static void ShowInFolder(string path)
        {
            try { Process.Start("explorer.exe", $"/select,\"{path}\""); } catch { }
        }

        public static void OpenFolder(string folder)
        {
            try
            {
                Directory.CreateDirectory(folder);
                Process.Start(new ProcessStartInfo(folder) { UseShellExecute = true });
            }
            catch { }
        }

        /// <summary>Copies the file itself, so it can be pasted into Explorer, Slack, Teams or email.</summary>
        public static void CopyToClipboard(IEnumerable<string> paths)
        {
            var list = new StringCollection();
            foreach (var p in paths) list.Add(p);
            try { Clipboard.SetFileDropList(list); } catch { }
        }

        /// <summary>Moves to the Recycle Bin, so it can be restored.</summary>
        public static bool MoveToRecycleBin(string path)
        {
            try
            {
                Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(path,
                    Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs,
                    Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
                return true;
            }
            catch (OperationCanceledException) { return false; }
            catch (Exception e)
            {
                MessageBox.Show(e.Message, "Reelmark", MessageBoxButton.OK, MessageBoxImage.Warning);
                return false;
            }
        }

        /// <summary>Renames in place, keeping the extension. Returns the new path.</summary>
        public static string Rename(string path, string newName)
        {
            newName = (newName ?? "").Trim();
            if (newName.Length == 0 || newName.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || newName.StartsWith("."))
                throw new InvalidOperationException("Names can't be empty or contain \\ / : * ? \" < > |.");
            var target = Path.Combine(Path.GetDirectoryName(path), newName + Path.GetExtension(path));
            if (string.Equals(target, path, StringComparison.Ordinal)) return path;
            if (File.Exists(target) && !string.Equals(target, path, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException($"There's already a recording called “{newName}”.");
            File.Move(path, target);
            return target;
        }

        public static string FormatSize(long bytes)
        {
            string[] units = { "bytes", "KB", "MB", "GB", "TB" };
            double size = bytes;
            int unit = 0;
            while (size >= 1000 && unit < units.Length - 1) { size /= 1000; unit++; }
            return unit == 0 ? $"{bytes} bytes" : $"{size:0.#} {units[unit]}";
        }

        public static string FormatDuration(TimeSpan duration)
        {
            var s = (int)Math.Round(duration.TotalSeconds);
            return s >= 3600 ? $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}" : $"{s / 60}:{s % 60:00}";
        }

        // ---- Free space ----

        /// <summary>Below this a recording won't start.</summary>
        public const long RefuseBelow = 300_000_000;
        /// <summary>Below this during a recording, Reelmark stops and saves what it has.</summary>
        public const long StopBelow = 200_000_000;

        public static long? FreeSpace(string folder)
        {
            try { return new DriveInfo(Path.GetPathRoot(Path.GetFullPath(folder))).AvailableFreeSpace; }
            catch { return null; }
        }

        /// <summary>Returns true if a recording may start; warns or refuses when space is low.</summary>
        public static bool ConfirmEnoughSpace(AppSettings settings)
        {
            var free = FreeSpace(settings.EffectiveSaveFolder);
            if (free == null) return true;
            if (free < RefuseBelow)
            {
                MessageBox.Show($"Only {FormatSize(free.Value)} is free. Free up some space, or choose another folder in Settings → Output.",
                    "Not enough disk space", MessageBoxButton.OK, MessageBoxImage.Error);
                return false;
            }
            // Roughly 20 Mbit/s for a busy 4K screen at High quality: the worst case.
            const double bytesPerSecond = 20_000_000 / 8.0;
            var minutes = (int)((free.Value - StopBelow) / bytesPerSecond / 60);
            if (minutes >= 10) return true;
            var answer = MessageBox.Show(
                $"{FormatSize(free.Value)} is free, which may only last about {Math.Max(minutes, 1)} minutes. " +
                "Reelmark stops and saves the recording if space runs out.\n\nRecord anyway?",
                "Disk space is low", MessageBoxButton.YesNo, MessageBoxImage.Warning);
            return answer == MessageBoxResult.Yes;
        }
    }

    /// <summary>One video in the recordings folder, for the library and the preview card.</summary>
    sealed class RecordingItem : INotifyPropertyChanged
    {
        public RecordingItem(FileInfo file)
        {
            Path = file.FullName;
            Name = System.IO.Path.GetFileNameWithoutExtension(file.Name);
            Extension = file.Extension.TrimStart('.').ToUpperInvariant();
            Created = file.CreationTime;
            Modified = file.LastWriteTime;
            Bytes = file.Length;
        }

        /// <summary>A sample item for screenshots.</summary>
        internal RecordingItem(string name, DateTime created, long bytes, string duration, BitmapSource thumbnail)
        {
            Path = System.IO.Path.Combine(AppSettings.DefaultSaveFolder, name + ".mp4");
            Name = name;
            Extension = "MP4";
            Created = created;
            Modified = created;
            Bytes = bytes;
            this.duration = duration;
            this.thumbnail = thumbnail;
        }

        public string Path { get; }
        public string Name { get; }
        public string Extension { get; }
        public DateTime Created { get; }
        public DateTime Modified { get; }
        public long Bytes { get; }

        public string Details => $"{Created:t} · {Extension} · {Recordings.FormatSize(Bytes)}";

        BitmapSource thumbnail;
        public BitmapSource Thumbnail
        {
            get => thumbnail;
            set { thumbnail = value; Changed(nameof(Thumbnail)); }
        }

        string duration = "";
        public string Duration
        {
            get => duration;
            set { duration = value; Changed(nameof(Duration)); Changed(nameof(HasDuration)); }
        }
        public bool HasDuration => !string.IsNullOrEmpty(duration);

        bool isSelected;
        public bool IsSelected
        {
            get => isSelected;
            set { isSelected = value; Changed(nameof(IsSelected)); }
        }

        public event PropertyChangedEventHandler PropertyChanged;
        void Changed(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

        /// <summary>Every video in a folder, newest first. The recording in progress is left out.</summary>
        public static List<RecordingItem> Scan(string folder, string excludePath)
        {
            try
            {
                if (!Directory.Exists(folder)) return new List<RecordingItem>();
                return new DirectoryInfo(folder).EnumerateFiles()
                    .Where(f => Recordings.VideoExtensions.Contains(f.Extension.ToLowerInvariant()))
                    .Where(f => (f.Attributes & FileAttributes.Hidden) == 0)
                    .Where(f => excludePath == null || !string.Equals(f.FullName, excludePath, StringComparison.OrdinalIgnoreCase))
                    .Select(f => new RecordingItem(f))
                    .OrderByDescending(i => i.Created)
                    .ToList();
            }
            catch
            {
                return new List<RecordingItem>();
            }
        }
    }

    /// <summary>
    /// Thumbnails and durations from Windows' own shell (the same ones Explorer shows), loaded one at a time
    /// on a background thread so the window stays responsive.
    /// </summary>
    static class Thumbnails
    {
        static readonly BlockingCollection<RecordingItem> queue = new BlockingCollection<RecordingItem>();
        static readonly ConcurrentDictionary<string, (BitmapSource image, string duration)> cache =
            new ConcurrentDictionary<string, (BitmapSource, string)>();
        static Thread worker;

        public static void Request(RecordingItem item, Dispatcher dispatcher)
        {
            var key = item.Path + "|" + item.Modified.Ticks;
            if (cache.TryGetValue(key, out var hit))
            {
                item.Thumbnail = hit.image;
                item.Duration = hit.duration;
                return;
            }
            EnsureWorker(dispatcher);
            queue.Add(item);
        }

        static void EnsureWorker(Dispatcher dispatcher)
        {
            if (worker != null) return;
            worker = new Thread(() =>
            {
                foreach (var item in queue.GetConsumingEnumerable())
                {
                    var image = Load(item.Path, 480);
                    var duration = ReadDuration(item.Path);
                    cache[item.Path + "|" + item.Modified.Ticks] = (image, duration);
                    dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() =>
                    {
                        item.Thumbnail = image;
                        item.Duration = duration;
                    }));
                }
            })
            { IsBackground = true, Name = "Reelmark thumbnails" };
            worker.SetApartmentState(ApartmentState.STA); // the shell's COM objects want STA
            worker.Start();
        }

        /// <summary>Loads a thumbnail synchronously (for the preview card).</summary>
        public static BitmapSource Load(string path, int size)
        {
            IntPtr bitmap = IntPtr.Zero;
            try
            {
                SHCreateItemFromParsingName(path, IntPtr.Zero, typeof(IShellItemImageFactory).GUID, out var factory);
                if (factory.GetImage(new SIZE { cx = size, cy = size }, SIIGBF.BiggerSizeOk | SIIGBF.ThumbnailOnly, out bitmap) != 0)
                    return null;
                var source = Imaging.CreateBitmapSourceFromHBitmap(bitmap, IntPtr.Zero, Int32Rect.Empty,
                    BitmapSizeOptions.FromEmptyOptions());
                source.Freeze();
                return source;
            }
            catch
            {
                return null;
            }
            finally
            {
                if (bitmap != IntPtr.Zero) Native.DeleteObject(bitmap);
            }
        }

        /// <summary>Video length from the file's shell properties, e.g. "1:42"; empty if unknown.</summary>
        public static string ReadDuration(string path)
        {
            try
            {
                var shellType = Type.GetTypeFromProgID("Shell.Application");
                dynamic shell = Activator.CreateInstance(shellType);
                dynamic folder = shell.NameSpace(System.IO.Path.GetDirectoryName(path));
                dynamic file = folder?.ParseName(System.IO.Path.GetFileName(path));
                object value = file?.ExtendedProperty("System.Media.Duration");
                if (value == null) return "";
                var ticks = Convert.ToUInt64(value); // 100-nanosecond units
                return ticks == 0 ? "" : Recordings.FormatDuration(TimeSpan.FromTicks((long)ticks));
            }
            catch
            {
                return "";
            }
        }

        // ---- Shell interop ----

        [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IShellItemImageFactory
        {
            [PreserveSig]
            int GetImage(SIZE size, SIIGBF flags, out IntPtr bitmap);
        }

        [StructLayout(LayoutKind.Sequential)]
        struct SIZE { public int cx, cy; }

        [Flags]
        enum SIIGBF
        {
            ResizeToFit = 0x00,
            BiggerSizeOk = 0x01,
            MemoryOnly = 0x02,
            IconOnly = 0x04,
            ThumbnailOnly = 0x08,
            InCacheOnly = 0x10,
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHCreateItemFromParsingName(
            string path, IntPtr bindContext,
            [MarshalAs(UnmanagedType.LPStruct)] Guid riid,
            [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory factory);
    }
}
