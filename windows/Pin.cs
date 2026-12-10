using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.IO;
using System.Windows.Forms;

namespace CutPro {
static class Output {
    public static void Copy(Bitmap image) {
        using(var png=new MemoryStream()) {
            image.Save(png,ImageFormat.Png);
            png.Position=0;
            var data=new DataObject();
            data.SetImage(image);
            data.SetData("PNG",false,png);
            Clipboard.SetDataObject(data,true,8,55);
        }
    }
    public static bool Save(Bitmap image,IWin32Window owner) {
        using(var dlg=new SaveFileDialog{Filter="PNG 图像|*.png|JPEG 图像|*.jpg",InitialDirectory=Prefs.Folder,
            FileName="CutPro-"+DateTime.Now.ToString("yyyyMMdd-HHmmss"),AddExtension=true}) {
            if(dlg.ShowDialog(owner)!=DialogResult.OK)return false;
            image.Save(dlg.FileName,dlg.FilterIndex==1?ImageFormat.Png:ImageFormat.Jpeg);
            return true;
        }
    }
}
sealed class Pin : Form {
    readonly Bitmap image;
    double zoom=1;
    Point? drag;
    readonly Timer timer=new Timer{Interval=950};
    string badge;
    public Pin(Bitmap bitmap,Rectangle bounds) {
        image=bitmap;Text="CutPro · 贴图";
        AutoScaleMode=AutoScaleMode.None;StartPosition=FormStartPosition.Manual;
        FormBorderStyle=FormBorderStyle.None;ShowInTaskbar=false;TopMost=true;DoubleBuffered=true;
        Bounds=bounds;Cursor=Cursors.SizeAll;
        var menu=new ContextMenuStrip{ShowImageMargin=false};
        menu.Items.Add("复制     Ctrl+C",null,(s,e)=>Output.Copy(image));
        menu.Items.Add("另存为   Ctrl+S",null,(s,e)=>Output.Save(image,this));
        menu.Items.Add("原始大小   1",null,(s,e)=>ScaleAt(1,Center()));
        menu.Items.Add("顺时针旋转   R",null,(s,e)=>Rotate());
        menu.Items.Add("水平翻转   H",null,(s,e)=>Flip());
        var opacity=new ToolStripMenuItem("透明度   Ctrl + 滚轮");
        foreach(int percent in new[]{100,80,60,40,20}){
            int value=percent;
            opacity.DropDownItems.Add(value+"%",null,(s,e)=>Alpha(value/100.0));
        }
        menu.Items.Add(opacity);
        menu.Items.Add("关闭贴图   Esc",null,(s,e)=>Close());ContextMenuStrip=menu;
        timer.Tick+=(s,e)=>{timer.Stop();badge=null;Invalidate();};
        FormClosed+=(s,e)=>{timer.Dispose();menu.Dispose();image.Dispose();};
    }
    void Flash(string s){badge=s;timer.Stop();timer.Start();Invalidate();}
    Point Center(){return new Point(Width/2,Height/2);}
    void ScaleAt(double value,Point p) {
        double next=Math.Max(.08,Math.Min(Math.Max(1,Math.Min(4,8192.0/Math.Max(image.Width,image.Height))),value));
        int w=Math.Max(16,(int)Math.Round(image.Width*next)),h=Math.Max(16,(int)Math.Round(image.Height*next));
        Bounds=new Rectangle(Left+p.X-(int)(p.X*w/(double)Width),Top+p.Y-(int)(p.Y*h/(double)Height),w,h);
        zoom=next;Flash(Math.Round(zoom*100)+"%");
    }
    void Alpha(double a){Opacity=Math.Max(.15,Math.Min(1,a));Flash("透明度 "+Math.Round(Opacity*100)+"%");}
    void Rotate(){image.RotateFlip(RotateFlipType.Rotate90FlipNone);ScaleAt(zoom,Center());}
    void Flip(){image.RotateFlip(RotateFlipType.RotateNoneFlipX);Invalidate();}
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g=e.Graphics;
        if(image.Size==ClientSize)g.DrawImageUnscaled(image,0,0);
        else {g.InterpolationMode=InterpolationMode.HighQualityBicubic;g.DrawImage(image,ClientRectangle);}
        using(var border=new Pen(Color.FromArgb(135,Prefs.Accent)))g.DrawRectangle(border,0,0,Width-1,Height-1);
        if(badge!=null) {
            Rectangle r=new Rectangle((Width-108)/2,(Height-28)/2,108,28);
            using(var b=new SolidBrush(Color.FromArgb(220,24,24,28)))g.FillRectangle(b,r);
            TextRenderer.DrawText(g,badge,Font,r,Color.White,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter);
        }
    }
    protected override void OnMouseWheel(MouseEventArgs e){
        if((ModifierKeys&Keys.Control)!=0)Alpha(Opacity+Math.Sign(e.Delta)*.05);
        else ScaleAt(zoom*Math.Pow(1.1,e.Delta/120.0),e.Location);
    }
    protected override void OnMouseDown(MouseEventArgs e){if(e.Button==MouseButtons.Left){drag=e.Location;Capture=true;}}
    protected override void OnMouseMove(MouseEventArgs e){if(drag.HasValue)Location=new Point(Left+e.X-drag.Value.X,Top+e.Y-drag.Value.Y);}
    protected override void OnMouseUp(MouseEventArgs e){drag=null;Capture=false;}
    protected override void OnMouseDoubleClick(MouseEventArgs e){if(e.Button==MouseButtons.Left)Close();}
    protected override void OnKeyDown(KeyEventArgs e){
        if(e.KeyCode==Keys.Escape)Close();
        else if(e.KeyData==(Keys.Control|Keys.C))Output.Copy(image);
        else if(e.KeyData==(Keys.Control|Keys.S))Output.Save(image,this);
        else if(e.KeyCode==Keys.R)Rotate();
        else if(e.KeyCode==Keys.H)Flip();
        else if(e.KeyCode==Keys.D1)ScaleAt(1,Center());
    }
}
}
