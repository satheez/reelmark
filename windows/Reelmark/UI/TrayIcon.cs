using System;
using System.Drawing;
using System.Reflection;
using System.Windows;
using Reelmark.Core;
using Forms = System.Windows.Forms;

namespace Reelmark.UI
{
    /// <summary>The system tray icon and its menu: the Windows version of the Mac menu bar item.</summary>
    sealed class TrayIcon : IDisposable
    {
        readonly Forms.NotifyIcon icon;
        readonly Icon idleIcon;
        readonly Icon recordingIcon;
        readonly RecorderController controller;

        readonly Forms.ToolStripMenuItem fullScreenItem, areaItem, windowItem, stopItem;
        readonly Forms.ToolStripMenuItem micItem, systemAudioItem, cameraItem;

        public TrayIcon(RecorderController controller)
        {
            this.controller = controller;
            idleIcon = LoadIcon("Assets/AppIcon.ico");
            recordingIcon = LoadIcon("Assets/AppIconRecording.ico");

            var menu = new Forms.ContextMenuStrip { ShowImageMargin = false, ShowCheckMargin = true };
            fullScreenItem = Item("Record Full Screen", Shortcuts.FullScreen, () => controller.RecordFullScreen());
            areaItem = Item("Record Area", Shortcuts.Area, () => controller.RecordArea());
            windowItem = Item("Record Window", Shortcuts.Window, () => controller.RecordWindow());
            stopItem = Item("Stop Recording", Shortcuts.Stop, () => controller.Stop());
            stopItem.Font = new Font(stopItem.Font, System.Drawing.FontStyle.Bold);

            micItem = Toggle("Microphone", () => AppSettings.Current.RecordMicrophone,
                             on => AppSettings.Current.RecordMicrophone = on);
            systemAudioItem = Toggle("System Audio", () => AppSettings.Current.RecordSystemAudio,
                                     on => AppSettings.Current.RecordSystemAudio = on);
            cameraItem = Toggle("Camera", () => AppSettings.Current.ShowCamera,
                                on => AppSettings.Current.ShowCamera = on);

            menu.Items.AddRange(new Forms.ToolStripItem[]
            {
                fullScreenItem, areaItem, windowItem, stopItem,
                new Forms.ToolStripSeparator(),
                micItem, systemAudioItem, cameraItem,
                new Forms.ToolStripSeparator(),
                Item("Recordings…", null, LibraryWindow.Open),
                Item("Settings…", null, () => SettingsWindow.Open()),
                new Forms.ToolStripSeparator(),
                Item("Quit Reelmark", null, () => Application.Current.Shutdown()),
            });
            menu.Opening += (s, e) => Refresh();

            icon = new Forms.NotifyIcon
            {
                Icon = idleIcon,
                Text = "Reelmark",
                ContextMenuStrip = menu,
                Visible = true,
            };
            // A left click opens the same menu as a right click.
            icon.MouseUp += (s, e) =>
            {
                if (e.Button != Forms.MouseButtons.Left) return;
                typeof(Forms.NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic)
                    ?.Invoke(icon, null);
            };

            controller.StateChanged += Refresh;
            controller.Tick += () =>
            {
                if (controller.IsRecording) icon.Text = "Reelmark · recording " + controller.ElapsedText;
            };
            Refresh();
        }

        public void ShowTip(string title, string text) => icon.ShowBalloonTip(5000, title, text, Forms.ToolTipIcon.None);

        void Refresh()
        {
            bool idle = controller.IsIdle;
            fullScreenItem.Visible = areaItem.Visible = windowItem.Visible = idle;
            stopItem.Visible = !idle;
            stopItem.Enabled = controller.IsRecording;
            micItem.Checked = AppSettings.Current.RecordMicrophone;
            systemAudioItem.Checked = AppSettings.Current.RecordSystemAudio;
            cameraItem.Checked = AppSettings.Current.ShowCamera;
            icon.Icon = controller.IsRecording ? recordingIcon : idleIcon;
            if (!controller.IsRecording) icon.Text = "Reelmark";
        }

        static Forms.ToolStripMenuItem Item(string text, string shortcut, Action action)
        {
            var item = new Forms.ToolStripMenuItem(text);
            if (shortcut != null) item.ShortcutKeyDisplayString = shortcut;
            item.Click += (s, e) => action();
            return item;
        }

        static Forms.ToolStripMenuItem Toggle(string text, Func<bool> get, Action<bool> set)
        {
            var item = new Forms.ToolStripMenuItem(text) { CheckOnClick = false };
            item.Click += (s, e) =>
            {
                set(!get());
                item.Checked = get();
                AppSettings.Current.Save();
            };
            return item;
        }

        static Icon LoadIcon(string resource)
        {
            var info = Application.GetResourceStream(new Uri("pack://application:,,,/" + resource));
            using (var stream = info.Stream) return new Icon(stream, Forms.SystemInformation.SmallIconSize);
        }

        public void Dispose()
        {
            icon.Visible = false;
            icon.Dispose();
            idleIcon.Dispose();
            recordingIcon.Dispose();
        }
    }
}
