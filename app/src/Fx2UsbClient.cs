//==============================================================================
// File   : Fx2UsbClient.cs
// Desc   : Cypress CyUSB.dll wrapper for CY7C68013A (FX2LP) on K01 board.
//          Handles PnP device discovery, optional RAM firmware upload (.hex),
//          EP6 Bulk IN (0x86) streaming on AltIntfc 1, and clean shutdown.
//==============================================================================
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using CyUSB;

namespace ChosenAdcMonitor
{
    public class Fx2DeviceEntry
    {
        public int Index { get; set; }
        public string DisplayName { get; set; }
        public ushort VendorId { get; set; }
        public ushort ProductId { get; set; }

        public override string ToString()
        {
            return DisplayName;
        }
    }

    public class Fx2UsbClient : IDisposable
    {
        public const byte Ep6InAddress = 0x86;
        public const int DefaultTransferSize = 4096; // 8 x 512-byte HS packets
        public const uint DefaultTimeoutMs = 500;

        private USBDeviceList _usbDevices;
        private CyUSBDevice _activeDevice;
        private CyBulkEndPoint _bulkInEp;
        private Thread _readThread;
        private volatile bool _running;

        public event EventHandler DevicesChanged;
        public event Action<byte[], int> DataReceived;
        public event Action<string> StatusMessage;

        public bool IsStreaming
        {
            get { return _running; }
        }

        public Fx2UsbClient()
        {
            try
            {
                _usbDevices = new USBDeviceList(CyConst.DEVICES_CYUSB);
                _usbDevices.DeviceAttached += OnDeviceListChanged;
                _usbDevices.DeviceRemoved += OnDeviceRemoved;
            }
            catch (Exception ex)
            {
                RaiseStatus("CyUSB 初期化エラー: " + ex.Message);
            }
        }

        private void OnDeviceListChanged(object sender, EventArgs e)
        {
            EventHandler handler = DevicesChanged;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        private void OnDeviceRemoved(object sender, EventArgs e)
        {
            StopStreaming();
            EventHandler handler = DevicesChanged;
            if (handler != null) handler(this, EventArgs.Empty);
        }

        public List<Fx2DeviceEntry> GetDevices()
        {
            List<Fx2DeviceEntry> list = new List<Fx2DeviceEntry>();
            if (_usbDevices == null) return list;

            for (int i = 0; i < _usbDevices.Count; i++)
            {
                CyUSBDevice dev = _usbDevices[i] as CyUSBDevice;
                if (dev != null)
                {
                    Fx2DeviceEntry entry = new Fx2DeviceEntry();
                    entry.Index = i;
                    entry.VendorId = dev.VendorID;
                    entry.ProductId = dev.ProductID;
                    entry.DisplayName = string.Format(
                        "{0} (VID:0x{1:X4} PID:0x{2:X4})",
                        dev.FriendlyName, dev.VendorID, dev.ProductID);
                    list.Add(entry);
                }
            }
            return list;
        }

        /// <summary>
        /// Uploads Intel HEX firmware into FX2LP internal RAM via Vendor Request 0xA0.
        /// </summary>
        public bool LoadRamFirmware(int deviceIndex, string hexFilePath, out string message)
        {
            if (_usbDevices == null || deviceIndex < 0 || deviceIndex >= _usbDevices.Count)
            {
                message = "FX2LP デバイスが選択されていません。";
                return false;
            }
            if (!File.Exists(hexFilePath))
            {
                message = "ファームウェアファイルが見つかりません: " + hexFilePath;
                return false;
            }

            StopStreaming();

            CyFX2Device fx2 = _usbDevices[deviceIndex] as CyFX2Device;
            if (fx2 == null)
            {
                message = "選択されたデバイスは CyFX2Device として認識されていません。";
                return false;
            }

            try
            {
                bool ok = fx2.LoadRAM(hexFilePath);
                if (ok)
                {
                    message = "FX2LP RAM へファームウェアを書き込みました: " + Path.GetFileName(hexFilePath);
                    RaiseStatus(message);
                    return true;
                }
                message = "FX2LP LoadRAM に失敗しました (USB 接続とドライバを確認してください)。";
                return false;
            }
            catch (Exception ex)
            {
                message = "FW 書き込み例外: " + ex.Message;
                return false;
            }
        }

        /// <summary>
        /// Starts background Bulk IN transfer on EP6 (0x86).
        /// Automatically tries AltIntfc 1 (FX2LP default Slave FIFO interface) if EP6 is not found on AltIntfc 0.
        /// </summary>
        public bool StartStreaming(int deviceIndex, out string message)
        {
            if (_running)
            {
                message = "既に受信中です。";
                return true;
            }
            if (_usbDevices == null || deviceIndex < 0 || deviceIndex >= _usbDevices.Count)
            {
                message = "FX2LP デバイスが選択されていません。";
                return false;
            }

            CyUSBDevice dev = _usbDevices[deviceIndex] as CyUSBDevice;
            if (dev == null)
            {
                message = "CyUSB デバイスの取得に失敗しました。";
                return false;
            }

            // Locate EP6 Bulk IN (0x86); try current AltIntfc first, then AltIntfc 1
            CyBulkEndPoint ep = dev.EndPointOf(Ep6InAddress) as CyBulkEndPoint;
            if (ep == null && dev.AltIntfcCount > 1)
            {
                dev.AltIntfc = 1;
                ep = dev.EndPointOf(Ep6InAddress) as CyBulkEndPoint;
            }
            // Fallback to any Bulk IN endpoint if custom firmware uses another EP address
            if (ep == null)
            {
                ep = dev.BulkInEndPt;
            }

            if (ep == null)
            {
                message = "Bulk IN エンドポイント (EP6 0x86) が見つかりません。FX2LP FW を書き込んでから再試行してください。";
                return false;
            }

            ep.TimeOut = DefaultTimeoutMs;
            ep.Reset();

            _activeDevice = dev;
            _bulkInEp = ep;
            _running = true;

            _readThread = new Thread(ReadLoop);
            _readThread.IsBackground = true;
            _readThread.Name = "FX2LP_BulkIn_Reader";
            _readThread.Start();

            message = string.Format("受信開始: {0} / EP 0x{1:X2} (MaxPkt={2}B)",
                dev.FriendlyName, ep.Address, ep.MaxPktSize);
            RaiseStatus(message);
            return true;
        }

        public void StopStreaming()
        {
            _running = false;
            CyBulkEndPoint ep = _bulkInEp;
            if (ep != null)
            {
                try { ep.Abort(); } catch { }
            }

            Thread t = _readThread;
            if (t != null && t.IsAlive && t != Thread.CurrentThread)
            {
                if (!t.Join(1000))
                {
                    try { t.Abort(); } catch { }
                }
            }
            _readThread = null;
            _bulkInEp = null;
            _activeDevice = null;
        }

        private void ReadLoop()
        {
            int xferSize = DefaultTransferSize;
            if (_bulkInEp != null && _bulkInEp.MaxPktSize > 0)
            {
                // Align transfer size to multiple of MaxPktSize (512B HS or 64B FS)
                int pkt = _bulkInEp.MaxPktSize;
                xferSize = (pkt >= 512) ? (pkt * 8) : (pkt * 16);
            }

            byte[] buf = new byte[xferSize];

            while (_running)
            {
                CyBulkEndPoint ep = _bulkInEp;
                if (ep == null) break;

                int len = xferSize;
                bool ok = false;
                try
                {
                    ok = ep.XferData(ref buf, ref len);
                }
                catch (ThreadAbortException)
                {
                    break;
                }
                catch (Exception ex)
                {
                    if (_running) RaiseStatus("USB 転送例外: " + ex.Message);
                    Thread.Sleep(50);
                    continue;
                }

                if (ok && len > 0)
                {
                    Action<byte[], int> cb = DataReceived;
                    if (cb != null) cb(buf, len);
                }
                else if (_running)
                {
                    // Timeout (normal when FPGA is not in Mode 3 or FIFO paused); continue polling
                    Thread.Sleep(5);
                }
            }
        }

        private void RaiseStatus(string msg)
        {
            Action<string> cb = StatusMessage;
            if (cb != null) cb(msg);
        }

        public void Dispose()
        {
            StopStreaming();
            if (_usbDevices != null)
            {
                try
                {
                    _usbDevices.DeviceAttached -= OnDeviceListChanged;
                    _usbDevices.DeviceRemoved -= OnDeviceRemoved;
                    _usbDevices.Dispose();
                }
                catch { }
                _usbDevices = null;
            }
        }
    }
}
