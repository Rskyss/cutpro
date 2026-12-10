using System;
using System.Drawing;
using System.Windows.Media.Imaging;

namespace CutPro
{
    internal static class ScrollTests
    {
        private static void Check(bool pass, string message)
        {
            if (!pass) throw new Exception("Scroll: " + message);
        }

        // A document with 13 fixed header rows and 9 fixed footer rows.
        private static Bitmap Page(int offset, bool blank = false)
        {
            Bitmap page = new Bitmap(135, 180);
            for (int y = 0; y < 180; y++)
            {
                int row = y < 13 || y >= 171 ? 10000 + y : offset + y;
                Random random = new Random(row);
                for (int x = 0; x < 135; x++)
                    page.SetPixel(x, y, blank ? Color.White : Color.FromArgb(random.Next(1 << 24) | unchecked((int)0xff000000)));
            }
            return page;
        }

        public static void Run()
        {
            using (Bitmap paper = new Bitmap(320, 1000))
            using (Graphics g = Graphics.FromImage(paper))
            {
                g.Clear(Color.White);
                for (int i = 0; i < 48; i++)
                    g.DrawString("Line " + i + " / " + (i * 7879) + "  Sample page text", SystemFonts.DefaultFont, Brushes.Black, 20, 20 * i);
                using (Bitmap start = paper.Clone(new Rectangle(0, 0, 320, 400), paper.PixelFormat))
                using (Bitmap next = paper.Clone(new Rectangle(0, 91, 320, 400), paper.PixelFormat))
                using (Bitmap end = paper.Clone(new Rectangle(0, 260, 320, 400), paper.PixelFormat))
                {
                    foreach (Bitmap frame in new[] { start, next, end })
                        using (Graphics header = Graphics.FromImage(frame))
                            header.FillRectangle(Brushes.DarkSlateBlue, 0, 0, 320, 84);
                    Scroll.Stitcher text = new Scroll.Stitcher();
                    text.Append(start);
                    Check(text.Append(next) == Scroll.Result.Added && text.Height == 491, "repeated text lines");
                    Check(text.Append(end) == Scroll.Result.Added && text.Height == 660, "text with large header");
                    Check(text.Undo() && text.Append(next) == Scroll.Result.Still, "fixed header survives undo");
                }
            }
            using (Bitmap a = Page(0))
            using (Bitmap b = Page(69))
            using (Bitmap c = Page(150))
            using (Bitmap disconnected = Page(900))
            using (Bitmap blank = Page(0, true))
            using (Bitmap wrongSize = new Bitmap(134, 180))
            {
                Scroll.Stitcher s = new Scroll.Stitcher();
                Check(s.Append(a) == Scroll.Result.Added, "first frame");
                Check(s.Append(a) == Scroll.Result.Still, "duplicate");
                using (Bitmap animated = (Bitmap)a.Clone())
                using (Graphics icon = Graphics.FromImage(animated))
                {
                    icon.FillRectangle(Brushes.Orange, 20, 25, 23, 23);
                    Check(s.Append(animated) != Scroll.Result.Added, "animation without scrolling");
                }
                Check(s.Append(b) == Scroll.Result.Added && s.Height == 249, "overlap");
                Check(s.Append(a) != Scroll.Result.Added, "upward movement");
                Check(s.Append(disconnected) == Scroll.Result.Missed, "unrelated page");
                Check(s.Append(blank) != Scroll.Result.Added, "blank");
                Check(s.Append(wrongSize) != Scroll.Result.Added, "resized frame");
                Check(s.Append(c) == Scroll.Result.Added && s.Height == 330, "recover after missed frame");
                BitmapSource image = s.Compose();
                using (var stream = new System.IO.MemoryStream())
                {
                    PngBitmapEncoder encoder = new PngBitmapEncoder();
                    encoder.Frames.Add(BitmapFrame.Create(image));
                    encoder.Save(stream);
                    stream.Position = 0;
                    BitmapSource png = BitmapFrame.Create(stream);
                    Check(png.PixelWidth == 135 && png.PixelHeight == 330, "PNG round trip");
                }
                byte[] data = new byte[135 * 330 * 4];
                image.CopyPixels(data, 135 * 4, 0);
                for (int y = 0; y < 330; y++)
                {
                    Bitmap source = y < 171 ? a : y < 240 ? b : c;
                    int sourceY = y < 171 ? y : y < 240 ? y - 69 : y - 150;
                    for (int x = 0; x < 135; x++)
                        Check((BitConverter.ToInt32(data, (135*y+x)*4) & 0xffffff) ==
                              (source.GetPixel(x, sourceY).ToArgb() & 0xffffff), "pixel seam or fixed bars");
                }
                Check(s.Undo() && s.Height == 249, "undo");
                Check(s.Append(c) == Scroll.Result.Added && s.Height == 330, "undo restores reference");
                Check(s.Undo() && s.Undo() && !s.Undo() && s.Height == 180, "preserve first page");
                Scroll.Stitcher limited = new Scroll.Stitcher(200);
                limited.Append(a);
                Check(limited.Append(b) == Scroll.Result.Limit && limited.Height == 180, "height limit");
                Check(s.Preview().PixelHeight == 180, "preview follows undo");
                Rectangle area = new Rectangle(-1920, 0, 1920, 1024);
                Rectangle region = new Rectangle(-1500, 70, 1460, 920);
                Rectangle panel = Scroll.Place(area, region, new Size(280, 420));
                Check(area.Contains(panel) && !panel.IntersectsWith(region), "put controls on free side");
                Check(area.Contains(Scroll.Place(area, area, new Size(280, 420))), "full screen controls");
            }
            Console.WriteLine("PASS Scroll, stitching, fixed bars, recovery, preview and placement");
        }
    }
}
