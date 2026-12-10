using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Media.Imaging;

namespace CutPro {
static class Stress {
    [DllImport("user32.dll")] static extern int GetGuiResources(IntPtr process,int kind);
    static readonly Process Proc=Process.GetCurrentProcess();
    static readonly Stopwatch Clock=Stopwatch.StartNew();
    static void Status(string title) {
        Proc.Refresh();
        Console.WriteLine("{0} | {1:F2}s | working={2}MiB peak={3}MiB GDI={4} USER={5} handles={6}",title,Clock.Elapsed.TotalSeconds,
            Proc.WorkingSet64>>20,Proc.PeakWorkingSet64>>20,GetGuiResources(Proc.Handle,0),GetGuiResources(Proc.Handle,1),Proc.HandleCount);
    }
    static void Check(bool ok,string name){if(!ok)throw new Exception(name);}
    static void Edit() {
        using(var src=new Bitmap(3840,2160,PixelFormat.Format32bppRgb)){
            using(var g=Graphics.FromImage(src))g.Clear(Color.AliceBlue);
            var doc=new DrawingDoc(src);
            for(int i=0;i<70;i++){
                int x=60+(i%10)*174,y=60+(i/10)*120;
                var m=new Mark(i%7,new Point(x,y),Color.DarkRed,4);
                m.Text=i.ToString();
                m.End(new Point(x+88,y+68));doc.Items.Add(m);
            }
            long[] times=new long[300];
            int before=0;
            for(int i=0;i<300;i++){
                var watch=Stopwatch.StartNew();
                using(var b=doc.Export(new Rectangle(0,0,1920,1080))) {
                    Check(b.GetPixel(60,80).G<100,"mark missing");
                    if(i%10==0)using(var buf=new MemoryStream()){
                        b.Save(buf,ImageFormat.Png);buf.Position=0;
                        using(var decoded=new Bitmap(buf))Check(decoded.Width==1920&&decoded.GetPixel(60,80).G<100,"bad PNG");
                    }
                }
                times[i]=watch.ElapsedMilliseconds;
                if(i==19){before=GetGuiResources(Proc.Handle,0);Status("editor warm");}
                if((i+1)%100==0)Status("editor "+(i+1));
            }
            Check(GetGuiResources(Proc.Handle,0)-before<30,"GDI growth");
            Array.Sort(times);
            Console.WriteLine("PASS 300 crops with 70 marks + 30 PNG round trips. p50={0}ms p95={1}ms worst={2}ms",times[149],times[284],times[299]);
        }
    }
    static void LongPage(){
        const int w=512,h=640,step=320;
        var doc=new Scroll.Stitcher();
        using(var frame=new Bitmap(w,h,PixelFormat.Format32bppRgb)){
            for(int i=0;i<=199;i++){
                using(var g=Graphics.FromImage(frame)){
                    for(int y=0;y<h;y+=4){
                        var rand=new Random(i*step+y);
                        using(var b=new SolidBrush(Color.FromArgb(rand.Next(256),rand.Next(256),rand.Next(256))))g.FillRectangle(b,0,y,w,4);
                    }
                }
                var result=doc.Append(frame);
                if(i==199){Check(result==Scroll.Result.Limit,"height limit");break;}
                Check(result==Scroll.Result.Added&&doc.Height==h+i*step,"seam at "+i+" / "+result);
                Check(doc.Preview().PixelHeight<=440,"preview");
                if(i<198)Check(doc.Append(frame)==Scroll.Result.Still,"duplicate "+i);
                if(i%50==0)Status("scroll "+i);
            }
            var png=new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(doc.Compose()));
            using(var stream=new MemoryStream()){
                png.Save(stream);stream.Position=0;
                var decoded=BitmapFrame.Create(stream,BitmapCreateOptions.None,BitmapCacheOption.OnLoad);
                Check(decoded.PixelHeight==64000 && decoded.PixelWidth==512,"long PNG size");
                var row=new byte[4];
                for(int y=0;y<64000;y+=317){
                    decoded.CopyPixels(new System.Windows.Int32Rect(0,y,1,1),row,4,0);
                    var random=new Random(y/4*4);
                    Check(row[2]==random.Next(256)&&row[1]==random.Next(256)&&row[0]==random.Next(256),"long PNG pixel "+y);
                }
            }
        }
        Status("PASS 512x64000 stitched PNG, 199 frames + 198 duplicates + over-limit guard");
    }
    static void Ocr(){
        using(var b=new Bitmap(750,180))
        using(var g=Graphics.FromImage(b))
        using(var font=new Font("Arial",46,FontStyle.Bold)){
            for(int i=0;i<30;i++){
                string expected=(52345670+i).ToString();
                g.Clear(Color.White);g.DrawString(expected,font,Brushes.Black,36,40);
                var lines=System.Threading.Tasks.Task.Run(()=>Reading.Recognize(b)).GetAwaiter().GetResult();
                Check(lines.Any(l=>l.Text.Replace(" ","").Contains(expected)),"OCR "+i);
            }
        }
        Status("PASS 30 changing offline OCR images");
    }
    static void Sustained(){
        string file=Path.Combine(Path.GetTempPath(),"CutPro-load-"+Guid.NewGuid().ToString("N")+".mp4");
        int frames=0,exports=0,gdi=-1,handles=-1;
        long warm=0;
        var session=new Recorder.Session();
        try {
            var timer=Stopwatch.StartNew();
            int milestone=10;
            session.Record(file,new Size(1920,1080),false,frame=>{
                using(var g=Graphics.FromImage(frame)){
                    g.Clear(Color.FromArgb(32,43,65));
                    for(int j=0;j<24;j++){
                        g.FillRectangle(Brushes.CornflowerBlue,(frames*7+j*43)%1550,12+j*44,320,36);
                        g.DrawString("CutPro  Windows     "+frames+" / "+j,SystemFonts.DefaultFont,Brushes.White,10,15+j*44);
                    }
                }
                if(frames++%15==0){
                    var doc=new DrawingDoc(frame);
                    var m=new Mark(0,new Point(20,20),Color.Red,4);m.End(new Point(500,500));doc.Items.Add(m);
                    using(var shot=doc.Export(new Rectangle(0,0,900,600)))
                    using(var png=new MemoryStream()){
                        shot.Save(png,ImageFormat.Png);
                        Check(png.Length>1000 && shot.GetPixel(20,130).G==0,"lost annotation under load");
                        exports++;
                    }
                }
                if(timer.Elapsed.TotalSeconds>=milestone){
                    Status("recording "+milestone+"s frames="+frames+" PNG="+exports);
                    if(milestone==20){warm=Proc.WorkingSet64;gdi=GetGuiResources(Proc.Handle,0);handles=Proc.HandleCount;}
                    milestone+=10;
                }
                if(timer.Elapsed.TotalSeconds>=120)session.Stop();
            });
            Proc.Refresh();
            Console.WriteLine("Final output bytes={0}, avg={1:F2}fps, working delta={2}MiB, GDI delta={3}, handle delta={4}",
                new FileInfo(file).Length,frames/timer.Elapsed.TotalSeconds,(Proc.WorkingSet64-warm)>>20,GetGuiResources(Proc.Handle,0)-gdi,Proc.HandleCount-handles);
            Check(frames>1200&&exports>=80&&new FileInfo(file).Length>100000,"low throughput");
            Check(GetGuiResources(Proc.Handle,0)-gdi<40 && Proc.HandleCount-handles<100,"resource growth");
            Console.WriteLine("PASS 120s sustained 1080p MP4 plus marked PNG exports");
        } finally { if(File.Exists(file))File.Delete(file); }
    }
    [STAThread] public static int Main(){
        int errors=0;
        Status("start");
        foreach(Action run in new Action[]{Edit,LongPage,Ocr,Sustained}) {
            try { run(); }
            catch(Exception e){errors++;Console.WriteLine("FAIL "+e);}
            GC.Collect();GC.WaitForPendingFinalizers();GC.Collect();Status("released");
        }
        return errors;
    }
}
}
