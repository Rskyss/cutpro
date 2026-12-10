using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using F=System.Windows.Forms;
using D=System.Drawing;

namespace CutPro {
static class Smoke {
    // Opt-in interactive integration test. Only the tray's own visual is persisted.
    [STAThread] public static int Main(){
        int result=1;
        var clock=System.Diagnostics.Stopwatch.StartNew();
        var timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(100)};
        var panel=new F.Form{StartPosition=F.FormStartPosition.CenterScreen,FormBorderStyle=F.FormBorderStyle.None,
            BackColor=D.Color.FromArgb(39,164,133),Size=new D.Size(480,260),TopMost=true,ShowInTaskbar=false};
        int stage=0;
        timer.Tick+=delegate{
            try {
                if(clock.Elapsed.TotalSeconds>30)throw new Exception("Timeout stage "+stage);
                if(stage==0){
                    var menu=Application.Current.Windows.OfType<Window>().FirstOrDefault(w=>w.Title=="CutPro"&&w.IsVisible);
                    if(menu==null)return;
                    var visual=(FrameworkElement)menu.Content;
                    var bmp=new RenderTargetBitmap(488,(int)Math.Ceiling(visual.ActualHeight*2),192,192,PixelFormats.Pbgra32);
                    bmp.Render(visual);
                    var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(bmp));
                    using(var f=File.Create(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"tray.png")))png.Save(f);
                    Console.WriteLine("PASS tray rendered "+visual.ActualWidth+" x "+visual.ActualHeight);
                    menu.Close();Console.WriteLine("Popup closed at "+clock.Elapsed);
                    panel.Show();Console.WriteLine("Panel shown at "+clock.Elapsed);
                    panel.Refresh();stage++;
                    Console.WriteLine("Test panel ready at "+clock.Elapsed);clock.Restart();return;
                }
                if(stage==1){
                    var capture=typeof(Shell).GetMethod("Capture",System.Reflection.BindingFlags.Static|System.Reflection.BindingFlags.NonPublic);
                    capture.Invoke(null,new object[]{0});stage++;clock.Restart();return;
                }
                var e=F.Application.OpenForms.OfType<Editor>().FirstOrDefault();
                if(e==null||!e.Visible)return;
                if(e.Bounds!=F.SystemInformation.VirtualScreen)throw new Exception("Virtual desktop bounds mismatch");
                var sample=panel.PointToScreen(new D.Point(32,32));
                var actual=e.Document.Source.GetPixel(sample.X-e.Left,sample.Y-e.Top);
                if(Math.Abs(actual.G-164)>4||Math.Abs(actual.R-39)>4)throw new Exception("Capture did not match synthetic test panel");
                Console.WriteLine("PASS live selection surface and synthetic window pixels");
                e.Close();result=0;
            }catch(Exception e){Console.Error.WriteLine(e);}
            timer.Stop();panel.Dispose();Application.Current.Shutdown();
        };
        timer.Start();
        Shell.Main(new string[0]);
        return result;
    }
}
}
