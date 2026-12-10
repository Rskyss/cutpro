using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace CutPro
{
    internal static class RecorderTests
    {
        public static void Run()
        {
            if (Recorder.IsBusy) throw new Exception("Recorder should start idle");
            if (Recorder.OutputSize(new Size(32, 32), false) != new Size(48, 48) ||
                Recorder.OutputSize(new Size(3840, 3840), false) != new Size(2880, 2880) ||
                Recorder.OutputSize(new Size(3840, 2160), true) != new Size(960, 540) ||
                Recorder.OutputSize(new Size(4000, 2000), false) != new Size(3840, 1920) ||
                Recorder.OutputSize(new Size(319, 239), false) != new Size(318, 238))
                throw new Exception("Invalid recording dimensions");
            string stem = Path.Combine(Path.GetTempPath(), "CutPro-test-" + Guid.NewGuid().ToString("N"));
            try
            {
                WriteFrames(stem + ".gif", true);
                CheckGif(stem + ".gif");
                WriteFrames(stem + ".mp4", false);
                CheckVideo(stem + ".mp4");
                CheckPause(stem + ".gif");
            }
            finally
            {
                File.Delete(stem + ".gif");
                File.Delete(stem + ".mp4");
            }
        }

        static void CheckPause(string file)
        {
            var session = new Recorder.Session();
            int calls = 0;
            session.Record(file, new Size(320, 240), true, delegate(Bitmap frame)
            {
                using (var g = Graphics.FromImage(frame)) g.Clear(Color.Green);
                if (++calls == 1)
                {
                    session.Pause(true);
                    System.Threading.Thread.Sleep(350);
                    session.Pause(false);
                }
                if (calls == 3) session.Stop();
            });
            using (var gif = (Bitmap)Image.FromFile(file))
            {
                if (gif.GetFrameCount(FrameDimension.Time) != 3 ||
                    BitConverter.ToInt32(gif.GetPropertyItem(0x5100).Value, 0) >= 35)
                    throw new Exception("Pause length leaked into the recording");
            }
        }

        // A bright upper half turns dark halfway through. Check order and orientation after decoding.
        private static void WriteFrames(string file, bool gif)
        {
            using (var frame = new Bitmap(320, 240, PixelFormat.Format32bppRgb))
            using (var writer = Recorder.CreateEncoder(file, frame.Size, gif))
            {
                for (int i = 0; i < 12; i++)
                {
                    using (Graphics g = Graphics.FromImage(frame))
                    {
                        g.Clear(Color.Black);
                        g.FillRectangle(Brushes.White, 0, i < 6 ? 0 : 120, 320, 120);
                    }
                    writer.Write(frame, i * 1000000L, 1000000L);
                }
            }
        }

        private static void CheckGif(string file)
        {
            using (var gif = (Bitmap)Image.FromFile(file))
            {
                if (gif.GetFrameCount(FrameDimension.Time) != 12 || gif.Size != new Size(320, 240))
                    throw new Exception("GIF size or frame count");
                if (BitConverter.ToInt32(gif.GetPropertyItem(0x5100).Value, 0) != 10)
                    throw new Exception("GIF frame delay");
                if (gif.GetPixel(10, 10).R < 200) throw new Exception("GIF is upside down");
                gif.SelectActiveFrame(FrameDimension.Time, 11);
                if (gif.GetPixel(10, 10).R > 50) throw new Exception("GIF last frame incorrect");
            }
            if (!Encoding.ASCII.GetString(File.ReadAllBytes(file)).Contains("NETSCAPE2.0"))
                throw new Exception("GIF missing loop extension");
        }

        [ComImport, Guid("70ae66f2-c809-4e4f-8915-bdcb406b7993"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface SourceReader
        {
            void GetStreamSelection(); void SetStreamSelection(); void GetNativeMediaType(); void GetCurrentMediaType();
            void SetCurrentMediaType(int stream, IntPtr reserved, Recorder.IMFMediaType format);
            void SetCurrentPosition();
            void ReadSample(int stream, int control, IntPtr actual, out int flags, out long time, out Recorder.IMFSample sample);
        }

        [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode, ExactSpelling = true, PreserveSig = false)]
        static extern void MFCreateSourceReaderFromURL(string path, IntPtr attributes, out SourceReader reader);

        private static void CheckVideo(string file)
        {
            Decode(file,true);
        }

        internal static void Decode(string file,bool reference)
        {
            const int firstVideo = -4;
            SourceReader reader = null;
            Recorder.IMFMediaType format = null;
            Recorder.MFStartup(0x20070, 0);
            try
            {
                MFCreateSourceReaderFromURL(file, IntPtr.Zero, out reader);
                format = Recorder.VideoType("3231564e"); // NV12
                reader.SetCurrentMediaType(firstVideo, IntPtr.Zero, format);
                int count = 0;
                long previous = -1;
                int low=255,high=0;
                for (int attempts = 0; attempts < 5000; attempts++)
                {
                    int flags;
                    long time;
                    Recorder.IMFSample sample;
                    reader.ReadSample(firstVideo, 0, IntPtr.Zero, out flags, out time, out sample);
                    if ((flags & 2) != 0) break;
                    if (sample == null) continue;
                    Recorder.IMFMediaBuffer data = null;
                    try
                    {
                        sample.ConvertToContiguousBuffer(out data);
                        IntPtr p;
                        data.Lock(out p, IntPtr.Zero, IntPtr.Zero);
                        int y;
                        try { y = Marshal.ReadByte(p, 10); }
                        finally { data.Unlock(); }
                        // Some Windows encoders repeat frames to maintain the requested 30 fps.
                        low=Math.Min(low,y); high=Math.Max(high,y);
                        if ((reference && (time < 5990000 ? y < 180 : y > 70)) || time <= previous || (count == 0 && time != 0))
                            throw new Exception("MP4 decoded frame " + count + " has luma " + y + " at " + time);
                        previous = time;
                        count++;
                    }
                    finally
                    {
                        if (data != null) Marshal.ReleaseComObject(data);
                        Marshal.ReleaseComObject(sample);
                    }
                }
                if(reference) {
                    if (count < 12 || previous < 10990000 || previous > 12000000) throw new Exception("MP4 decoded " + count + " frames");
                } else {
                    Console.WriteLine("MP4 frames={0} last={1:F2}s luma={2}-{3}",count,previous/1e7,low,high);
                    if(count<60||previous<95000000||previous>128000000||high-low<100) throw new Exception("Live video is static or mistimed");
                }
            }
            finally
            {
                if (reader != null) Marshal.ReleaseComObject(reader);
                if (format != null) Marshal.ReleaseComObject(format);
                Recorder.MFShutdown();
            }
        }
    }
}
