using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Reelmark.Core;
using Forms = System.Windows.Forms;

namespace Reelmark.UI
{
    /// <summary>The chosen area: a display and a rectangle in pixels relative to its top-left.</summary>
    public sealed class AreaSelection
    {
        public Forms.Screen Screen { get; set; }
        public Int32Rect PixelArea { get; set; }
    }

    /// <summary>Shows a selection overlay on every display and returns the area drawn, or null if cancelled.</summary>
    public sealed class AreaSelector
    {
        readonly List<AreaSelectorWindow> windows = new List<AreaSelectorWindow>();
        readonly TaskCompletionSource<AreaSelection> result = new TaskCompletionSource<AreaSelection>();

        public static Task<AreaSelection> Select(AppSettings settings)
        {
            var selector = new AreaSelector();
            selector.Open(settings);
            return selector.result.Task;
        }

        void Open(AppSettings settings)
        {
            Native.GetCursorPos(out var cursor);
            AreaSelectorWindow underMouse = null;
            foreach (var screen in Forms.Screen.AllScreens)
            {
                Int32Rect? remembered = null;
                if (settings.RememberArea && settings.LastAreaDisplay == screen.DeviceName &&
                    TryParseArea(settings.LastArea, out var area) &&
                    area.X + area.Width <= screen.Bounds.Width && area.Y + area.Height <= screen.Bounds.Height)
                {
                    remembered = area;
                }

                var window = new AreaSelectorWindow(screen, this, remembered);
                // Cover the whole display, taskbar included, in real pixels. MoveTo also handles displays
                // with a different scale from the main one.
                var b = screen.Bounds;
                Native.MoveTo(window, b.X, b.Y, b.Width, b.Height);
                window.Show();
                Native.MoveTo(window, b.X, b.Y, b.Width, b.Height);
                windows.Add(window);
                if (screen.Bounds.Contains(cursor.X, cursor.Y)) underMouse = window;
            }
            (underMouse ?? windows.FirstOrDefault())?.Activate();
        }

        internal void ClearOthers(AreaSelectorWindow keep)
        {
            foreach (var window in windows) if (window != keep) window.ClearSelection();
        }

        internal void Confirm(AreaSelectorWindow window)
        {
            var area = window.PixelArea;
            if (area == null) return;
            Finish(new AreaSelection { Screen = window.Screen, PixelArea = area.Value });
        }

        internal void Cancel() => Finish(null);

        void Finish(AreaSelection selection)
        {
            if (result.Task.IsCompleted) return;
            foreach (var window in windows.ToList()) window.Close();
            windows.Clear();
            result.SetResult(selection);
        }

        public static string FormatArea(Int32Rect r) => $"{r.X},{r.Y},{r.Width},{r.Height}";

        public static bool TryParseArea(string text, out Int32Rect area)
        {
            area = Int32Rect.Empty;
            var parts = (text ?? "").Split(',');
            if (parts.Length != 4) return false;
            if (!int.TryParse(parts[0], out var x) || !int.TryParse(parts[1], out var y) ||
                !int.TryParse(parts[2], out var w) || !int.TryParse(parts[3], out var h)) return false;
            if (w < 16 || h < 16 || x < 0 || y < 0) return false;
            area = new Int32Rect(x, y, w, h);
            return true;
        }
    }

    /// <summary>Overlay on one display: drag to select, drag inside to move, drag edges or handles to resize.</summary>
    public partial class AreaSelectorWindow : Window
    {
        [Flags]
        enum Edges { None = 0, Left = 1, Right = 2, Top = 4, Bottom = 8 }
        enum DragMode { None, Create, Move, Resize }

        const double MinSize = 16;
        const double HandleReach = 8;

        readonly AreaSelector owner;
        readonly Int32Rect? remembered;
        Rect? selection;
        DragMode drag;
        Point start;
        Rect original;
        Edges edges;
        /// <summary>Pixels per WPF unit on this display.</summary>
        double scale = 1;

        public Forms.Screen Screen { get; }

        internal AreaSelectorWindow(Forms.Screen screen, AreaSelector owner, Int32Rect? remembered)
        {
            InitializeComponent();
            Screen = screen;
            this.owner = owner;
            this.remembered = remembered;

            SizeChanged += (s, e) => OnResized();
            MouseLeftButtonDown += OnMouseDown;
            MouseMove += OnMouseMove;
            MouseLeftButtonUp += OnMouseUp;
            KeyDown += OnKeyDown;
            SourceInitialized += (s, e) => Native.ExcludeFromCapture(this);
        }

        /// <summary>The selection in pixels relative to the display, with even sizes (video encoders need them).</summary>
        public Int32Rect? PixelArea
        {
            get
            {
                if (selection is not Rect r) return null;
                int x = (int)Math.Round(r.X * scale), y = (int)Math.Round(r.Y * scale);
                int w = (int)Math.Round(r.Width * scale) & ~1, h = (int)Math.Round(r.Height * scale) & ~1;
                w = Math.Max(2, Math.Min(w, Screen.Bounds.Width - x));
                h = Math.Max(2, Math.Min(h, Screen.Bounds.Height - y));
                return new Int32Rect(x, y, w & ~1, h & ~1);
            }
        }

        public void ClearSelection()
        {
            selection = null;
            drag = DragMode.None;
            Refresh();
        }

        void OnResized()
        {
            if (ActualWidth <= 0) return;
            scale = Screen.Bounds.Width / ActualWidth;
            Root.Width = ActualWidth;
            Root.Height = ActualHeight;
            if (selection == null && remembered is Int32Rect r)
                selection = new Rect(r.X / scale, r.Y / scale, r.Width / scale, r.Height / scale);
            Refresh();
        }

        // ---- Mouse ----

        void OnMouseDown(object sender, MouseButtonEventArgs e)
        {
            if (Toolbar.IsMouseOver) return;
            Activate();
            var p = Clamp(e.GetPosition(Root));

            if (selection is Rect sel)
            {
                var hit = EdgesAt(p, sel);
                if (hit != Edges.None)
                {
                    drag = DragMode.Resize;
                    edges = hit;
                    original = sel;
                }
                else if (sel.Contains(p))
                {
                    if (e.ClickCount == 2) { owner.Confirm(this); return; }
                    drag = DragMode.Move;
                    start = p;
                    original = sel;
                }
                else
                {
                    BeginCreate(p);
                }
            }
            else
            {
                BeginCreate(p);
            }
            CaptureMouse();
            Refresh();
        }

        void BeginCreate(Point p)
        {
            owner.ClearOthers(this);
            selection = null;
            drag = DragMode.Create;
            start = p;
        }

        void OnMouseMove(object sender, MouseEventArgs e)
        {
            var p = Clamp(e.GetPosition(Root));
            switch (drag)
            {
                case DragMode.None:
                    if (!Toolbar.IsMouseOver) Cursor = CursorAt(p);
                    return;
                case DragMode.Create:
                    selection = new Rect(start, p);
                    break;
                case DragMode.Move:
                    var moved = original;
                    moved.X = Math.Min(Math.Max(original.X + p.X - start.X, 0), Root.ActualWidth - original.Width);
                    moved.Y = Math.Min(Math.Max(original.Y + p.Y - start.Y, 0), Root.ActualHeight - original.Height);
                    selection = moved;
                    break;
                case DragMode.Resize:
                    double left = original.Left, right = original.Right, top = original.Top, bottom = original.Bottom;
                    if (edges.HasFlag(Edges.Left)) left = Math.Min(p.X, right - MinSize);
                    if (edges.HasFlag(Edges.Right)) right = Math.Max(p.X, left + MinSize);
                    if (edges.HasFlag(Edges.Top)) top = Math.Min(p.Y, bottom - MinSize);
                    if (edges.HasFlag(Edges.Bottom)) bottom = Math.Max(p.Y, top + MinSize);
                    selection = new Rect(new Point(left, top), new Point(right, bottom));
                    break;
            }
            Refresh();
        }

        void OnMouseUp(object sender, MouseButtonEventArgs e)
        {
            if (drag == DragMode.None) return;
            ReleaseMouseCapture();
            if (drag == DragMode.Create && selection is Rect sel && (sel.Width < MinSize || sel.Height < MinSize))
                selection = null;
            drag = DragMode.None;
            Refresh();
        }

        Point Clamp(Point p) =>
            new Point(Math.Min(Math.Max(p.X, 0), Root.ActualWidth), Math.Min(Math.Max(p.Y, 0), Root.ActualHeight));

        static Edges EdgesAt(Point p, Rect r)
        {
            bool nearX = p.X >= r.Left - HandleReach && p.X <= r.Right + HandleReach;
            bool nearY = p.Y >= r.Top - HandleReach && p.Y <= r.Bottom + HandleReach;
            if (!nearX || !nearY) return Edges.None;
            var hit = Edges.None;
            if (Math.Abs(p.X - r.Left) <= HandleReach) hit |= Edges.Left;
            else if (Math.Abs(p.X - r.Right) <= HandleReach) hit |= Edges.Right;
            if (Math.Abs(p.Y - r.Top) <= HandleReach) hit |= Edges.Top;
            else if (Math.Abs(p.Y - r.Bottom) <= HandleReach) hit |= Edges.Bottom;
            return hit;
        }

        Cursor CursorAt(Point p)
        {
            if (selection is not Rect sel) return Cursors.Cross;
            var hit = EdgesAt(p, sel);
            if (hit == (Edges.Left | Edges.Top) || hit == (Edges.Right | Edges.Bottom)) return Cursors.SizeNWSE;
            if (hit == (Edges.Right | Edges.Top) || hit == (Edges.Left | Edges.Bottom)) return Cursors.SizeNESW;
            if (hit == Edges.Left || hit == Edges.Right) return Cursors.SizeWE;
            if (hit == Edges.Top || hit == Edges.Bottom) return Cursors.SizeNS;
            return sel.Contains(p) ? Cursors.SizeAll : Cursors.Cross;
        }

        // ---- Keyboard and toolbar ----

        void OnKeyDown(object sender, KeyEventArgs e)
        {
            double step = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? 10 : 1;
            switch (e.Key)
            {
                case Key.Escape: owner.Cancel(); break;
                case Key.Enter: if (selection != null) owner.Confirm(this); break;
                case Key.Left: Nudge(-step, 0); break;
                case Key.Right: Nudge(step, 0); break;
                case Key.Up: Nudge(0, -step); break;
                case Key.Down: Nudge(0, step); break;
                default: return;
            }
            e.Handled = true;
        }

        void Nudge(double dx, double dy)
        {
            if (selection is not Rect r) return;
            r.X = Math.Min(Math.Max(r.X + dx, 0), Root.ActualWidth - r.Width);
            r.Y = Math.Min(Math.Max(r.Y + dy, 0), Root.ActualHeight - r.Height);
            selection = r;
            Refresh();
        }

        void OnCancel(object sender, RoutedEventArgs e) => owner.Cancel();
        void OnRecord(object sender, RoutedEventArgs e) => owner.Confirm(this);

        // ---- Drawing ----

        void Refresh()
        {
            double width = Root.ActualWidth, height = Root.ActualHeight;
            if (width <= 0 || height <= 0) return;
            Geometry whole = new RectangleGeometry(new Rect(0, 0, width, height));
            Handles.Children.Clear();

            if (selection is Rect sel)
            {
                Shade.Data = new CombinedGeometry(GeometryCombineMode.Exclude, whole, new RectangleGeometry(sel));
                Frame.Visibility = Visibility.Visible;
                Canvas.SetLeft(Frame, sel.X);
                Canvas.SetTop(Frame, sel.Y);
                Frame.Width = sel.Width;
                Frame.Height = sel.Height;

                foreach (var point in HandlePoints(sel)) Handles.Children.Add(MakeHandle(point));

                var pixels = PixelArea.Value;
                SizeText.Text = $"{pixels.Width} × {pixels.Height}";
                SizeLabel.Visibility = Visibility.Visible;
                SizeLabel.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                var labelHeight = SizeLabel.DesiredSize.Height;
                Canvas.SetLeft(SizeLabel, Math.Min(sel.X, width - SizeLabel.DesiredSize.Width - 4));
                Canvas.SetTop(SizeLabel, sel.Y - labelHeight - 8 >= 0 ? sel.Y - labelHeight - 8 : sel.Y + 8);

                Hint.Visibility = Visibility.Collapsed;
                if (drag == DragMode.None)
                {
                    Toolbar.Visibility = Visibility.Visible;
                    Toolbar.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                    var size = Toolbar.DesiredSize;
                    double x = Math.Min(Math.Max(sel.X + (sel.Width - size.Width) / 2, 8), width - size.Width - 8);
                    double y = sel.Bottom + 12;
                    if (y + size.Height > height - 8) y = sel.Y - size.Height - 12;            // no room below
                    if (y < 8) y = sel.Bottom - size.Height - 12;                              // no room above either
                    Canvas.SetLeft(Toolbar, x);
                    Canvas.SetTop(Toolbar, y);
                }
                else
                {
                    Toolbar.Visibility = Visibility.Collapsed;
                }
            }
            else
            {
                Shade.Data = whole;
                Frame.Visibility = Visibility.Collapsed;
                SizeLabel.Visibility = Visibility.Collapsed;
                Toolbar.Visibility = Visibility.Collapsed;
                Hint.Visibility = drag == DragMode.None ? Visibility.Visible : Visibility.Collapsed;
                Hint.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                Canvas.SetLeft(Hint, (width - Hint.DesiredSize.Width) / 2);
                Canvas.SetTop(Hint, (height - Hint.DesiredSize.Height) / 2);
            }
        }

        static IEnumerable<Point> HandlePoints(Rect r)
        {
            yield return r.TopLeft;
            yield return new Point(r.X + r.Width / 2, r.Top);
            yield return r.TopRight;
            yield return new Point(r.Right, r.Y + r.Height / 2);
            yield return r.BottomRight;
            yield return new Point(r.X + r.Width / 2, r.Bottom);
            yield return r.BottomLeft;
            yield return new Point(r.Left, r.Y + r.Height / 2);
        }

        static UIElement MakeHandle(Point center)
        {
            const double size = 8;
            var handle = new Rectangle
            {
                Width = size,
                Height = size,
                Fill = Brushes.White,
                Stroke = new SolidColorBrush(Color.FromArgb(0x80, 0, 0, 0)),
                StrokeThickness = 1,
                RadiusX = 2,
                RadiusY = 2,
            };
            Canvas.SetLeft(handle, center.X - size / 2);
            Canvas.SetTop(handle, center.Y - size / 2);
            return handle;
        }
    }
}
