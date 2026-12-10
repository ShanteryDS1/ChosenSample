//==============================================================================
// File   : MainForm.cs
// Desc   : Main Windows GUI for ChosenAdcMonitor (K01 Board FX2LP A/D Viewer).
//          Displays 4-channel 10-bit AD7914 data (voltage, raw, hex, min/max/avg,
//          level bar, real-time oscilloscope waveform), supports FX2LP RAM FW
//          upload, CSV logging, and a built-in protocol-accurate Demo mode.
//==============================================================================
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;

namespace ChosenAdcMonitor
{
    public class MainForm : Form
    {
        private readonly Fx2UsbClient _usb;
        private readonly AdcPacketDecoder _decoder;
        private readonly System.Windows.Forms.Timer _uiTimer;
        private readonly System.Windows.Forms.Timer _demoTimer;

        // Top toolbar controls
        private ComboBox _cboDevices;
        private Button _btnRefresh;
        private Button _btnLoadFw;
        private Button _btnStartStop;
        private Button _btnDemo;
        private NumericUpDown _numVref;
        private Button _btnCsv;
        private Button _btnClear;

        // 4 channel cards
        private readonly Label[] _lblVolt = new Label[4];
        private readonly Label[] _lblRaw = new Label[4];
        private readonly Label[] _lblStats = new Label[4];
        private readonly Panel[] _barContainer = new Panel[4];
        private readonly Panel[] _barFill = new Panel[4];
        private readonly CheckBox[] _chkVisible = new CheckBox[4];

        // Oscilloscope panel
        private WaveformPanel _waveform;

        // Status bar
        private StatusStrip _statusStrip;
        private ToolStripStatusLabel _lblConnStatus;
        private ToolStripStatusLabel _lblRate;
        private ToolStripStatusLabel _lblFrameCounts;
        private ToolStripStatusLabel _lblCsvStatus;

        // Rate calculation & demo generator state
        private readonly Stopwatch _rateSw = Stopwatch.StartNew();
        private long _lastValidFrames;
        private long _lastBytes;
        private bool _demoRunning;
        private double _demoPhase;

        // CSV logger
        private StreamWriter _csvWriter;
        private string _csvPath;
        private readonly Stopwatch _csvSw = new Stopwatch();

        public MainForm()
        {
            Text = "ChosenSample - FX2LP A/D モニタ (K01 / AD7914 4ch 10-bit)";
            Size = new Size(1060, 700);
            MinimumSize = new Size(920, 600);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(24, 28, 38);
            ForeColor = Color.FromArgb(230, 236, 245);
            Font = new Font("Yu Gothic UI", 9.5f);

            _decoder = new AdcPacketDecoder();
            _usb = new Fx2UsbClient();
            _usb.DevicesChanged += OnUsbDevicesChanged;
            _usb.DataReceived += OnUsbDataReceived;
            _usb.StatusMessage += OnUsbStatusMessage;

            BuildLayout();

            _uiTimer = new System.Windows.Forms.Timer();
            _uiTimer.Interval = 33; // ~30 FPS UI refresh
            _uiTimer.Tick += OnUiTimerTick;
            _uiTimer.Start();

            _demoTimer = new System.Windows.Forms.Timer();
            _demoTimer.Interval = 25;
            _demoTimer.Tick += OnDemoTimerTick;

            RefreshDeviceList();
        }

        private void BuildLayout()
        {
            //------------------------------------------------------------------
            // 1. Top Control Bar
            //------------------------------------------------------------------
            Panel topPanel = new Panel();
            topPanel.Dock = DockStyle.Top;
            topPanel.Height = 56;
            topPanel.BackColor = Color.FromArgb(32, 38, 52);
            topPanel.Padding = new Padding(10, 10, 10, 8);

            FlowLayoutPanel flow = new FlowLayoutPanel();
            flow.Dock = DockStyle.Fill;
            flow.WrapContents = false;
            flow.AutoScroll = true;

            Label lblDev = new Label();
            lblDev.Text = "FX2LP:";
            lblDev.AutoSize = true;
            lblDev.Margin = new Padding(0, 7, 4, 0);
            lblDev.ForeColor = Color.FromArgb(180, 192, 210);

            _cboDevices = new ComboBox();
            _cboDevices.DropDownStyle = ComboBoxStyle.DropDownList;
            _cboDevices.Width = 250;
            _cboDevices.Margin = new Padding(0, 3, 6, 0);
            _cboDevices.BackColor = Color.FromArgb(44, 52, 70);
            _cboDevices.ForeColor = Color.White;

            _btnRefresh = CreateButton("更新", 52, Color.FromArgb(55, 65, 86));
            _btnRefresh.Click += delegate { RefreshDeviceList(); };

            _btnLoadFw = CreateButton("FX2LP FW書込", 104, Color.FromArgb(74, 85, 118));
            _btnLoadFw.Click += OnLoadFwClick;

            _btnStartStop = CreateButton("受信開始", 86, Color.FromArgb(22, 138, 92));
            _btnStartStop.Click += OnStartStopClick;

            _btnDemo = CreateButton("デモ波形", 80, Color.FromArgb(168, 110, 24));
            _btnDemo.Click += OnDemoClick;

            Label lblVref = new Label();
            lblVref.Text = "Vref(V):";
            lblVref.AutoSize = true;
            lblVref.Margin = new Padding(10, 7, 4, 0);
            lblVref.ForeColor = Color.FromArgb(180, 192, 210);

            _numVref = new NumericUpDown();
            _numVref.DecimalPlaces = 3;
            _numVref.Increment = 0.01M;
            _numVref.Minimum = 1.000M;
            _numVref.Maximum = 5.500M;
            _numVref.Value = 3.300M;
            _numVref.Width = 68;
            _numVref.Margin = new Padding(0, 4, 8, 0);
            _numVref.BackColor = Color.FromArgb(44, 52, 70);
            _numVref.ForeColor = Color.White;

            _btnCsv = CreateButton("CSV記録", 76, Color.FromArgb(55, 65, 86));
            _btnCsv.Click += OnCsvToggleClick;

            _btnClear = CreateButton("クリア", 60, Color.FromArgb(55, 65, 86));
            _btnClear.Click += delegate
            {
                _decoder.Reset();
                _lastValidFrames = 0;
                _lastBytes = 0;
                _rateSw.Restart();
            };

            flow.Controls.Add(lblDev);
            flow.Controls.Add(_cboDevices);
            flow.Controls.Add(_btnRefresh);
            flow.Controls.Add(_btnLoadFw);
            flow.Controls.Add(_btnStartStop);
            flow.Controls.Add(_btnDemo);
            flow.Controls.Add(lblVref);
            flow.Controls.Add(_numVref);
            flow.Controls.Add(_btnCsv);
            flow.Controls.Add(_btnClear);
            topPanel.Controls.Add(flow);

            //------------------------------------------------------------------
            // 2. 4-Channel A/D Readout Cards
            //------------------------------------------------------------------
            TableLayoutPanel cardsTable = new TableLayoutPanel();
            cardsTable.Dock = DockStyle.Top;
            cardsTable.Height = 162;
            cardsTable.ColumnCount = 4;
            cardsTable.RowCount = 1;
            cardsTable.Padding = new Padding(10, 10, 10, 6);
            for (int c = 0; c < 4; c++)
            {
                cardsTable.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25f));
                cardsTable.Controls.Add(CreateChannelCard(c), c, 0);
            }
            cardsTable.RowStyles.Add(new RowStyle(SizeType.Percent, 100f));

            //------------------------------------------------------------------
            // 3. Real-Time Waveform Oscilloscope
            //------------------------------------------------------------------
            Panel waveHost = new Panel();
            waveHost.Dock = DockStyle.Fill;
            waveHost.Padding = new Padding(10, 4, 10, 8);

            _waveform = new WaveformPanel();
            _waveform.Dock = DockStyle.Fill;
            waveHost.Controls.Add(_waveform);

            //------------------------------------------------------------------
            // 4. Bottom Status Strip
            //------------------------------------------------------------------
            _statusStrip = new StatusStrip();
            _statusStrip.BackColor = Color.FromArgb(32, 38, 52);
            _statusStrip.ForeColor = Color.FromArgb(200, 210, 224);

            _lblConnStatus = new ToolStripStatusLabel("待機中 (FPGA SW3=Mode3 で USB 送信)");
            _lblConnStatus.Spring = true;
            _lblConnStatus.TextAlign = ContentAlignment.MiddleLeft;

            _lblRate = new ToolStripStatusLabel("0.0 kSPS | 0.0 KB/s");
            _lblFrameCounts = new ToolStripStatusLabel("Valid: 0 | Err: 0");
            _lblCsvStatus = new ToolStripStatusLabel("CSV: OFF");

            _statusStrip.Items.Add(_lblConnStatus);
            _statusStrip.Items.Add(new ToolStripSeparator());
            _statusStrip.Items.Add(_lblRate);
            _statusStrip.Items.Add(new ToolStripSeparator());
            _statusStrip.Items.Add(_lblFrameCounts);
            _statusStrip.Items.Add(new ToolStripSeparator());
            _statusStrip.Items.Add(_lblCsvStatus);

            // Add controls in reverse dock order so Fill occupies center cleanly
            Controls.Add(waveHost);
            Controls.Add(cardsTable);
            Controls.Add(topPanel);
            Controls.Add(_statusStrip);
        }

        private Panel CreateChannelCard(int ch)
        {
            Color accent = WaveformPanel.GetChannelColor(ch);

            Panel card = new Panel();
            card.Dock = DockStyle.Fill;
            card.Margin = new Padding(5, 0, 5, 0);
            card.Padding = new Padding(10, 8, 10, 8);
            card.BackColor = Color.FromArgb(32, 38, 52);

            // Colored top accent bar
            Panel accentBar = new Panel();
            accentBar.Dock = DockStyle.Top;
            accentBar.Height = 3;
            accentBar.BackColor = accent;

            CheckBox chk = new CheckBox();
            chk.Text = string.Format("CH{0}  (CN2 AN{1} / VIN{0})", ch, ch + 1);
            chk.Checked = true;
            chk.ForeColor = accent;
            chk.Font = new Font("Yu Gothic UI", 9.5f, FontStyle.Bold);
            chk.Location = new Point(10, 12);
            chk.AutoSize = true;
            int chCopy = ch;
            chk.CheckedChanged += delegate
            {
                _waveform.SetChannelVisible(chCopy, chk.Checked);
            };
            _chkVisible[ch] = chk;

            Label lblV = new Label();
            lblV.Text = "--- V";
            lblV.Font = new Font("Consolas", 22f, FontStyle.Bold);
            lblV.ForeColor = Color.White;
            lblV.Location = new Point(8, 36);
            lblV.Size = new Size(210, 38);
            _lblVolt[ch] = lblV;

            Label lblR = new Label();
            lblR.Text = "Raw: ---- / 0x--- (  0.0%)";
            lblR.Font = new Font("Consolas", 9.2f);
            lblR.ForeColor = Color.FromArgb(190, 202, 220);
            lblR.Location = new Point(10, 78);
            lblR.Size = new Size(220, 18);
            _lblRaw[ch] = lblR;

            Label lblS = new Label();
            lblS.Text = "Min: ---  Max: ---  Avg: ---";
            lblS.Font = new Font("Consolas", 8.5f);
            lblS.ForeColor = Color.FromArgb(145, 160, 182);
            lblS.Location = new Point(10, 99);
            lblS.Size = new Size(220, 18);
            _lblStats[ch] = lblS;

            Panel barBg = new Panel();
            barBg.Location = new Point(10, 122);
            barBg.Height = 14;
            barBg.Width = 200;
            barBg.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
            barBg.BackColor = Color.FromArgb(18, 22, 30);

            Panel barFg = new Panel();
            barFg.Location = new Point(0, 0);
            barFg.Height = 14;
            barFg.Width = 0;
            barFg.BackColor = accent;
            barBg.Controls.Add(barFg);

            _barContainer[ch] = barBg;
            _barFill[ch] = barFg;

            card.Controls.Add(barBg);
            card.Controls.Add(lblS);
            card.Controls.Add(lblR);
            card.Controls.Add(lblV);
            card.Controls.Add(chk);
            card.Controls.Add(accentBar);

            return card;
        }

        private Button CreateButton(string text, int width, Color bg)
        {
            Button btn = new Button();
            btn.Text = text;
            btn.Width = width;
            btn.Height = 29;
            btn.Margin = new Padding(0, 2, 6, 0);
            btn.FlatStyle = FlatStyle.Flat;
            btn.FlatAppearance.BorderColor = Color.FromArgb(85, 98, 124);
            btn.BackColor = bg;
            btn.ForeColor = Color.White;
            btn.Cursor = Cursors.Hand;
            return btn;
        }

        private void RefreshDeviceList()
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action(RefreshDeviceList));
                return;
            }

            List<Fx2DeviceEntry> devs = _usb.GetDevices();
            _cboDevices.Items.Clear();
            foreach (Fx2DeviceEntry d in devs)
            {
                _cboDevices.Items.Add(d);
            }

            if (_cboDevices.Items.Count > 0)
            {
                _cboDevices.SelectedIndex = 0;
                _lblConnStatus.Text = string.Format("FX2LP 検出済 ({0} 台) - 必要に応じて FW 書込後に「受信開始」を押してください", _cboDevices.Items.Count);
            }
            else
            {
                _lblConnStatus.Text = "FX2LP 未検出 (CyUSB ドライバで接続するか、「デモ波形」で動作確認できます)";
            }

            UpdateButtonStates();
        }

        private void OnUsbDevicesChanged(object sender, EventArgs e)
        {
            RefreshDeviceList();
        }

        private void OnUsbDataReceived(byte[] buffer, int length)
        {
            _decoder.ProcessBytes(buffer, length);
        }

        private void OnUsbStatusMessage(string msg)
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action<string>(OnUsbStatusMessage), msg);
                return;
            }
            _lblConnStatus.Text = msg;
        }

        private void OnLoadFwClick(object sender, EventArgs e)
        {
            Fx2DeviceEntry sel = _cboDevices.SelectedItem as Fx2DeviceEntry;
            if (sel == null)
            {
                MessageBox.Show(this, "FX2LP デバイスが接続されていません。", "FX2LP FW 書込",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            string defaultHex = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "slave_fifo_ep6.hex");
            string hexPath = defaultHex;

            if (!File.Exists(hexPath))
            {
                using (OpenFileDialog dlg = new OpenFileDialog())
                {
                    dlg.Title = "FX2LP ファームウェア (.hex) を選択";
                    dlg.Filter = "Intel HEX (*.hex;*.ihx)|*.hex;*.ihx|All Files (*.*)|*.*";
                    if (dlg.ShowDialog(this) != DialogResult.OK) return;
                    hexPath = dlg.FileName;
                }
            }
            else
            {
                DialogResult dr = MessageBox.Show(
                    this,
                    "同梱の Slave FIFO ファームウェアを FX2LP RAM へ書き込みますか？\n\n" +
                    hexPath + "\n\n（「いいえ」を押すと別の .hex ファイルを選択できます）",
                    "FX2LP FW 書込",
                    MessageBoxButtons.YesNoCancel,
                    MessageBoxIcon.Question);
                if (dr == DialogResult.Cancel) return;
                if (dr == DialogResult.No)
                {
                    using (OpenFileDialog dlg = new OpenFileDialog())
                    {
                        dlg.Title = "FX2LP ファームウェア (.hex) を選択";
                        dlg.Filter = "Intel HEX (*.hex;*.ihx)|*.hex;*.ihx|All Files (*.*)|*.*";
                        if (dlg.ShowDialog(this) != DialogResult.OK) return;
                        hexPath = dlg.FileName;
                    }
                }
            }

            string msg;
            bool ok = _usb.LoadRamFirmware(sel.Index, hexPath, out msg);
            MessageBox.Show(this, msg, "FX2LP FW 書込",
                MessageBoxButtons.OK, ok ? MessageBoxIcon.Information : MessageBoxIcon.Error);
            RefreshDeviceList();
        }

        private void OnStartStopClick(object sender, EventArgs e)
        {
            if (_usb.IsStreaming)
            {
                _usb.StopStreaming();
                _lblConnStatus.Text = "USB 受信を停止しました。";
                UpdateButtonStates();
                return;
            }

            if (_demoRunning) StopDemo();

            Fx2DeviceEntry sel = _cboDevices.SelectedItem as Fx2DeviceEntry;
            if (sel == null)
            {
                MessageBox.Show(this,
                    "FX2LP デバイスが検出されていません。\nK01 ボードを USB 接続するか、「デモ波形」をお試しください。",
                    "受信開始", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            _decoder.WaveformDecimation = 16; // ~55.5 kSPS / 4 ch -> smooth ~870 pts/s scroll
            string msg;
            if (!_usb.StartStreaming(sel.Index, out msg))
            {
                MessageBox.Show(this, msg, "受信開始エラー", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            UpdateButtonStates();
        }

        private void OnDemoClick(object sender, EventArgs e)
        {
            if (_demoRunning)
            {
                StopDemo();
            }
            else
            {
                if (_usb.IsStreaming) _usb.StopStreaming();
                _decoder.Reset();
                _decoder.WaveformDecimation = 1;
                _demoPhase = 0.0;
                _demoRunning = true;
                _demoTimer.Start();
                _lblConnStatus.Text = "デモ波形モード実行中 (FPGA Mode 3 と同一の 16-bit パケット形式で模擬入力中)";
            }
            UpdateButtonStates();
        }

        private void StopDemo()
        {
            _demoRunning = false;
            _demoTimer.Stop();
            _lblConnStatus.Text = "デモ波形モードを停止しました。";
        }

        private void OnDemoTimerTick(object sender, EventArgs e)
        {
            // Generate 4 sets of 4-channel samples encoded using the exact FPGA 16-bit Slave FIFO format
            byte[] packet = new byte[4 * 4 * 2];
            int idx = 0;

            for (int s = 0; s < 4; s++)
            {
                _demoPhase += 0.045;
                int ch0 = (int)(512 + 420 * Math.Sin(_demoPhase));                         // Sine
                int ch1 = (int)(512 + 340 * Math.Sin(_demoPhase * 0.5 + 1.2));             // Slow Sine
                int ch2 = (int)(200 + 620 * ((_demoPhase * 0.25) % 1.0));                  // Sawtooth
                int ch3 = (Math.Sin(_demoPhase * 0.35) >= 0) ? 840 : 180;                  // Square

                int[] vals = new int[] { Clamp10(ch0), Clamp10(ch1), Clamp10(ch2), Clamp10(ch3) };
                for (int ch = 0; ch < 4; ch++)
                {
                    ushort w = AdcPacketDecoder.EncodeWord(ch, vals[ch]);
                    packet[idx++] = (byte)(w & 0xFF);        // Low byte (USB_PB)
                    packet[idx++] = (byte)((w >> 8) & 0xFF); // High byte (USB_PD)
                }
            }

            _decoder.ProcessBytes(packet, packet.Length);
        }

        private static int Clamp10(int v)
        {
            if (v < 0) return 0;
            if (v > 1023) return 1023;
            return v;
        }

        private void OnCsvToggleClick(object sender, EventArgs e)
        {
            if (_csvWriter != null)
            {
                StopCsvLogging();
                return;
            }

            using (SaveFileDialog dlg = new SaveFileDialog())
            {
                dlg.Title = "A/D ログ CSV の保存先を選択";
                dlg.Filter = "CSV Files (*.csv)|*.csv|All Files (*.*)|*.*";
                dlg.FileName = string.Format("k01_adc_{0:yyyyMMdd_HHmmss}.csv", DateTime.Now);
                if (dlg.ShowDialog(this) != DialogResult.OK) return;

                try
                {
                    _csvPath = dlg.FileName;
                    _csvWriter = new StreamWriter(_csvPath, false, Encoding.UTF8);
                    _csvWriter.WriteLine("ElapsedSec,CH0_Raw,CH0_V,CH1_Raw,CH1_V,CH2_Raw,CH2_V,CH3_Raw,CH3_V");
                    _csvSw.Restart();
                    _lblCsvStatus.Text = "CSV: 記録中 (" + Path.GetFileName(_csvPath) + ")";
                    _btnCsv.Text = "CSV停止";
                    _btnCsv.BackColor = Color.FromArgb(180, 52, 52);
                }
                catch (Exception ex)
                {
                    MessageBox.Show(this, "CSV ファイルを開けませんでした: " + ex.Message,
                        "CSV 記録エラー", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    StopCsvLogging();
                }
            }
        }

        private void StopCsvLogging()
        {
            if (_csvWriter != null)
            {
                try { _csvWriter.Flush(); _csvWriter.Dispose(); } catch { }
                _csvWriter = null;
            }
            _csvSw.Stop();
            _lblCsvStatus.Text = "CSV: OFF";
            _btnCsv.Text = "CSV記録";
            _btnCsv.BackColor = Color.FromArgb(55, 65, 86);
        }

        private void UpdateButtonStates()
        {
            if (_usb.IsStreaming)
            {
                _btnStartStop.Text = "受信停止";
                _btnStartStop.BackColor = Color.FromArgb(185, 55, 55);
                _cboDevices.Enabled = false;
                _btnLoadFw.Enabled = false;
            }
            else
            {
                _btnStartStop.Text = "受信開始";
                _btnStartStop.BackColor = Color.FromArgb(22, 138, 92);
                _cboDevices.Enabled = true;
                _btnLoadFw.Enabled = (_cboDevices.Items.Count > 0);
            }

            if (_demoRunning)
            {
                _btnDemo.Text = "デモ停止";
                _btnDemo.BackColor = Color.FromArgb(185, 55, 55);
            }
            else
            {
                _btnDemo.Text = "デモ波形";
                _btnDemo.BackColor = Color.FromArgb(168, 110, 24);
            }
        }

        private void OnUiTimerTick(object sender, EventArgs e)
        {
            double vref = (double)_numVref.Value;
            AdcDecoderSnapshot snap = _decoder.GetSnapshot();

            for (int ch = 0; ch < AdcPacketDecoder.ChannelCount; ch++)
            {
                AdcChannelSnapshot cs = snap.Channels[ch];
                if (cs.HasData)
                {
                    double volts = cs.LatestRaw * vref / 1024.0;
                    double pct = cs.LatestRaw * 100.0 / 1023.0;
                    _lblVolt[ch].Text = string.Format("{0:F3} V", volts);
                    _lblRaw[ch].Text = string.Format("Raw: {0,4} / 0x{0:X3} ({1,5:F1}%)", cs.LatestRaw, pct);
                    _lblStats[ch].Text = string.Format("Min:{0,4}  Max:{1,4}  Avg:{2,5:F1}", cs.MinRaw, cs.MaxRaw, cs.AvgRaw);

                    int barW = (int)(_barContainer[ch].Width * cs.LatestRaw / 1023.0);
                    _barFill[ch].Width = Math.Max(0, Math.Min(_barContainer[ch].Width, barW));
                }
                else
                {
                    _lblVolt[ch].Text = "--- V";
                    _lblRaw[ch].Text = "Raw: ---- / 0x--- (  0.0%)";
                    _lblStats[ch].Text = "Min: ---  Max: ---  Avg: ---";
                    _barFill[ch].Width = 0;
                }
            }

            _waveform.UpdateData(snap.Waveforms, snap.WaveformCount, vref);

            // Log snapshot at UI tick (~30 Hz) when CSV recording is active and data exists
            if (_csvWriter != null && snap.TotalValidFrames > 0)
            {
                double sec = _csvSw.Elapsed.TotalSeconds;
                _csvWriter.WriteLine(string.Format(
                    "{0:F3},{1},{2:F4},{3},{4:F4},{5},{6:F4},{7},{8:F4}",
                    sec,
                    snap.Channels[0].LatestRaw, snap.Channels[0].LatestRaw * vref / 1024.0,
                    snap.Channels[1].LatestRaw, snap.Channels[1].LatestRaw * vref / 1024.0,
                    snap.Channels[2].LatestRaw, snap.Channels[2].LatestRaw * vref / 1024.0,
                    snap.Channels[3].LatestRaw, snap.Channels[3].LatestRaw * vref / 1024.0));
            }

            // Update transfer rate once every 500 ms
            double dt = _rateSw.Elapsed.TotalSeconds;
            if (dt >= 0.5)
            {
                long df = snap.TotalValidFrames - _lastValidFrames;
                long db = snap.TotalBytes - _lastBytes;
                double ksps = (df / dt) / 1000.0;
                double kbps = (db / dt) / 1024.0;
                _lblRate.Text = string.Format("{0:F2} kSPS | {1:F1} KB/s", ksps, kbps);
                _lastValidFrames = snap.TotalValidFrames;
                _lastBytes = snap.TotalBytes;
                _rateSw.Restart();
            }

            _lblFrameCounts.Text = string.Format("Valid: {0:N0} | Err: {1:N0}",
                snap.TotalValidFrames, snap.TotalInvalidFrames);
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _uiTimer.Stop();
            _demoTimer.Stop();
            StopCsvLogging();
            _usb.Dispose();
            base.OnFormClosing(e);
        }
    }
}
