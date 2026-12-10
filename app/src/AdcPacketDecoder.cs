//==============================================================================
// File   : AdcPacketDecoder.cs
// Desc   : Decodes 16-bit Little-Endian Slave FIFO stream from ChosenSample
//          FPGA (Mode 3) into 4-channel 10-bit AD7914 values with ring buffers
//          and statistics.
//
// Wire word format (chosen_sample_top.v / fx2_slave_fifo_tx.v):
//   word[15:14] = 2'b10       (frame header marker -> 0x8000)
//   word[13:12] = ch[1:0]     (0..3 -> AN1..AN4 / VIN0..VIN3)
//   word[11:10] = 2'b00       (reserved zero bits)
//   word[9:0]   = raw[9:0]    (10-bit straight binary, 0..1023)
//   Byte order  : Little-Endian (FD[7:0]=USB_PB first, FD[15:8]=USB_PD second)
//==============================================================================
using System;

namespace ChosenAdcMonitor
{
    public struct AdcChannelSnapshot
    {
        public int LatestRaw;
        public int MinRaw;
        public int MaxRaw;
        public double AvgRaw;
        public long SampleCount;
        public bool HasData;
    }

    public struct AdcDecoderSnapshot
    {
        public AdcChannelSnapshot[] Channels;
        public long TotalValidFrames;
        public long TotalInvalidFrames;
        public long TotalBytes;
        public int[][] Waveforms;
        public int WaveformCount;
    }

    public class AdcPacketDecoder
    {
        public const int ChannelCount = 4;
        public const int MaxRawValue = 1023;
        public const int WaveformCapacity = 500;

        // Mask for fixed bits: [15:14]=10, [11:10]=00 -> mask 0xCC00, value 0x8000
        private const ushort HeaderMask = 0xCC00;
        private const ushort HeaderExpected = 0x8000;

        private readonly object _sync = new object();

        // Carry-over byte if an odd-length USB buffer arrives
        private bool _hasPendingByte;
        private byte _pendingByte;

        // Per-channel stats
        private readonly int[] _latest = new int[ChannelCount];
        private readonly int[] _min = new int[ChannelCount];
        private readonly int[] _max = new int[ChannelCount];
        private readonly double[] _sum = new double[ChannelCount];
        private readonly long[] _count = new long[ChannelCount];

        // Per-channel circular waveform buffer (decimated for smooth UI plotting)
        private readonly int[][] _waveBuf = new int[ChannelCount][];
        private int _waveHead;
        private int _waveLen;
        private readonly int[] _decimAccum = new int[ChannelCount];
        private readonly int[] _decimCount = new int[ChannelCount];
        private int _decimation = 16;

        private long _totalValid;
        private long _totalInvalid;
        private long _totalBytes;

        public AdcPacketDecoder()
        {
            for (int ch = 0; ch < ChannelCount; ch++)
            {
                _waveBuf[ch] = new int[WaveformCapacity];
                _min[ch] = MaxRawValue;
                _max[ch] = 0;
            }
        }

        /// <summary>
        /// Number of samples per channel averaged into 1 waveform plot point.
        /// </summary>
        public int WaveformDecimation
        {
            get { lock (_sync) { return _decimation; } }
            set { lock (_sync) { _decimation = Math.Max(1, value); } }
        }

        public static bool TryDecodeWord(ushort word, out int channel, out int rawValue)
        {
            if ((word & HeaderMask) == HeaderExpected)
            {
                channel = (word >> 12) & 0x03;
                rawValue = word & 0x03FF;
                return true;
            }
            channel = 0;
            rawValue = 0;
            return false;
        }

        public static ushort EncodeWord(int channel, int rawValue)
        {
            return (ushort)(HeaderExpected | ((channel & 0x03) << 12) | (rawValue & 0x03FF));
        }

        /// <summary>
        /// Processes a raw USB Bulk IN byte buffer containing 16-bit LE words.
        /// Returns the number of valid ADC frames decoded from this buffer.
        /// </summary>
        public int ProcessBytes(byte[] buffer, int length)
        {
            if (buffer == null || length <= 0) return 0;

            int validInChunk = 0;

            lock (_sync)
            {
                _totalBytes += length;
                int offset = 0;

                // Complete any pending odd byte from previous transfer
                if (_hasPendingByte)
                {
                    ushort word = (ushort)(_pendingByte | (buffer[0] << 8));
                    _hasPendingByte = false;
                    offset = 1;
                    if (ConsumeWordLocked(word)) validInChunk++;
                }

                while (offset + 1 < length)
                {
                    ushort word = (ushort)(buffer[offset] | (buffer[offset + 1] << 8));
                    if (ConsumeWordLocked(word))
                    {
                        validInChunk++;
                        offset += 2;
                    }
                    else
                    {
                        // Check if shifting by 1 byte re-establishes frame sync
                        if (offset + 2 < length)
                        {
                            ushort shifted = (ushort)(buffer[offset + 1] | (buffer[offset + 2] << 8));
                            int tmpCh, tmpRaw;
                            if (TryDecodeWord(shifted, out tmpCh, out tmpRaw))
                            {
                                offset += 1;
                                continue;
                            }
                        }
                        offset += 2;
                    }
                }

                if (offset < length)
                {
                    _pendingByte = buffer[offset];
                    _hasPendingByte = true;
                }
            }

            return validInChunk;
        }

        private bool ConsumeWordLocked(ushort word)
        {
            int ch;
            int raw;
            if (!TryDecodeWord(word, out ch, out raw))
            {
                _totalInvalid++;
                return false;
            }

            _totalValid++;
            _latest[ch] = raw;
            if (_count[ch] == 0 || raw < _min[ch]) _min[ch] = raw;
            if (_count[ch] == 0 || raw > _max[ch]) _max[ch] = raw;
            _sum[ch] += raw;
            _count[ch]++;

            // Accumulate for decimated waveform history; push point on CH3 wrap
            _decimAccum[ch] += raw;
            _decimCount[ch]++;

            if (ch == ChannelCount - 1 && _decimCount[ch] >= _decimation)
            {
                for (int c = 0; c < ChannelCount; c++)
                {
                    int avgVal = (_decimCount[c] > 0)
                        ? (_decimAccum[c] / _decimCount[c])
                        : _latest[c];
                    _waveBuf[c][_waveHead] = avgVal;
                    _decimAccum[c] = 0;
                    _decimCount[c] = 0;
                }
                _waveHead = (_waveHead + 1) % WaveformCapacity;
                if (_waveLen < WaveformCapacity) _waveLen++;
            }

            return true;
        }

        public void Reset()
        {
            lock (_sync)
            {
                _hasPendingByte = false;
                _pendingByte = 0;
                _totalValid = 0;
                _totalInvalid = 0;
                _totalBytes = 0;
                _waveHead = 0;
                _waveLen = 0;

                for (int ch = 0; ch < ChannelCount; ch++)
                {
                    _latest[ch] = 0;
                    _min[ch] = MaxRawValue;
                    _max[ch] = 0;
                    _sum[ch] = 0;
                    _count[ch] = 0;
                    _decimAccum[ch] = 0;
                    _decimCount[ch] = 0;
                    Array.Clear(_waveBuf[ch], 0, WaveformCapacity);
                }
            }
        }

        public AdcDecoderSnapshot GetSnapshot()
        {
            lock (_sync)
            {
                AdcDecoderSnapshot snap = new AdcDecoderSnapshot();
                snap.Channels = new AdcChannelSnapshot[ChannelCount];
                snap.Waveforms = new int[ChannelCount][];
                snap.TotalValidFrames = _totalValid;
                snap.TotalInvalidFrames = _totalInvalid;
                snap.TotalBytes = _totalBytes;
                snap.WaveformCount = _waveLen;

                int startIdx = (_waveHead - _waveLen + WaveformCapacity) % WaveformCapacity;

                for (int ch = 0; ch < ChannelCount; ch++)
                {
                    AdcChannelSnapshot cs = new AdcChannelSnapshot();
                    cs.HasData = _count[ch] > 0;
                    cs.LatestRaw = _latest[ch];
                    cs.MinRaw = cs.HasData ? _min[ch] : 0;
                    cs.MaxRaw = cs.HasData ? _max[ch] : 0;
                    cs.AvgRaw = cs.HasData ? (_sum[ch] / _count[ch]) : 0.0;
                    cs.SampleCount = _count[ch];
                    snap.Channels[ch] = cs;

                    int[] ordered = new int[_waveLen];
                    for (int i = 0; i < _waveLen; i++)
                    {
                        ordered[i] = _waveBuf[ch][(startIdx + i) % WaveformCapacity];
                    }
                    snap.Waveforms[ch] = ordered;
                }

                return snap;
            }
        }
    }
}
