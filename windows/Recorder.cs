using System;
using System.Diagnostics;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using PixelFormat = System.Drawing.Imaging.PixelFormat;
using D = System.Drawing;
using Forms = System.Windows.Forms;

namespace CutPro
{
    internal static class Recorder
    {
        internal interface IEncoder : IDisposable
        {
            // Media Foundation timestamps are measured in 100 ns ticks.
            void Write(D.Bitmap frame, long timestamp, long duration);
        }

        internal static IEncoder CreateEncoder(string path, D.Size size, bool gif)
        {
            if (gif) return new AnimatedGif(path, size);
            return new Mp4(path, size);
        }

        // GDI+ supplies palette quantization and LZW. Reuse each encoded image with
        // its own local palette so a long recording never holds a list of bitmaps.
        sealed class AnimatedGif : IEncoder
        {
            readonly BinaryWriter output;
            readonly MemoryStream scratch = new MemoryStream();

            public AnimatedGif(string path, D.Size size)
            {
                output = new BinaryWriter(File.Create(path));
                try
                {
                    output.Write(Encoding.ASCII.GetBytes("GIF89a"));
                    output.Write((ushort)size.Width);
                    output.Write((ushort)size.Height);
                    output.Write(new byte[] { 0x70, 0, 0, 0x21, 0xff, 11 });
                    output.Write(Encoding.ASCII.GetBytes("NETSCAPE2.0"));
                    output.Write(new byte[] { 3, 1, 0, 0, 0 });
                }
                catch { output.Dispose(); throw; }
            }

            public void Write(D.Bitmap frame, long timestamp, long duration)
            {
                scratch.SetLength(0);
                frame.Save(scratch, ImageFormat.Gif);
                byte[] bytes = scratch.GetBuffer();
                int tableBits = bytes[10] & 7;
                int paletteBytes = 3 * (2 << tableBits);
                int pos = 13 + paletteBytes;
                // Skip any GDI+ extension blocks before the image descriptor.
                while (bytes[pos] == 0x21)
                {
                    pos += 2;
                    while (bytes[pos] != 0) pos += bytes[pos] + 1;
                    pos++;
                }
                if ((bytes[10] & 128) == 0 || bytes[pos] != 0x2c || (bytes[pos + 9] & 128) != 0)
                    throw new InvalidDataException("无法读取 GIF 调色板。");
                long delay = (timestamp + duration) / 100000 - timestamp / 100000;
                output.Write(new byte[] { 0x21, 0xf9, 4, 4 });
                output.Write((ushort)Math.Min(65535, Math.Max(2, delay)));
                output.Write((ushort)0);
                output.Write(bytes, pos, 9);
                output.Write((byte)(128 | tableBits | (bytes[pos + 9] & 64)));
                output.Write(bytes, 13, paletteBytes);
                output.Write(bytes, pos + 10, (int)scratch.Length - pos - 11);
            }

            public void Dispose()
            {
                try { output.Write((byte)0x3b); }
                finally { scratch.Dispose(); output.Dispose(); }
            }
        }

        // The interface order follows mfobjects.h and mfreadwrite.h. Unused
        // methods occupy their native slots and are never invoked.
        [ComImport, Guid("44ae0fa8-ea31-4109-8d2e-4cae4997c555"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        internal interface IMFMediaType
        {
            void GetItem(); void GetItemType(); void CompareItem(); void Compare();
            void GetUINT32(); void GetUINT64(); void GetDouble(); void GetGUID();
            void GetStringLength(); void GetString(); void GetAllocatedString(); void GetBlobSize();
            void GetBlob(); void GetAllocatedBlob(); void GetUnknown(); void SetItem();
            void DeleteItem(); void DeleteAllItems();
            void SetUINT32([In, MarshalAs(UnmanagedType.LPStruct)] Guid key, int value);
            void SetUINT64([In, MarshalAs(UnmanagedType.LPStruct)] Guid key, long value);
            void SetDouble();
            void SetGUID([In, MarshalAs(UnmanagedType.LPStruct)] Guid key, [In, MarshalAs(UnmanagedType.LPStruct)] Guid value);
        }

        [ComImport, Guid("c40a00f2-b93a-4d80-ae8c-5a1c634f58e4"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        internal interface IMFSample
        {
            void GetItem(); void GetItemType(); void CompareItem(); void Compare();
            void GetUINT32(); void GetUINT64(); void GetDouble(); void GetGUID();
            void GetStringLength(); void GetString(); void GetAllocatedString(); void GetBlobSize();
            void GetBlob(); void GetAllocatedBlob(); void GetUnknown(); void SetItem();
            void DeleteItem(); void DeleteAllItems(); void SetUINT32(); void SetUINT64();
            void SetDouble(); void SetGUID(); void SetString(); void SetBlob(); void SetUnknown();
            void LockStore(); void UnlockStore(); void GetCount(); void GetItemByIndex(); void CopyAllItems();
            void GetSampleFlags(); void SetSampleFlags(); void GetSampleTime();
            void SetSampleTime(long timestamp);
            void GetSampleDuration();
            void SetSampleDuration(long duration);
            void GetBufferCount(); void GetBufferByIndex();
            void ConvertToContiguousBuffer(out IMFMediaBuffer buffer);
            void AddBuffer(IMFMediaBuffer buffer);
        }

        [ComImport, Guid("045fa593-8799-42b8-bc8d-8968c6453507"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        internal interface IMFMediaBuffer
        {
            void Lock(out IntPtr data, IntPtr capacity, IntPtr length);
            void Unlock(); void GetCurrentLength();
            void SetCurrentLength(int length);
        }

        [ComImport, Guid("3137f1cd-fe5e-4805-a5d8-fb477448cb3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IMFSinkWriter
        {
            void AddStream(IMFMediaType type, out int stream);
            void SetInputMediaType(int stream, IMFMediaType type, IntPtr parameters);
            void BeginWriting();
            void WriteSample(int stream, IMFSample sample);
            void SendStreamTick(); void PlaceMarker(); void NotifyEndOfSegment(); void Flush();
            void Finish();
        }

        [DllImport("mfplat.dll", PreserveSig = false)] internal static extern void MFStartup(int version, int flags);
        [DllImport("mfplat.dll", PreserveSig = false)] internal static extern void MFShutdown();
        [DllImport("mfplat.dll", PreserveSig = false)] static extern void MFCreateMediaType(out IMFMediaType type);
        [DllImport("mfplat.dll", PreserveSig = false)] static extern void MFCreateSample(out IMFSample sample);
        [DllImport("mfplat.dll", PreserveSig = false)] static extern void MFCreateMemoryBuffer(int size, out IMFMediaBuffer buffer);
        [DllImport("mfplat.dll", PreserveSig = false)] static extern void MFCopyImage(IntPtr dest, int destStride,
            IntPtr src, int srcStride, int widthBytes, int lines);
        [DllImport("mfreadwrite.dll", CharSet = CharSet.Unicode, ExactSpelling = true, PreserveSig = false)]
        static extern void MFCreateSinkWriterFromURL(string path, IntPtr byteStream, IntPtr attributes, out IMFSinkWriter writer);

        internal static IMFMediaType VideoType(string subtype)
        {
            IMFMediaType format;
            MFCreateMediaType(out format);
            try
            {
                const string suffix = "-0000-0010-8000-00aa00389b71";
                format.SetGUID(new Guid("48eba18e-f8c9-4687-bf11-0a74c9f96a8f"), new Guid("73646976" + suffix));
                format.SetGUID(new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"), new Guid(subtype + suffix));
                return format;
            }
            catch { Marshal.ReleaseComObject(format); throw; }
        }

        sealed class Mp4 : IEncoder
        {
            readonly IMFSinkWriter writer;
            readonly int stream;
            readonly D.Size size;

            static void SetDimensions(IMFMediaType type, D.Size size)
            {
                type.SetUINT64(new Guid("1652c33d-d6b2-4012-b834-72030849a37d"), ((long)size.Width << 32) | (uint)size.Height);
                type.SetUINT64(new Guid("c459a2e8-3d2c-4e44-b132-fee5156c7bb0"), (30L << 32) | 1);
                type.SetUINT64(new Guid("c6376a1e-8d0a-4027-be45-6d9a0ad39bb6"), (1L << 32) | 1);
                type.SetUINT32(new Guid("e2724bb8-e676-4806-b4b2-a8d6efb44ccd"), 2); // progressive
            }

            public Mp4(string path, D.Size size)
            {
                this.size = size;
                MFStartup(0x20070, 0);
                IMFMediaType input = null, output = null;
                try
                {
                    MFCreateSinkWriterFromURL(path, IntPtr.Zero, IntPtr.Zero, out writer);
                    output = VideoType("34363248"); // H264
                    SetDimensions(output, size);
                    output.SetUINT32(new Guid("20332624-fb0d-4d9e-bd0d-cbf6786c102e"), Math.Max(2500000, size.Width * size.Height * 4));
                    writer.AddStream(output, out stream);
                    input = VideoType("00000016"); // RGB32
                    SetDimensions(input, size);
                    input.SetUINT32(new Guid("644b4e48-1e02-4516-b0eb-c01ca9d49ac6"), size.Width * 4);
                    writer.SetInputMediaType(stream, input, IntPtr.Zero);
                    writer.BeginWriting();
                }
                catch
                {
                    if (writer != null) Marshal.ReleaseComObject(writer);
                    MFShutdown();
                    throw;
                }
                finally
                {
                    if (input != null) Marshal.ReleaseComObject(input);
                    if (output != null) Marshal.ReleaseComObject(output);
                }
            }

            public void Write(D.Bitmap frame, long timestamp, long duration)
            {
                int stride = size.Width * 4;
                int length = stride * size.Height;
                IMFMediaBuffer buffer;
                MFCreateMemoryBuffer(length, out buffer);
                IMFSample sample = null;
                try
                {
                    IntPtr dest;
                    buffer.Lock(out dest, IntPtr.Zero, IntPtr.Zero);
                    try
                    {
                        BitmapData pixels = frame.LockBits(new D.Rectangle(D.Point.Empty, size),
                            ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                        try { MFCopyImage(dest, stride, pixels.Scan0, pixels.Stride, stride, size.Height); }
                        finally { frame.UnlockBits(pixels); }
                    }
                    finally { buffer.Unlock(); }
                    buffer.SetCurrentLength(length);
                    MFCreateSample(out sample);
                    sample.AddBuffer(buffer);
                    sample.SetSampleTime(timestamp);
                    sample.SetSampleDuration(duration);
                    writer.WriteSample(stream, sample);
                }
                finally
                {
                    if (sample != null) Marshal.ReleaseComObject(sample);
                    Marshal.ReleaseComObject(buffer);
                }
            }

            public void Dispose()
            {
                try { writer.Finish(); }
                finally { Marshal.ReleaseComObject(writer); MFShutdown(); }
            }
        }
        internal static D.Size OutputSize(D.Size region, bool gif)
        {
            double factor = Math.Min(1, (gif ? 960.0 : 3840.0) / Math.Max(region.Width, region.Height));
            // The Windows H.264 transform needs at least 48 pixels per axis.
            // Limit rounded-up macroblocks to the count for a UHD picture.
            if (!gif) factor = Math.Min(factor, Math.Sqrt(3840.0 * 2160 / region.Width / region.Height));
            int minimum = gif ? 2 : 48;
            while (true)
            {
                int w = Math.Max(minimum, (int)(region.Width * factor) & ~1);
                int h = Math.Max(minimum, (int)(region.Height * factor) & ~1);
                if (gif || ((w + 15) / 16) * ((h + 15) / 16) <= 32400)
                    return new D.Size(w, h);
                factor *= 0.998;
            }
        }

        internal sealed class Session
        {
            readonly object gate = new object();
            readonly Stopwatch clock = new Stopwatch();
            bool paused, stopped;

            public TimeSpan Elapsed { get { lock (gate) return clock.Elapsed; } }

            public void Pause(bool value)
            {
                lock (gate)
                {
                    if (stopped) return;
                    paused = value;
                    if (paused) clock.Stop();
                    else clock.Start();
                    Monitor.PulseAll(gate);
                }
            }

            public void Stop()
            {
                lock (gate)
                {
                    stopped = true;
                    clock.Stop();
                    Monitor.PulseAll(gate);
                }
            }

            // Hold one frame until its actual duration is known. If capture or
            // encoding is slow, skip missed deadlines without speeding up playback.
            public void Record(string path, D.Size size, bool gif, Action<D.Bitmap> capture)
            {
                long period = TimeSpan.TicksPerSecond / (gif ? 12 : 30);
                using (var writer = CreateEncoder(path, size, gif))
                using (var frame = new D.Bitmap(size.Width, size.Height, PixelFormat.Format32bppRgb))
                {
                    long stamp = -1;
                    lock (gate) if (!paused && !stopped) clock.Start();
                    while (true)
                    {
                        long next;
                        lock (gate)
                        {
                            while (!stopped)
                            {
                                if (paused) { Monitor.Wait(gate); continue; }
                                long remaining = stamp + period - clock.Elapsed.Ticks;
                                if (stamp < 0 || remaining <= 0) break;
                                Monitor.Wait(gate, (int)((remaining + 9999) / 10000));
                            }
                            if (stopped) break;
                            next = stamp < 0 ? 0 : clock.Elapsed.Ticks;
                        }
                        if (stamp >= 0) writer.Write(frame, stamp, next - stamp);
                        lock (gate)
                        {
                            while (paused && !stopped) Monitor.Wait(gate);
                            if (stopped) return; // Last completed sample was already written.
                        }
                        capture(frame);
                        stamp = next;
                    }
                    if (stamp < 0) throw new InvalidOperationException("尚未录到画面，请重新录制。");
                    writer.Write(frame, stamp, Math.Max(period, Elapsed.Ticks - stamp));
                }
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        struct CursorInfo
        {
            public int size, flags;
            public IntPtr handle;
            public D.Point position;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct IconInfo
        {
            public int isIcon, x, y;
            public IntPtr mask, color;
        }
        [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CursorInfo ci);
        [DllImport("user32.dll")] static extern bool GetIconInfo(IntPtr handle, out IconInfo info);
        [DllImport("user32.dll")] static extern bool DrawIconEx(IntPtr dc, int x, int y, IntPtr cursor, int width, int height, int step, IntPtr brush, int flags);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr handle);
        [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(IntPtr handle, uint affinity);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr handle, IntPtr after, int x, int y, int w, int h, int flags);

        static void DrawCursor(D.Graphics canvas, D.Rectangle region)
        {
            var ci = new CursorInfo { size = Marshal.SizeOf(typeof(CursorInfo)) };
            IconInfo icon;
            if (!GetCursorInfo(ref ci) || ci.flags != 1 || !GetIconInfo(ci.handle, out icon)) return;
            try
            {
                IntPtr dc = canvas.GetHdc();
                try
                {
                    DrawIconEx(dc, ci.position.X - region.X - icon.x, ci.position.Y - region.Y - icon.y,
                        ci.handle, 0, 0, 0, IntPtr.Zero, 3);
                }
                finally { canvas.ReleaseHdc(dc); }
            }
            finally
            {
                if (icon.mask != IntPtr.Zero) DeleteObject(icon.mask);
                if (icon.color != IntPtr.Zero) DeleteObject(icon.color);
            }
        }

        static void Capture(Session session, D.Rectangle region, bool gif, bool cursor, string path)
        {
            var size = OutputSize(region.Size, gif);
            using (var raw = size == region.Size ? null : new D.Bitmap(region.Width, region.Height, PixelFormat.Format32bppRgb))
            {
                session.Record(path, size, gif, delegate(D.Bitmap frame)
                {
                    using (var canvas = D.Graphics.FromImage(raw ?? frame))
                    {
                        canvas.CopyFromScreen(region.Location, D.Point.Empty, region.Size, D.CopyPixelOperation.SourceCopy);
                        if (cursor) DrawCursor(canvas, region);
                    }
                    if (raw != null)
                    {
                        using (var canvas = D.Graphics.FromImage(frame))
                        {
                            canvas.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBilinear;
                            double scale = Math.Min(1, Math.Min((double)size.Width / raw.Width, (double)size.Height / raw.Height));
                            int w = Math.Max(1, (int)Math.Round(raw.Width * scale));
                            int h = Math.Max(1, (int)Math.Round(raw.Height * scale));
                            canvas.Clear(D.Color.Black);
                            canvas.DrawImage(raw, new D.Rectangle((size.Width - w) / 2, (size.Height - h) / 2, w, h));
                        }
                    }
                });
            }
        }
        static ControlBar active;
        public static bool IsBusy { get { return active != null && active.Busy; } }

        public static void Start(D.Rectangle physicalScreenRegion)
        {
            Start(physicalScreenRegion, Environment.GetFolderPath(Environment.SpecialFolder.MyVideos));
        }

        public static void Start(D.Rectangle physicalScreenRegion, string saveDirectory)
        {
            if (active != null) { active.Activate(); return; }
            if (physicalScreenRegion.Width <= 0 || physicalScreenRegion.Height <= 0) return;
            active = new ControlBar(physicalScreenRegion, saveDirectory);
            active.Show();
        }

        // A hollow native window keeps the entire selection available for interaction.
        sealed class Outline : Forms.Form
        {
            protected override bool ShowWithoutActivation { get { return true; } }
            protected override Forms.CreateParams CreateParams
            {
                get
                {
                    var p = base.CreateParams;
                    p.ExStyle |= 0x08000000 | 0x80 | 0x20; // no activate, tool window, transparent
                    return p;
                }
            }
            public Outline(D.Rectangle region)
            {
                AutoScaleMode = Forms.AutoScaleMode.None;
                StartPosition = Forms.FormStartPosition.Manual;
                ShowInTaskbar = false;
                TopMost = true;
                FormBorderStyle = Forms.FormBorderStyle.None;
                BackColor = D.Color.DeepSkyBlue;
                Bounds = D.Rectangle.Inflate(region, 2, 2);
                var rim = new D.Region(ClientRectangle);
                rim.Exclude(new D.Rectangle(2, 2, region.Width, region.Height));
                Region = rim;
            }
        }

        sealed class ControlBar : Window
        {
            readonly D.Rectangle region;
            readonly string folder;
            readonly Outline outline;
            readonly StackPanel row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
            readonly Session session = new Session();
            bool gif, cursor = true, paused, busy, saving, excluded;
            volatile bool discard;
            public bool Busy { get { return busy; } }
            TextBlock elapsed;
            const string Gray = "#393C44", Red = "#DE3D48";
            static string Blue {get{return Prefs.ButtonColor;}}

            public ControlBar(D.Rectangle selection, string directory)
            {
                region = selection;
                folder = string.IsNullOrWhiteSpace(directory) ? Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory) : directory;
                Title = "CutPro · 区域录制";
                FontFamily = new FontFamily("Microsoft YaHei UI");
                FontSize = 12;
                Foreground = Brushes.White;
                Background = Paint("#202228");
                WindowStyle = WindowStyle.None;
                ResizeMode = ResizeMode.NoResize;
                ShowInTaskbar = false;
                Topmost = true;
                SizeToContent = SizeToContent.WidthAndHeight;
                Content = new Border { Child = row, Padding = new Thickness(8, 9, 8, 9), BorderBrush = Paint("#52545B"), BorderThickness = new Thickness(1) };
                outline = new Outline(region);
                Loaded += delegate
                {
                    outline.Show();
                    excluded = Environment.OSVersion.Version.Build >= 19041 &&
                        SetWindowDisplayAffinity(new WindowInteropHelper(this).Handle, 0x11);
                    PositionBar();
                    Activate();
                };
                MouseLeftButtonDown += delegate { if (Mouse.LeftButton == MouseButtonState.Pressed) DragMove(); };
                PreviewKeyDown += delegate(object sender, KeyEventArgs e)
                {
                    if (e.Key == Key.Escape) { e.Handled = true; Close(); }
                };
                Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e)
                {
                    if (!busy) return;
                    e.Cancel = true;
                    if (!saving) End(true);
                };
                Closed += delegate { timer.Stop(); outline.Dispose(); active = null; };
                timer.Tick += delegate
                {
                    var t = session.Elapsed;
                    elapsed.Text = string.Format("{0:00}:{1:00}", (int)t.TotalMinutes, t.Seconds);
                };
                Ready();
            }

            void PositionBar()
            {
                var area = Forms.Screen.FromRectangle(region).WorkingArea;
                var matrix = PresentationSource.FromVisual(this).CompositionTarget.TransformToDevice;
                int w = (int)Math.Ceiling(ActualWidth * matrix.M11), h = (int)Math.Ceiling(ActualHeight * matrix.M22);
                int x = Math.Max(area.Left, Math.Min(area.Right - w, region.Left + (region.Width - w) / 2));
                int y = region.Bottom + 12;
                if (y + h > area.Bottom) y = region.Top - h - 12;
                if (y < area.Top) y = area.Bottom - h - 12;
                SetWindowPos(new WindowInteropHelper(this).Handle, IntPtr.Zero, x, y, 0, 0, 0x15);
            }

            static Brush Paint(string color) { return new SolidColorBrush((Color)ColorConverter.ConvertFromString(color)); }

            TextBlock Label(string text, int width, string color)
            {
                var label = new TextBlock
                {
                    Text = text, Width = width, TextAlignment = TextAlignment.Center,
                    TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Paint(color),
                    VerticalAlignment = VerticalAlignment.Center
                };
                row.Children.Add(label);
                return label;
            }

            Button Add(string text, string color, int width, Action click)
            {
                var button = new Button
                {
                    Content = text, Width = width, Height = 30, Margin = new Thickness(3, 0, 3, 0),
                    Background = Paint(color), Foreground = Brushes.White, Cursor = Cursors.Hand,
                    FontWeight = FontWeights.SemiBold
                };
                var border = new FrameworkElementFactory(typeof(Border));
                border.SetValue(Border.CornerRadiusProperty, new CornerRadius(6));
                border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(BackgroundProperty));
                var content = new FrameworkElementFactory(typeof(ContentPresenter));
                content.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
                content.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center);
                border.AppendChild(content);
                button.Template = new ControlTemplate(typeof(Button)) { VisualTree = border };
                button.MouseEnter += delegate { button.Opacity = .78; };
                button.MouseLeave += delegate { button.Opacity = 1; };
                button.Click += delegate { click(); };
                row.Children.Add(button);
                return button;
            }

            void Ready()
            {
                row.Children.Clear();
                Add("MP4", gif ? Gray : Blue, 46, delegate { gif = false; Ready(); });
                Add("GIF", gif ? Blue : Gray, 42, delegate { gif = true; Ready(); });
                Add(cursor ? "指针 开" : "指针 关", cursor ? Blue : Gray, 62, delegate { cursor = !cursor; Ready(); })
                    .ToolTip = "录制鼠标指针";
                D.Size target = OutputSize(region.Size, gif);
                Label(target.Width + " × " + target.Height, 90, "#D7D8DF").ToolTip = "输出尺寸";
                Add("●  开始录制", Red, 92, Begin);
                Add("×", Gray, 28, Close).ToolTip = "关闭 (Esc)";
            }

            void Begin()
            {
                if (!excluded && MessageBox.Show(this, "当前系统无法隐藏录制控制条。请把控制条移出选区后再开始。继续录制吗？",
                    "CutPro", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
                busy = true;
                Running();
                timer.Start();
                var thread = new Thread(Encode) { Name = "CutPro recording", IsBackground = true };
                thread.SetApartmentState(ApartmentState.MTA);
                thread.Start();
            }

            void Running()
            {
                row.Children.Clear();
                outline.BackColor = paused ? D.Color.Orange : D.Color.FromArgb(235, 70, 75);
                Label(paused ? "Ⅱ" : "●", 22, paused ? "#FFC157" : "#FF5861");
                elapsed = Label(elapsed == null ? "00:00" : elapsed.Text, 68, "#FFFFFF");
                elapsed.FontFamily = new FontFamily("Consolas");
                elapsed.FontSize = 16;
                Label(gif ? "GIF" : "MP4", 68, "#CBCCD3");
                Add(paused ? "继续" : "暂停", Gray, 66, delegate { paused = !paused; session.Pause(paused); Running(); });
                Add("■  完成", Blue, 88, delegate { End(false); });
                Add("放弃", Gray, 54, Close);
            }

            void End(bool cancel)
            {
                discard = cancel;
                saving = true;
                timer.Stop();
                session.Stop();
                outline.Hide();
                row.Children.Clear();
                Label(cancel ? "正在取消…" : gif ? "正在生成 GIF 动图…" : "正在保存视频…", 394, "#FFFFFF").Height = 30;
            }

            void Encode()
            {
                string temporary = null, saved = null;
                Exception failure = null;
                try
                {
                    Directory.CreateDirectory(folder);
                    string ext = gif ? ".gif" : ".mp4";
                    temporary = Path.Combine(folder, ".CutPro-" + Guid.NewGuid().ToString("N") + ext);
                    Capture(session, region, gif, cursor, temporary);
                    if (!discard)
                    {
                        string name = (gif ? "CutPro_GIF_" : "CutPro_Rec_") + DateTime.Now.ToString("yyyyMMdd_HHmmss_fff") + ext;
                        saved = Path.Combine(folder, name);
                        File.Move(temporary, saved);
                        temporary = null;
                    }
                }
                catch (Exception error) { failure = error; }
                finally
                {
                    if (temporary != null)
                    {
                        try { File.Delete(temporary); }
                        catch (Exception error) { failure = error; discard = false; }
                    }
                }
                Dispatcher.BeginInvoke(new Action(delegate { Finished(saved, failure); }));
            }

            void Finished(string path, Exception error)
            {
                timer.Stop();
                busy = false;
                outline.Hide();
                if (discard) { Close(); return; }
                if (error != null)
                {
                    MessageBox.Show(this, "录制未完成。" + Environment.NewLine + error.Message +
                        (gif ? "" : Environment.NewLine + "请检查保存目录和 Windows 媒体功能，或尝试 GIF。"),
                        Title, MessageBoxButton.OK, MessageBoxImage.Warning);
                    Close();
                    return;
                }
                row.Children.Clear();
                var status = Label("", 208, "#D8F6DE");
                status.ToolTip = path;
                Action copy = delegate
                {
                    try
                    {
                        Clipboard.SetFileDropList(new System.Collections.Specialized.StringCollection { path });
                        status.Text = "已保存并复制  ·  " + Path.GetFileName(path);
                    }
                    catch (ExternalException) { status.Text = "已保存，剪贴板正忙"; }
                };
                copy();
                Add("显示", Gray, 62, delegate
                {
                    try { Process.Start("explorer.exe", "/select,\"" + path + "\""); }
                    catch (Exception e) { MessageBox.Show(this, path + Environment.NewLine + e.Message); }
                });
                Add("复制", Blue, 62, copy);
                Add("×", Gray, 28, Close);
            }
        }
    }
}
