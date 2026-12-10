//==============================================================================
// File   : WaveformPanel.cs
// Desc   : Flicker-free double-buffered 4-channel oscilloscope waveform panel
//          rendered with GDI+ for ChosenAdcMonitor.
//==============================================================================
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace ChosenAdcMonitor
{
    public class WaveformPanel : Control
    {
        private static readonly Color[] ChannelColors = new Color[]
        {
            Color.FromArgb(0, 212, 255),   // CH0 (AN1): Cyan
            Color.FromArgb(74, 222, 128),  // CH1 (AN2): Lime
            Color.FromArgb(251, 191, 36),  // CH2 (AN3): Amber
            Color.FromArgb(248, 113, 113)  // CH3 (AN4): Coral
        };

        private static readonly string[] ChannelLabels = new string[]
        {
            "CH0 (AN1)", "CH1 (AN2)", "CH2 (AN3)", "CH3 (AN4)"
        };

        private int[][] _waveforms;
        private int _sampleCount;
        private bool[] _visible = new bool[] { true, true, true, true };
        private double _vref = 3.300;

        public WaveformPanel()
        {
            SetStyle(
                ControlStyles.AllPaintingInWmPaint |
                ControlStyles.UserPaint |
                ControlStyles.OptimizedDoubleBuffer |
                ControlStyles.ResizeRedraw,
                true);
            BackColor = Color.FromArgb(18, 22, 30);
        }

        public static Color GetChannelColor(int ch)
        {
            if (ch < 0 || ch >= ChannelColors.Length) return Color.White;
            return ChannelColors[ch];
        }

        public void SetChannelVisible(int ch, bool visible)
        {
            if (ch >= 0 && ch < _visible.Length)
            {
                _visible[ch] = visible;
                Invalidate();
            }
        }

        public void UpdateData(int[][] waveforms, int sampleCount, double vref)
        {
            _waveforms = waveforms;
            _sampleCount = sampleCount;
            _vref = vref;
            Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;

            int leftMargin = 58;
            int rightMargin = 16;
            int topMargin = 28;
            int bottomMargin = 22;

            Rectangle plot = new Rectangle(
                leftMargin,
                topMargin,
                Math.Max(10, Width - leftMargin - rightMargin),
                Math.Max(10, Height - topMargin - bottomMargin));

            // Background & border
            using (SolidBrush bgBrush = new SolidBrush(Color.FromArgb(15, 19, 26)))
            {
                g.FillRectangle(bgBrush, plot);
            }

            // Horizontal voltage grid (4 divisions: 0%, 25%, 50%, 75%, 100% Vref)
            using (Pen gridPen = new Pen(Color.FromArgb(42, 50, 66), 1f))
            using (Pen borderPen = new Pen(Color.FromArgb(70, 82, 104), 1f))
            using (SolidBrush textBrush = new SolidBrush(Color.FromArgb(165, 178, 198)))
            using (Font axisFont = new Font("Consolas", 8.5f))
            {
                gridPen.DashStyle = DashStyle.Dot;

                for (int div = 0; div <= 4; div++)
                {
                    float y = plot.Bottom - (plot.Height * div / 4.0f);
                    if (div > 0 && div < 4)
                    {
                        g.DrawLine(gridPen, plot.Left, y, plot.Right, y);
                    }
                    double v = _vref * div / 4.0;
                    string label = string.Format("{0:F2}V", v);
                    SizeF sz = g.MeasureString(label, axisFont);
                    g.DrawString(label, axisFont, textBrush, plot.Left - sz.Width - 6, y - sz.Height / 2f);
                }

                // Vertical time grid (10 divisions)
                for (int div = 1; div < 10; div++)
                {
                    float x = plot.Left + (plot.Width * div / 10.0f);
                    g.DrawLine(gridPen, x, plot.Top, x, plot.Bottom);
                }

                g.DrawRectangle(borderPen, plot);

                // Title & legend at top
                using (Font titleFont = new Font("Yu Gothic UI", 9.0f, FontStyle.Bold))
                {
                    g.DrawString("リアルタイム 4ch A/D 波形モニタ (AD7914 10-bit)", titleFont, textBrush, leftMargin, 5);
                }

                float lx = plot.Right - 340;
                if (lx < leftMargin + 260) lx = leftMargin + 260;
                for (int ch = 0; ch < 4; ch++)
                {
                    Color c = _visible[ch] ? ChannelColors[ch] : Color.FromArgb(75, 82, 96);
                    using (SolidBrush cb = new SolidBrush(c))
                    {
                        g.FillRectangle(cb, lx, 9, 10, 10);
                        g.DrawString(ChannelLabels[ch], axisFont, cb, lx + 13, 6);
                    }
                    lx += 84;
                }
            }

            // Plot traces
            if (_waveforms == null || _sampleCount < 2)
            {
                using (SolidBrush hintBrush = new SolidBrush(Color.FromArgb(120, 134, 156)))
                using (Font hintFont = new Font("Yu Gothic UI", 10f))
                {
                    string hint = "データ待機中... 「受信開始」(FPGA SW3=Mode3) または「デモ波形」を押してください";
                    SizeF sz = g.MeasureString(hint, hintFont);
                    g.DrawString(hint, hintFont, hintBrush,
                        plot.Left + (plot.Width - sz.Width) / 2f,
                        plot.Top + (plot.Height - sz.Height) / 2f);
                }
                return;
            }

            Region oldClip = g.Clip;
            g.SetClip(plot);

            int maxPts = AdcPacketDecoder.WaveformCapacity;
            for (int ch = 0; ch < AdcPacketDecoder.ChannelCount; ch++)
            {
                if (!_visible[ch]) continue;
                int[] data = _waveforms[ch];
                if (data == null || data.Length < 2) continue;

                int n = Math.Min(_sampleCount, data.Length);
                PointF[] pts = new PointF[n];
                float dx = (float)plot.Width / (maxPts - 1);
                float xOffset = plot.Right - dx * (n - 1);

                for (int i = 0; i < n; i++)
                {
                    float x = xOffset + i * dx;
                    float norm = data[i] / 1023.0f;
                    if (norm < 0f) norm = 0f;
                    if (norm > 1f) norm = 1f;
                    float y = plot.Bottom - norm * plot.Height;
                    pts[i] = new PointF(x, y);
                }

                using (Pen tracePen = new Pen(ChannelColors[ch], 1.8f))
                {
                    g.DrawLines(tracePen, pts);
                }
            }

            g.Clip = oldClip;
        }
    }
}
