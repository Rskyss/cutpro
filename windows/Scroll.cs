using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Drawing = System.Drawing;
using Imaging = System.Drawing.Imaging;

namespace CutPro
{
    internal static class Scroll
    {
        internal enum Result { Added, Still, Missed, Limit }
        internal static Drawing.Rectangle Place(Drawing.Rectangle area, Drawing.Rectangle region, Drawing.Size size)
        {
            int right = Math.Max(area.Left, area.Right - size.Width - 10);
            int bottom = Math.Max(area.Top, area.Bottom - size.Height - 10);
            int x = Math.Max(area.Left, Math.Min(right, region.Left));
            int y = Math.Max(area.Top, Math.Min(bottom, region.Top));
            Drawing.Rectangle best = new Drawing.Rectangle(right, y, size.Width, size.Height);
            foreach (Drawing.Point p in new[] {
                new Drawing.Point(region.Right + 10, y), new Drawing.Point(region.Left - 10 - size.Width, y),
                new Drawing.Point(x, region.Bottom + 10), new Drawing.Point(x, region.Top - 10 - size.Height) })
            {
                Drawing.Rectangle candidate = new Drawing.Rectangle(p, size);
                if (area.Contains(candidate)) return candidate;
            }
            return best;
        }

        private static PanelWindow active;
        public static void Start(Drawing.Rectangle physicalScreenRegion)
        {
            if (active != null) { active.Activate(); return; }
            if (physicalScreenRegion.Width < 32 || physicalScreenRegion.Height < 32 ||
                (long)physicalScreenRegion.Width * physicalScreenRegion.Height > 40000000)
            {
                MessageBox.Show("请框选至少 32 × 32 像素、最多 4000 万像素的滚动区域。", "CutPro");
                return;
            }
            active = new PanelWindow(physicalScreenRegion);
            active.Closed += delegate { active = null; };
            active.Show();
        }

        private sealed class PanelWindow : Window
        {
            [DllImport("user32.dll")] private static extern bool SetWindowDisplayAffinity(IntPtr h, uint affinity);
            [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, int flags);
            [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out Bounds bounds);
            [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr h, int command);
            [DllImport("dwmapi.dll")] private static extern int DwmFlush();
            [StructLayout(LayoutKind.Sequential)]
            private struct Bounds { public int Left, Top, Right, Bottom; }

            private readonly Drawing.Rectangle region;
            private readonly Stitcher document = new Stitcher();
            private readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(180) };
            private readonly Image preview = new Image { Stretch = Stretch.Uniform, Height = 202 };
            private readonly TextBlock info = new TextBlock { Margin = new Thickness(0, 8, 0, 5) };
            private readonly TextBlock status = new TextBlock { TextWrapping = TextWrapping.Wrap, Height = 40 };
            private readonly Button undo, pause, save, copy;
            private IntPtr handle;
            private bool excluded;

            private static SolidColorBrush Ink(byte r, byte g, byte b)
            {
                return new SolidColorBrush(Color.FromRgb(r, g, b));
            }

            private static Button ControlButton(string label, Action click)
            {
                Button b = new Button { Content = label, Foreground = Brushes.White, Background = Ink(50, 56, 69),
                    Margin = new Thickness(2), Height = 30, BorderThickness = new Thickness(0), Cursor = Cursors.Hand };
                b.Click += delegate { click(); };
                return b;
            }

            public PanelWindow(Drawing.Rectangle area)
            {
                region = area;
                Title = "CutPro · 滚动截图";
                WindowStyle = WindowStyle.None;
                ResizeMode = ResizeMode.NoResize;
                Topmost = true;
                ShowActivated = false;
                ShowInTaskbar = false;
                Width = 272;
                SizeToContent = SizeToContent.Height;
                Background = Ink(29, 32, 40);
                Foreground = Brushes.White;
                FontFamily = new FontFamily("Microsoft YaHei UI");
                FontSize = 13;
                StackPanel stack = new StackPanel { Margin = new Thickness(12) };
                Content = stack;
                TextBlock title = new TextBlock { Text = "滚动截图", FontWeight = FontWeights.Bold, FontSize = 15,
                    Padding = new Thickness(0, 0, 0, 10), Cursor = Cursors.SizeAll, Background = Brushes.Transparent };
                title.MouseLeftButtonDown += delegate { if (Mouse.LeftButton == MouseButtonState.Pressed) DragMove(); };
                stack.Children.Add(title);
                stack.Children.Add(new Border { Background = Ink(15, 17, 21), Child = preview });
                stack.Children.Add(info);
                status.Foreground = Ink(170, 197, 233);
                stack.Children.Add(status);
                var actions = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2 };
                undo = ControlButton("撤销上一段", delegate {
                    if (document.Undo()) { RefreshPreview(); Stop("已撤销，请回滚到接缝附近再继续。"); }
                });
                pause = ControlButton("暂停", delegate {
                    if (timer.IsEnabled) Stop("已暂停");
                    else Resume();
                });
                save = ControlButton("保存 PNG", delegate { Export(false); });
                copy = ControlButton("复制长图", delegate { Export(true); });
                copy.Background = (Brush)new BrushConverter().ConvertFromString(Prefs.ButtonColor);
                undo.IsEnabled = save.IsEnabled = copy.IsEnabled = false;
                foreach (Button b in new[] { undo, pause, save, copy }) actions.Children.Add(b);
                stack.Children.Add(actions);
                stack.Children.Add(ControlButton("取消", Close));
                KeyDown += delegate(object sender, KeyEventArgs e) { if (e.Key == Key.Escape) Close(); };
                timer.Tick += delegate { Capture(); };
                Closed += delegate { timer.Stop(); };
                Loaded += delegate {
                    handle = new WindowInteropHelper(this).Handle;
                    excluded = Environment.OSVersion.Version.Build >= 19041 && SetWindowDisplayAffinity(handle, 0x11);
                    Bounds box;
                    if (GetWindowRect(handle, out box))
                    {
                        var work = System.Windows.Forms.Screen.FromRectangle(region).WorkingArea;
                        var pos = Place(work, region, new Drawing.Size(box.Right-box.Left, box.Bottom-box.Top));
                        SetWindowPos(handle, IntPtr.Zero, pos.Left, pos.Top, 0, 0, 0x15);
                    }
                    Resume();
                    Capture();
                };
            }

            private void Stop(string message)
            {
                timer.Stop();
                pause.Content = "继续";
                status.Text = message;
            }

            private void Resume()
            {
                pause.Content = "暂停";
                status.Text = "请在选区内缓慢向下滚动";
                timer.Start();
            }

            private void RefreshPreview()
            {
                preview.Source = document.Preview();
                info.Text = string.Format("{0} × {1} 像素    ·    {2} 段", region.Width, document.Height, document.Count);
                undo.IsEnabled = document.Count > 1;
                save.IsEnabled = copy.IsEnabled = true;
            }

            private void Capture()
            {
                try
                {
                    using (var frame = new Drawing.Bitmap(region.Width, region.Height, Imaging.PixelFormat.Format32bppRgb))
                    {
                        Bounds box;
                        bool hide = !excluded && (!GetWindowRect(handle, out box) ||
                            Drawing.Rectangle.FromLTRB(box.Left, box.Top, box.Right, box.Bottom).IntersectsWith(region));
                        using (Drawing.Graphics g = Drawing.Graphics.FromImage(frame))
                        {
                            try
                            {
                                if (hide) { ShowWindow(handle, 0); DwmFlush(); }
                                g.CopyFromScreen(region.Location, Drawing.Point.Empty, region.Size);
                            }
                            finally { if (hide) ShowWindow(handle, 4); }
                        }
                        switch (document.Append(frame))
                        {
                            case Result.Added:
                                RefreshPreview();
                                status.Text = "请在选区内缓慢向下滚动";
                                break;
                            case Result.Missed: status.Text = "未找到重叠区域，请稍向上回滚。"; break;
                            case Result.Limit: Stop("已达长图上限，请保存或复制。"); break;
                            case Result.Still: status.Text = "等待向下滚动…"; break;
                        }
                    }
                }
                catch (Exception ex) { Stop("截图暂停，请重试。" + ex.Message); }
            }

            private void Export(bool toClipboard)
            {
                Stop("已暂停");
                try
                {
                    if (toClipboard) Clipboard.SetImage(document.Compose());
                    else
                    {
                        var dialog = new Microsoft.Win32.SaveFileDialog { Filter = "PNG 图像|*.png", InitialDirectory=Prefs.Folder,
                            FileName = "CutPro-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".png" };
                        if (dialog.ShowDialog(this) != true) return;
                        var encoder = new PngBitmapEncoder();
                        encoder.Frames.Add(BitmapFrame.Create(document.Compose()));
                        using (var output = dialog.OpenFile()) encoder.Save(output);
                    }
                    Close();
                }
                catch (Exception ex) { MessageBox.Show(this, ex.Message, "导出失败，长图仍保留"); }
            }
        }

        internal sealed class Stitcher
        {
            // Keep only newly exposed rows. The first frame also owns the fixed footer.
            private readonly List<byte[]> strips = new List<byte[]>();
            private readonly int heightCap;
            private int width, rows, header, footer;
            private byte[] reference;
            private const int Columns = 72;
            public int Height { get; private set; }
            public int Count { get { return strips.Count; } }
            public Stitcher(int maxRows = 64000) { heightCap = maxRows; }

            private void Sample(byte[] pixels, int offset, byte[] samples, int y)
            {
                for (int x = 0; x < Columns; x++)
                {
                    // Leave a narrow margin for scrollbars.
                    int i = offset + 4 * ((x + 2) * width / (Columns + 4));
                    samples[y * Columns + x] = (byte)((pixels[i] + 2 * pixels[i+1] + pixels[i+2]) / 4);
                }
            }

            private static int Distance(byte[] a, int ay, byte[] b, int by)
            {
                int error = 0;
                for (int x = 0; x < Columns; x++)
                    error += Math.Abs(a[ay*Columns+x] - b[by*Columns+x]);
                return error;
            }

            private int Match(byte[] next, out int bottom)
            {
                bottom = footer;
                int changed = 0;
                for (int y = 0; y < rows; y++)
                    if (Distance(reference, y, next, y) > Columns * 2) changed++;
                if (changed < Math.Max(4, rows / 40)) return 0;

                int top = 0;
                while (top < rows / 4 && Distance(reference, top, next, top) < Columns) top++;
                if (Count == 1)
                    while (bottom < rows / 5 && Distance(reference, rows-1-bottom, next, rows-1-bottom) < Columns)
                        bottom++;

                // Compare on vertical edges, so blank space cannot turn a mismatch into a match.
                double best = 0.14, runnerUp = double.MaxValue;
                int shift = -1;
                int max = rows - top - bottom - Math.Max(16, rows / 5);
                for (int d = 2; d <= max; d++)
                {
                    int error = 0, energy = 0, active = 0;
                    int step = Math.Max(1, (rows - bottom - d - top) / 100);
                    for (int y = top + 1; y < rows - bottom - d; y += step)
                    {
                        int a = (y + d) * Columns, b = y * Columns;
                        int rowEnergy = 0;
                        for (int x = 0; x < Columns; x++)
                        {
                            int edge = Math.Max(Math.Abs(reference[a+x] - reference[a+x-Columns]),
                                                Math.Abs(next[b+x] - next[b+x-Columns]));
                            if (edge < 8) continue;
                            rowEnergy += edge;
                            error += Math.Min(80, Math.Abs(reference[a+x] - next[b+x]));
                        }
                        if (rowEnergy > Columns) active++;
                        energy += rowEnergy;
                    }
                    if (active < 5) continue;
                    double score = (double)error / energy;
                    if (score < best)
                    {
                        runnerUp = best;
                        best = score;
                        shift = d;
                    }
                    else runnerUp = Math.Min(runnerUp, score);
                }
                // Refuse repetitive patterns with two equally plausible offsets.
                if (shift < 0 || runnerUp < best + 0.012) return -1;
                if (Count == 1)
                {
                    header = top;
                    // Unchanged blank rows just above a footer can belong to the page.
                    while (bottom > 0 && Distance(reference, rows-bottom, next, rows-bottom-shift) < Columns)
                        bottom--;
                }
                return shift;
            }

            public Result Append(Drawing.Bitmap frame)
            {
                if (Count == 0) { width = frame.Width; rows = frame.Height; }
                if (width != frame.Width || rows != frame.Height || rows < 32 || width < 32) return Result.Missed;
                int limit = Math.Min(heightCap, 40000000 / width);
                if (rows > limit || Height >= limit || Count >= 1500) return Result.Limit;
                int stride = width * 4;
                Drawing.Rectangle area = new Drawing.Rectangle(0, 0, width, rows);
                Imaging.BitmapData bits = frame.LockBits(area, Imaging.ImageLockMode.ReadOnly, Imaging.PixelFormat.Format32bppRgb);
                try
                {
                    byte[] next = new byte[rows * Columns], line = new byte[stride];
                    for (int y = 0; y < rows; y++)
                    {
                        Marshal.Copy(IntPtr.Add(bits.Scan0, y * bits.Stride), line, 0, stride);
                        Sample(line, 0, next, y);
                    }
                    int bottom = 0;
                    int added = Count == 0 ? rows : Match(next, out bottom);
                    if (added < 0) return Result.Missed;
                    if (added == 0) return Result.Still;
                    if (Height + added > limit) return Result.Limit;
                    byte[] strip = new byte[added * stride];
                    for (int y = 0; y < added; y++)
                        Marshal.Copy(IntPtr.Add(bits.Scan0, (rows-bottom-added+y)*bits.Stride), strip, y*stride, stride);
                    strips.Add(strip);
                    footer = bottom;
                    reference = next;
                    Height += added;
                    return Result.Added;
                }
                finally { frame.UnlockBits(bits); }
            }

            // Shared traversal for preview, undo and final composition. No full-height
            // intermediate canvas is needed while scrolling.
            private void Visit(Action<byte[], int, int> visit)
            {
                int stride = width * 4, y = 0;
                for (int i = 0; i < Count; i++)
                {
                    int n = strips[i].Length / stride - (i == 0 ? footer : 0);
                    for (int j = 0; j < n; j++) visit(strips[i], j * stride, y++);
                }
                for (int j = rows - footer; j < rows; j++) visit(strips[0], j * stride, y++);
            }

            public bool Undo()
            {
                if (Count <= 1) return false;
                Height -= strips[Count-1].Length / (4 * width);
                strips.RemoveAt(Count-1);
                if (Count == 1) header = footer = 0;
                Visit(delegate(byte[] data, int offset, int y)
                {
                    if (y < header) Sample(data, offset, reference, y);
                    if (y >= Height - rows + header) Sample(data, offset, reference, y - Height + rows);
                });
                return true;
            }

            public BitmapSource Preview()
            {
                double scale = Math.Min(1, Math.Min(340.0 / width, 440.0 / Height));
                int w = Math.Max(1, (int)(width * scale)), h = Math.Max(1, (int)(Height * scale));
                byte[] pixels = new byte[w * h * 4];
                int row = 0;
                Visit(delegate(byte[] data, int offset, int y)
                {
                    if (row == h || y < row * Height / h) return;
                    for (int x = 0; x < w; x++)
                        Buffer.BlockCopy(data, offset + 4 * (x * width / w), pixels, (row*w+x)*4, 4);
                    row++;
                });
                return BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgr32, null, pixels, w*4);
            }

            public BitmapSource Compose()
            {
                WriteableBitmap result = new WriteableBitmap(width, Height, 96, 96, PixelFormats.Bgr32, null);
                int y = 0, stride = width * 4;
                for (int i = 0; i < Count; i++)
                {
                    int n = strips[i].Length / stride - (i == 0 ? footer : 0);
                    result.WritePixels(new Int32Rect(0, y, width, n), strips[i], stride, 0);
                    y += n;
                }
                if (footer > 0)
                    result.WritePixels(new Int32Rect(0, y, width, footer), strips[0], stride, (rows-footer)*stride);
                result.Freeze();
                return result;
            }
        }
    }
}
