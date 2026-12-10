using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Runtime.InteropServices;
namespace CutPro {
sealed class Live : Form {
    [DllImport("dwmapi.dll")] static extern int DwmFlush();
    readonly Bitmap page = new Bitmap(640,4200);
    int offset, tick;
    bool moving;
    int code=1;
    Live(){
        Text="CutPro local test";
        FormBorderStyle=FormBorderStyle.None;StartPosition=FormStartPosition.CenterScreen;
        ShowInTaskbar=false;TopMost=true;DoubleBuffered=true;AutoScaleMode=AutoScaleMode.None;
        ClientSize=new Size(640,360);
        using(var g=Graphics.FromImage(page))
        using(var f=new Font("Microsoft YaHei UI",13)){
            g.Clear(Color.White);
            var r=new Random(81);
            for(int i=0;i<140;i++){
                using(var b=new SolidBrush(Color.FromArgb(r.Next(40,190),r.Next(120,230),r.Next(180,240))))
                    g.FillRectangle(b,0,30*i,40+r.Next(120),28);
                g.DrawString("订单 "+(68152+i)+"     CutPro    "+r.Next(100000,999999)+"    测试记录",f,Brushes.Black,195,30*i+2);
            }
        }
        Shown+=async delegate{
            try {
                await Task.Delay(450);
                await CapturePages();
                moving=true;
                await Movie(false);
                await Movie(true);
                code=0;
            }catch(Exception ex){Console.Error.WriteLine(ex.GetBaseException());}
            finally{Close();}
        };
    }
    protected override void OnPaint(PaintEventArgs e){
        if(!moving){e.Graphics.DrawImageUnscaled(page,0,-offset);return;}
        e.Graphics.Clear((tick/10)%2==0?Color.White:Color.Black);
        e.Graphics.FillRectangle(Brushes.SlateBlue,0,50,640,310);
        e.Graphics.FillEllipse(Brushes.Aquamarine,(tick*7)%540,100,100,100);
        e.Graphics.DrawString("CutPro  •  "+tick,SystemFonts.CaptionFont,Brushes.White,20,275);
    }
    async Task CapturePages(){
        var watch=Stopwatch.StartNew();var stitch=new Scroll.Stitcher();
        Rectangle screen=RectangleToScreen(ClientRectangle);
        screen.Offset(-SystemInformation.VirtualScreen.X,-SystemInformation.VirtualScreen.Y);
        for(int i=0;i<33;i++){
            offset=i*120;Refresh();await Task.Delay(40);DwmFlush();
            using(var editor=Editor.Snapshot(0))
            using(var shot=editor.Document.Export(screen)) {
                if(shot.GetPixel(15,10).ToArgb()!=page.GetPixel(15,offset+10).ToArgb())throw new Exception("Desktop pixels differ at frame "+i);
                if(stitch.Append(shot)!=CutPro.Scroll.Result.Added||stitch.Height!=offset+360)throw new Exception("Scroll mismatch at "+i+" height "+stitch.Height);
            }
        }
        var image=stitch.Compose();var row=new byte[4];
        for(int y=10;y<4200;y+=30){
            image.CopyPixels(new System.Windows.Int32Rect(15,y,1,1),row,4,0);
            var c=page.GetPixel(15,y);
            if(c.R!=row[2]||c.G!=row[1]||c.B!=row[0])throw new Exception("Wrong row "+y);
        }
        Console.WriteLine("PASS 33 desktop grabs / 640x4200 stitched / 140 verified rows / "+watch.ElapsedMilliseconds+"ms");
    }
    async Task Movie(bool gif){
        string file=Path.Combine(Path.GetTempPath(),"CutPro-"+Guid.NewGuid().ToString("N")+(gif?".gif":".mp4"));
        var region=RectangleToScreen(ClientRectangle);
        var session=new Recorder.Session();
        var capture=typeof(Recorder).GetMethod("Capture",BindingFlags.Static|BindingFlags.NonPublic);
        var timer=new Timer{Interval=40};
        timer.Tick+=delegate{tick++;Refresh();};
        timer.Start();Refresh();DwmFlush();
        try {
            var worker=Task.Run(()=>capture.Invoke(null,new object[]{session,region,gif,false,file}));
            try {
                await Task.Delay(gif?2600:6000);
                session.Pause(true);await Task.Delay(1000);session.Pause(false);
                await Task.Delay(gif?2600:6000);
            }finally {session.Stop();}
            await worker;
            if(!gif)RecorderTests.Decode(file,false);
            else using(var image=(Bitmap)Image.FromFile(file)){
                int count=image.GetFrameCount(FrameDimension.Time);
                var delays=image.GetPropertyItem(0x5100).Value;int sum=0,low=255,high=0;
                for(int i=0;i<count;i++){
                    sum+=BitConverter.ToInt32(delays,i*4);
                    image.SelectActiveFrame(FrameDimension.Time,i);
                    int x=image.GetPixel(10,5).R;
                    low=Math.Min(low,x);high=Math.Max(high,x);
                }
                Console.WriteLine("GIF frames={0} duration={1:F2}s levels={2}-{3}",count,sum/100.0,low,high);
                if(count<20||sum<400||sum>590||high-low<100)throw new Exception("GIF motion or timing failed");
            }
            Console.WriteLine("PASS "+(gif?"GIF":"MP4")+" live recording, pause/resume and decode");
        } finally {timer.Dispose();if(File.Exists(file))File.Delete(file);}
    }
    [STAThread] public static int Main(){
        using(var app=new Live()){Application.Run(app);app.page.Dispose();return app.code;}
    }
}
}
