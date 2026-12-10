using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace CutPro {
partial class Editor : Form {
    delegate bool WindowVisitor(IntPtr handle,IntPtr state);
    [DllImport("user32.dll")]static extern bool EnumWindows(WindowVisitor visit,IntPtr state);
    [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")]static extern bool IsIconic(IntPtr h);
    [DllImport("dwmapi.dll")]static extern int DwmGetWindowAttribute(IntPtr h,int attribute,out NativeRect rect,int size);
    [DllImport("dwmapi.dll",EntryPoint="DwmGetWindowAttribute")]static extern int Cloaked(IntPtr h,int attribute,out int value,int size);
    [DllImport("dwmapi.dll")]static extern int DwmFlush();
    [StructLayout(LayoutKind.Sequential)]struct NativeRect {public int L,T,R,B;}
    enum Drag { None,Select,Reselect,Move,Resize,Draw,MoveMark,ResizeMark,Bar }
    Drag action;
    internal Rectangle Selection;
    internal readonly DrawingDoc Document;
    readonly List<Rectangle> windows=new List<Rectangle>();
    readonly Point origin;
    readonly int mode;
    Point anchor,mouse,barStart;
    Rectangle initial,snap;
    Mark selected;
    List<Point> original;
    TextBox input;
    int tool=-1,weight=4,grip,nextStep=1;
    readonly bool aiReady=Reading.Ready;
    Color ink=Palette[0];
    float dpi;
    bool ready;
    public static Editor Snapshot(int mode) {
        Rectangle bounds=SystemInformation.VirtualScreen;
        var src=new Bitmap(bounds.Width,bounds.Height,PixelFormat.Format32bppRgb);
        try {
            DwmFlush();
            using(var g=Graphics.FromImage(src))g.CopyFromScreen(bounds.Location,Point.Empty,bounds.Size);
            var e=new Editor(src,bounds,mode);
            EnumWindows((h,state)=>{
                NativeRect n;int hidden;
                if(IsWindowVisible(h)&&!IsIconic(h)&&DwmGetWindowAttribute(h,9,out n,16)==0
                    &&(Cloaked(h,14,out hidden,4)!=0||hidden==0)) {
                    var r=Rectangle.Intersect(Rectangle.FromLTRB(n.L,n.T,n.R,n.B),bounds);
                    if(r.Width>20&&r.Height>20){r.Offset(-bounds.X,-bounds.Y);e.windows.Add(r);}
                }
                return true;
            },IntPtr.Zero);
            e.mouse=new Point(Cursor.Position.X-bounds.X,Cursor.Position.Y-bounds.Y);
            e.Snap();
            return e;
        } catch {src.Dispose();throw;}
    }
    protected Editor(Bitmap src,Rectangle bounds,int mode) {
        this.mode=mode;origin=bounds.Location;Document=new DrawingDoc(src);
        AutoScaleMode=AutoScaleMode.None;FormBorderStyle=FormBorderStyle.None;ShowInTaskbar=false;
        StartPosition=FormStartPosition.Manual;TopMost=true;DoubleBuffered=true;KeyPreview=true;
        Bounds=bounds;Text="CutPro";Cursor=Cursors.Cross;
        using(var g=Graphics.FromHwnd(IntPtr.Zero))dpi=Math.Max(1,g.DpiX/96f);
        scale=dpi;
        Shown+=(s,e)=>{Bounds=bounds;Focus();};
    }
    protected override void Dispose(bool disposing) {
        if(disposing&&Document!=null)Document.Source.Dispose();
        base.Dispose(disposing);
    }
    void Snap(){
        snap=windows.Find(r=>r.Contains(mouse));
        if(snap.IsEmpty)snap=MonitorAt(mouse);
    }
    protected override void OnPaintBackground(PaintEventArgs e){}
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g=e.Graphics;
        var src=Document.Source;
        var r=ready||action==Drag.Select?Selection:snap;
        g.DrawImageUnscaled(src,0,0);
        using(var mask=new SolidBrush(Color.FromArgb(116,0,0,0))){
            var saved=g.Save();g.ExcludeClip(r);g.FillRectangle(mask,ClientRectangle);g.Restore(saved);
        }
        if(r.Width>0&&r.Height>0) {
            if(ready)Document.Render(g,r);
            using(var pen=new Pen(Prefs.Accent,2))g.DrawRectangle(pen,r);
            if(ready&&action==Drag.None) {
                Grips(g,r);
                if(selected!=null) {
                    var bounds=selected.Bounds;
                    using(var pen=new Pen(Color.White){DashStyle=DashStyle.Dash})g.DrawRectangle(pen,bounds);
                    if(selected.Tool<5)Grips(g,bounds);
                }
            }
            Rectangle tag=Geo.Fit(new Rectangle(r.Left, r.Top>=S(30)?r.Top-S(30):r.Top+S(5),S(122),S(25)),ClientRectangle);
            Fill(g,tag,Color.FromArgb(236,23,23,27),S(5));
            Label(g,r.Width+" × "+r.Height,tag,12,Color.White);
        }
        g.SmoothingMode=SmoothingMode.AntiAlias;
        if(!ready)Magnifier(g);
        else if(action==Drag.None||action==Drag.Bar)PaintBar(g);
    }
    void Grips(Graphics g,Rectangle r) {
        using(var p=new Pen(Prefs.Accent,1.5f))for(int i=0;i<8;i++){
            var q=Geo.Handle(r,i);var h=new Rectangle(q.X-S(4),q.Y-S(4),S(8),S(8));
            g.FillEllipse(Brushes.White,h);g.DrawEllipse(p,h);
        }
    }
    void Magnifier(Graphics g) {
        if(!ClientRectangle.Contains(mouse))return;
        var area=MonitorAt(mouse);
        var box=new Rectangle(mouse.X+S(22),mouse.Y+S(24),S(148),S(136));
        if(box.Right>area.Right)box.X=mouse.X-box.Width-S(20);
        if(box.Bottom>area.Bottom)box.Y=mouse.Y-box.Height-S(20);
        box=Geo.Fit(box,area);
        Glass(g,box);
        var zoom=new Rectangle(box.X+S(5),box.Y+S(5),box.Width-S(10),S(82));
        var save=g.Save();g.InterpolationMode=InterpolationMode.NearestNeighbor;g.PixelOffsetMode=PixelOffsetMode.Half;
        g.DrawImage(Document.Source,zoom,mouse.X-11,mouse.Y-6,23,13,GraphicsUnit.Pixel);
        g.Restore(save);
        using(var p=new Pen(Prefs.Accent,1)){
            g.DrawLine(p,zoom.X,zoom.Y+zoom.Height/2,zoom.Right,zoom.Y+zoom.Height/2);
            g.DrawLine(p,zoom.X+zoom.Width/2,zoom.Y,zoom.X+zoom.Width/2,zoom.Bottom);
        }
        Label(g,Hex()+"   C 复制",new Rectangle(box.X,zoom.Bottom,box.Width,S(24)),12,Color.White);
        Label(g,new[]{"截图","滚动长截图","录屏 / GIF"}[mode]+"  ·  拖动框选",new Rectangle(box.X,zoom.Bottom+S(22),box.Width,S(21)),11,Color.Silver);
    }
    string Hex(){return "#"+(Document.Source.GetPixel(mouse.X,mouse.Y).ToArgb()&0xffffff).ToString("X6");}
    Point Limit(Point p,Rectangle r){return new Point(Geo.Clamp(p.X,r.X,r.Right),Geo.Clamp(p.Y,r.Y,r.Bottom));}
    protected override void OnMouseDown(MouseEventArgs e) {
        if(e.Button==MouseButtons.Right){Close();return;}
        if(e.Button!=MouseButtons.Left)return;
        CommitText();
        mouse=anchor=e.Location;hover=-1;
        int button=ButtonAt(mouse);
        if(button>=0) {
            if(button==17){action=Drag.Bar;barStart=bar.Location;Capture=true;}
            else ClickButton(button);
            return;
        }
        Capture=true;
        if(!ready){Snap();action=Drag.Select;Selection=Rectangle.Empty;return;}
        if(selected!=null&&selected.Tool<5&&(grip=Geo.Grip(selected.Bounds,anchor,S(6)))>=0){
            initial=selected.Bounds;original=new List<Point>(selected.Path);action=Drag.ResizeMark;return;
        }
        initial=Selection;grip=Geo.Grip(initial,anchor,S(6));
        if(grip>=0){action=Drag.Resize;return;}
        if(!Selection.Contains(mouse)){selected=null;action=Drag.Reselect;Invalidate();return;}
        var hit=Document.Items.FindLast(m=>m.Hit(mouse));
        if(hit!=null && tool!=4) {
            selected=hit;tool=hit.Tool;ink=hit.Ink;weight=hit.Weight;
            if(e.Clicks==2&&tool==5){EditText();return;}
            action=Drag.MoveMark;Invalidate();return;
        }
        selected=null;
        if(e.Clicks==2&&tool<0){Finish(16);return;}
        if(tool<0){action=Drag.Move;return;}
        selected=new Mark(tool,mouse,ink,weight);
        if(tool==6)selected.Text=(nextStep++).ToString();
        Document.Items.Add(selected);
        if(tool==5)EditText();
        else if(tool<5)action=Drag.Draw;
        Invalidate();
    }
    protected override void OnMouseMove(MouseEventArgs e) {
        var last=mouse;mouse=e.Location;
        int dx=mouse.X-anchor.X,dy=mouse.Y-anchor.Y;
        switch(action) {
            case Drag.None:
                if(!ready){Snap();Invalidate();return;}
                int old=hover;hover=ButtonAt(mouse);
                Cursor=hover==17?Cursors.SizeAll:hover>=0?Cursors.Hand:Geo.Grip(Selection,mouse,S(6))>=0?Cursors.SizeAll:
                    tool<0&&Selection.Contains(mouse)?Cursors.SizeAll:Cursors.Cross;
                if(old==hover)return;
                break;
            case Drag.Reselect:
                if(Math.Max(Math.Abs(dx),Math.Abs(dy))<S(8))return;
                ready=false;tool=-1;nextStep=1;custom=null;Document.Items.Clear();action=Drag.Select;
                goto case Drag.Select;
            case Drag.Select:Selection=Geo.Box(anchor,Limit(mouse,ClientRectangle));break;
            case Drag.Bar:custom=new Point(barStart.X+dx,barStart.Y+dy);break;
            case Drag.Move:
                var moved=initial;moved.Offset(dx,dy);moved=Geo.Fit(moved,ClientRectangle);
                foreach(var m in Document.Items)m.Move(moved.X-Selection.X,moved.Y-Selection.Y);
                Selection=moved;break;
            case Drag.Resize:
                var resized=Geo.Resize(initial,grip,Limit(mouse,ClientRectangle));
                if(resized.Width>=3&&resized.Height>=3)Selection=resized;break;
            case Drag.MoveMark:
                var target=selected.Bounds;target.Offset(mouse.X-last.X,mouse.Y-last.Y);target=Geo.Fit(target,Selection);
                selected.Move(target.X-selected.Bounds.X,target.Y-selected.Bounds.Y);break;
            case Drag.ResizeMark:
                selected.Scale(original,initial,Geo.Resize(initial,grip,Limit(mouse,Selection)));break;
            case Drag.Draw:selected.End(Limit(mouse,Selection));break;
        }
        Invalidate();
    }
    protected override void OnMouseUp(MouseEventArgs e) {
        if(e.Button!=MouseButtons.Left)return;
        if(action!=Drag.None)OnMouseMove(e);
        Capture=false;
        if(action==Drag.Select) {
            if(Selection.Width<3||Selection.Height<3)Selection=snap;
            ready=Selection.Width>1&&Selection.Height>1;
            if(ready&&mode!=0){Finish(mode+7);return;}
        } else if(action==Drag.Draw&&selected!=null&&selected.Tool<3&&selected.Path.Count==1)Delete();
        action=Drag.None;Invalidate();
    }
    void EditText() {
        Capture=false;
        input=new TextBox{Font=selected.Font(),ForeColor=ink,BackColor=Color.FromArgb(38,38,42),
            BorderStyle=BorderStyle.FixedSingle,Text=selected.Text,Location=selected.Path[0],Multiline=true,
            Width=Math.Min(S(350),Math.Max(S(110),Selection.Right-selected.Path[0].X)),Height=S(76)};
        input.Location=Geo.Fit(input.Bounds,ClientRectangle).Location;
        Controls.Add(input);input.Focus();input.SelectAll();
    }
    void CommitText() {
        if(input==null)return;
        var t=input;input=null;selected.Text=t.Text.TrimEnd();t.Font.Dispose();t.Dispose();
        if(selected.Text.Length==0)Delete();
        Focus();Invalidate();
    }
    void Delete() {
        if(selected!=null)Document.Items.Remove(selected);
        else if(Document.Items.Count>0)Document.Items.RemoveAt(Document.Items.Count-1);
        selected=null;Invalidate();
    }
    void ClickButton(int i){
        if(i<7){selected=null;tool=tool==i?-1:i;}
        else if(i==7)Delete();
        else if(i==11||i==12) {
            if(!Reading.Ready){MessageBox.Show(this,"请先在「设置 → AI 助手」配置并检测 API 密钥。","CutPro");return;}
            Finish(i);
        }else if(i<=16)Finish(i);
        else if(i>=20){
            if(i>=30)ink=Palette[i-30];else weight=Weights[i-20];
            if(selected!=null){selected.Ink=ink;selected.Weight=weight;}
        }
        if(!IsDisposed)Invalidate();
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        if(input!=null) {
            if(e.KeyCode==Keys.Enter&&!e.Shift||e.KeyCode==Keys.Escape){
                if(e.KeyCode==Keys.Escape)input.Text=selected.Text;
                e.SuppressKeyPress=true;CommitText();
            }
            return;
        }
        if(action!=Drag.None&&e.KeyCode!=Keys.Escape)return;
        if(e.KeyCode==Keys.Escape){Close();return;}
        if(!ready) {
            if(e.KeyCode==Keys.C&&ClientRectangle.Contains(mouse)){Clipboard.SetText(Hex());Close();}
            return;
        }
        if(e.KeyCode==Keys.Enter||e.KeyData==(Keys.Control|Keys.C))Finish(16);
        else if(e.KeyData==(Keys.Control|Keys.S))Finish(14);
        else if(e.KeyData==(Keys.Alt|Keys.T))Finish(13);
        else if(e.KeyCode==Keys.Delete||e.KeyCode==Keys.Back||e.KeyData==(Keys.Control|Keys.Z))Delete();
        else if(e.KeyCode==Keys.Space){tool=-1;selected=null;Invalidate();}
        else if(e.Modifiers==Keys.None) {
            int index="ROAPMTN".IndexOf((char)e.KeyCode);
            if(index>=0)ClickButton(index);
        }
    }
    void Finish(int command) {
        if(command==15){Close();return;}
        Rectangle region=Selection;region.Offset(origin);
        if(command==8||command==9) {
            Close();DwmFlush();
            if(command==8)CutPro.Scroll.Start(region);else Recorder.Start(region,Prefs.Folder);
            return;
        }
        Bitmap image=Document.Export(Selection);
        try {
            if(command==14){if(!Output.Save(image,this))return;}
            else if(command==16)Output.Copy(image);
            Close();
            if(command==13){new Pin(image,region).Show();image=null;}
            else if(command>=10&&command<=12){var owned=image;image=null;Reading.Open(owned,command-10);}
        }catch(Exception e){Shell.Error(e);}
        finally {if(image!=null)image.Dispose();}
    }
}
}
