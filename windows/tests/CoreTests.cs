using System;
using System.Drawing;
using System.Windows.Forms;
namespace CutPro {
static class CoreTests {
    static void Check(bool ok, string name) {
        if (!ok) throw new Exception(name);
        Console.WriteLine("PASS " + name);
    }
    [STAThread] public static void Main() {
        Check(Geo.Box(new Point(40,20),new Point(0,3)) == new Rectangle(0,3,40,17),"reverse drag");
        Check(Geo.Fit(new Rectangle(-99,80,30,40),new Rectangle(-60,0,90,100)) == new Rectangle(-60,60,30,40),"negative screen origin");
        Check(Geo.Resize(new Rectangle(5,10,50,30),0,new Point(15,20)) == new Rectangle(15,20,40,20),"resize top left");
        Check(Hotkey.Valid(Keys.F8) && !Hotkey.Valid(Keys.A) && Hotkey.Valid(Keys.Control|Keys.Alt|Keys.A),"hotkey guard");
        Check(Hotkey.Label(Keys.Control|Keys.Alt|Keys.A)=="Ctrl+Alt+A","shortcut label");
        using(var screen=new Bitmap(40,40,System.Drawing.Imaging.PixelFormat.Format32bppRgb)) {
            using(var g=Graphics.FromImage(screen)) g.Clear(Color.MediumSeaGreen);
            using(var cropped=new DrawingDoc(screen).Export(new Rectangle(5,5,15,20)))
            using(var bytes=new System.IO.MemoryStream()) {
                cropped.Save(bytes,System.Drawing.Imaging.ImageFormat.Png);
                bytes.Position=0;
                using(var decoded=new Bitmap(bytes))
                    Check(decoded.GetPixel(8,8).ToArgb()==Color.MediumSeaGreen.ToArgb(),"opaque desktop PNG round trip");
            }
        }
        using(var src = new Bitmap(130,90)) {
            using(var g=Graphics.FromImage(src)) g.Clear(Color.White);
            var doc = new DrawingDoc(src);
            var rect = new Mark(0,new Point(20,20),Color.Red,4);
            rect.End(new Point(60,60)); doc.Items.Add(rect);
            Check(rect.Hit(new Point(20,40)) && !rect.Hit(new Point(100,5)),"annotation hit test");
            using(var result=doc.Export(new Rectangle(10,10,60,60))) {
                Check(result.Width==60 && result.GetPixel(10,25).G==0 && result.GetPixel(25,25).G==255,"crop and render");
                Check(src.GetPixel(20,35).G==255,"non-destructive edits");
            }
            rect.Move(8,-2);
            Check(rect.Bounds==new Rectangle(28,18,40,40),"move");
            for(int i=1;i<7;i++){
                var m=new Mark(i,new Point(60,25),Color.Blue,3);
                m.Text="测"; m.End(new Point(85,65)); doc.Items.Add(m);
            }
            using(var all=doc.Export(new Rectangle(0,0,130,90)))
                Check(all.GetPixel(60,25).ToArgb()!=Color.White.ToArgb(),"render seven tools");
            src.SetPixel(36,36,Color.Black);
            doc.Items.Clear();
            var mask=new Mark(4,new Point(36,36),Color.Black,4);
            doc.Items.Add(mask);
            using(var redacted=doc.Export(new Rectangle(0,0,90,80)))
                Check(redacted.GetPixel(36,36).R>100,"mosaic obscures isolated pixel");
        }
    }
}
}
