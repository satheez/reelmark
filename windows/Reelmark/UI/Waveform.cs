using System.Windows;
using System.Windows.Media;

namespace Reelmark.UI
{
    /// <summary>Scrolling bar waveform: newest level on the right, older bars fade to the left. Same look as the Mac.</summary>
    public sealed class Waveform : FrameworkElement
    {
        float[] levels = new float[Core.MeterModel.BarCount];

        /// <summary>Levels 0–1, oldest first. Copied, so the caller can keep reusing its array.</summary>
        public void SetLevels(float[] values)
        {
            if (levels.Length != values.Length) levels = new float[values.Length];
            values.CopyTo(levels, 0);
            InvalidateVisual();
        }

        protected override void OnRender(DrawingContext dc)
        {
            int count = levels.Length;
            if (count == 0 || ActualWidth <= 0 || ActualHeight <= 0) return;
            const double spacing = 1.5;
            double barWidth = (ActualWidth - spacing * (count - 1)) / count;
            for (int i = 0; i < count; i++)
            {
                double level = levels[i];
                double height = System.Math.Max(barWidth, level * ActualHeight);
                var rect = new Rect(i * (barWidth + spacing), (ActualHeight - height) / 2, barWidth, height);
                double age = 0.35 + 0.65 * (i + 1) / count;
                double strength = 0.4 + 0.6 * level;
                var brush = new SolidColorBrush(Color.FromArgb((byte)(255 * age * strength), 255, 255, 255));
                brush.Freeze();
                dc.DrawRoundedRectangle(brush, null, rect, barWidth / 2, barWidth / 2);
            }
        }
    }
}
