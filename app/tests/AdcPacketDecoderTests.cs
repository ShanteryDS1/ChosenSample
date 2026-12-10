//==============================================================================
// File   : AdcPacketDecoderTests.cs
// Desc   : Self-checking unit test suite for AdcPacketDecoder (ChosenAdcMonitor)
//==============================================================================
using System;
using ChosenAdcMonitor;

namespace ChosenAdcMonitor.Tests
{
    internal static class Program
    {
        private static int _failures = 0;

        private static void AssertEq(long actual, long expected, string label)
        {
            if (actual != expected)
            {
                Console.WriteLine("FAIL [{0}]: actual={1}, expected={2}", label, actual, expected);
                _failures++;
            }
            else
            {
                Console.WriteLine("PASS [{0}]: {1}", label, actual);
            }
        }

        private static int Main()
        {
            Console.WriteLine("========================================================");
            Console.WriteLine(" ChosenAdcMonitor AdcPacketDecoder Unit Tests");
            Console.WriteLine("========================================================");

            // 1. Test exact FPGA bit layout: {2'b10, ch[1:0], 2'b00, raw[9:0]}
            AssertEq(AdcPacketDecoder.EncodeWord(0, 200), 0x80C8, "Encode CH0=200");
            AssertEq(AdcPacketDecoder.EncodeWord(1, 600), 0x9258, "Encode CH1=600");
            AssertEq(AdcPacketDecoder.EncodeWord(2, 800), 0xA320, "Encode CH2=800");
            AssertEq(AdcPacketDecoder.EncodeWord(3, 400), 0xB190, "Encode CH3=400");

            // 2. Test Little-Endian 4-channel stream decoding & statistics
            AdcPacketDecoder dec = new AdcPacketDecoder();
            dec.WaveformDecimation = 1;

            ushort[] words = new ushort[] { 0x80C8, 0x9258, 0xA320, 0xB190, 0x8190, 0x912C, 0xA3FF, 0xB000 };
            byte[] stream = new byte[words.Length * 2];
            for (int i = 0; i < words.Length; i++)
            {
                stream[i * 2] = (byte)(words[i] & 0xFF);
                stream[i * 2 + 1] = (byte)((words[i] >> 8) & 0xFF);
            }

            // Split stream across an odd-byte USB boundary (5 bytes + remaining 11 bytes)
            byte[] part1 = new byte[5];
            byte[] part2 = new byte[stream.Length - 5];
            Array.Copy(stream, 0, part1, 0, 5);
            Array.Copy(stream, 5, part2, 0, part2.Length);

            int c1 = dec.ProcessBytes(part1, part1.Length);
            int c2 = dec.ProcessBytes(part2, part2.Length);
            AssertEq(c1 + c2, 8, "Odd-boundary split total valid frames");

            AdcDecoderSnapshot snap = dec.GetSnapshot();
            AssertEq(snap.TotalValidFrames, 8, "TotalValidFrames");
            AssertEq(snap.TotalInvalidFrames, 0, "TotalInvalidFrames");
            AssertEq(snap.Channels[0].LatestRaw, 400, "CH0 LatestRaw");
            AssertEq(snap.Channels[0].MinRaw, 200, "CH0 MinRaw");
            AssertEq(snap.Channels[0].MaxRaw, 400, "CH0 MaxRaw");
            AssertEq(snap.Channels[1].LatestRaw, 300, "CH1 LatestRaw");
            AssertEq(snap.Channels[2].LatestRaw, 1023, "CH2 LatestRaw");
            AssertEq(snap.Channels[3].LatestRaw, 0, "CH3 LatestRaw");
            AssertEq(snap.WaveformCount, 2, "WaveformCount after 2 CH3 wraps");
            AssertEq(snap.Waveforms[0][0], 200, "Waveform CH0[0]");
            AssertEq(snap.Waveforms[0][1], 400, "Waveform CH0[1]");

            // 3. Test 1-byte misalignment auto-resync + invalid frame rejection
            dec.Reset();
            byte[] misaligned = new byte[] { 0x55, 0xC8, 0x80, 0x58, 0x92 }; // 1 garbage byte + CH0=200 + CH1=600
            int resyncCount = dec.ProcessBytes(misaligned, misaligned.Length);
            snap = dec.GetSnapshot();
            AssertEq(resyncCount, 2, "Auto-resync valid frames");
            AssertEq(snap.Channels[0].LatestRaw, 200, "Auto-resync CH0=200");
            AssertEq(snap.Channels[1].LatestRaw, 600, "Auto-resync CH1=600");

            Console.WriteLine("========================================================");
            if (_failures == 0)
            {
                Console.WriteLine(" UNIT TEST RESULT: ALL TESTS PASSED (0 errors)");
                return 0;
            }
            Console.WriteLine(" UNIT TEST RESULT: FAILED ({0} errors)", _failures);
            return 1;
        }
    }
}
