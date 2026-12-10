using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Collections.Generic;

namespace CutPro {
partial class Editor {
    static readonly string[] Tips={"矩形  R","圆形  O","箭头  A","画笔  P","马赛克  M","文字  T","序号笔  N",
        "删除  Delete","滚动长截图","区域录屏 / GIF","提取文字 OCR","截图翻译","问 AI","贴图","保存  Ctrl+S","取消  Esc","复制  Enter"};
    static readonly Color[] Palette={Color.FromArgb(244,63,94),Color.FromArgb(99,102,241),Color.FromArgb(16,185,129),
        Color.FromArgb(245,158,11),Color.FromArgb(24,24,27),Color.White};
    static readonly int[] Weights={2,4,7};
    readonly Dictionary<int,Rectangle> buttons=new Dictionary<int,Rectangle>();
    Rectangle bar,sub;
    Point? custom;
    int hover=-1;
    float scale=1;
    int S(int n){return (int)Math.Round(n*scale);}
    static GraphicsPath Round(Rectangle r,int radius) {
        int d=Math.Min(Math.Min(r.Width,r.Height),radius*2);
        var p=new GraphicsPath();
        p.AddArc(r.X,r.Y,d,d,180,90);p.AddArc(r.Right-d,r.Y,d,d,270,90);
        p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);p.AddArc(r.X,r.Bottom-d,d,d,90,90);p.CloseFigure();return p;
    }
    static void Fill(Graphics g,Rectangle r,Color c,int radius) {
        using(var shape=Round(r,radius))using(var brush=new SolidBrush(c))g.FillPath(brush,shape);
    }
    void Glass(Graphics g,Rectangle r) {
        Fill(g,r,Color.FromArgb(246,24,24,28),S(12));
        using(var p=Round(r,S(12)))using(var pen=new Pen(Color.FromArgb(54,255,255,255)))g.DrawPath(pen,p);
    }
    void Label(Graphics g,string text,Rectangle r,int size,Color color) {
        using(var f=new Font("Microsoft YaHei UI",S(size),FontStyle.Regular,GraphicsUnit.Pixel))
        using(var brush=new SolidBrush(color))
        using(var format=new StringFormat{Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center,FormatFlags=StringFormatFlags.NoWrap})
            g.DrawString(text,f,brush,r,format);
    }
    Rectangle MonitorAt(Point p) {
        var area=Screen.FromPoint(new Point(origin.X+p.X,origin.Y+p.Y)).Bounds;
        area.Offset(-origin.X,-origin.Y);
        return Rectangle.Intersect(area,ClientRectangle);
    }
    void LayoutBar() {
        buttons.Clear();
        var area=MonitorAt(new Point(Selection.Right-1,Selection.Bottom-1));
        if(area.Width<100)area=ClientRectangle;
        scale=Math.Min(dpi,Math.Max(.55f,(area.Width-8)/586f));
        var size=new Size(S(584),S(40));
        var pos=custom??new Point(Selection.Right-size.Width,Selection.Bottom+S(9));
        if(!custom.HasValue && pos.Y+S(89)>area.Bottom) {
            pos.Y=Selection.Top-S(94);
            if(pos.Y<area.Top)pos.Y=area.Bottom-S(94);
        }
        if(custom.HasValue)area=ClientRectangle;
        var all=Geo.Fit(new Rectangle(pos,new Size(size.Width,S(tool<0?40:86))),area);
        bar=new Rectangle(all.Location,size);
        buttons[17]=new Rectangle(bar.X+S(3),bar.Y,S(19),bar.Height);
        int x=23;
        for(int i=0;i<17;i++){
            if(i==7||i==8||i==10||i==13)x+=11;
            buttons[i]=new Rectangle(bar.X+S(x),bar.Y+S(5),S(29),S(30));x+=30;
        }
        sub=Rectangle.Empty;
        if(tool<0)return;
        int width=tool==4?178:352;
        sub=new Rectangle(bar.Right-S(width),bar.Bottom+S(6),S(width),S(38));
        for(int i=0;i<3;i++)buttons[20+i]=new Rectangle(sub.Left+S(94+i*26),sub.Top+S(6),S(25),S(26));
        if(tool!=4)for(int i=0;i<6;i++)buttons[30+i]=new Rectangle(sub.Left+S(183+i*27),sub.Top+S(6),S(24),S(26));
    }
    int ButtonAt(Point p) {
        if(!ready || action==Drag.Select)return -1;
        LayoutBar();
        foreach(var b in buttons)if(b.Value.Contains(p))return b.Key;
        return bar.Contains(p)||sub.Contains(p)?18:-1;
    }
    void PaintBar(Graphics g) {
        LayoutBar();Glass(g,bar);
        for(int i=0;i<=17;i++) {
            var r=buttons[i];
            if(i==7||i==8||i==10||i==13)
                using(var line=new Pen(Color.FromArgb(44,255,255,255)))g.DrawLine(line,r.X-S(6),r.Y+S(5),r.X-S(6),r.Bottom-S(5));
            bool active=i==16 || i==tool;
            if(active||i==hover)Fill(g,r,active?Prefs.Accent:Color.FromArgb(46,255,255,255),S(7));
            bool dim=(i==7&&Document.Items.Count==0)||((i==11||i==12)&&!aiReady);
            IconAt(g,r,i,active&&Prefs.Theme==4?Color.Black:dim?Color.Gray:Color.White);
        }
        if(tool>=0) {
            Glass(g,sub);
            Label(g,Tips[tool].Split(' ')[0],new Rectangle(sub.X+S(5),sub.Y,S(51),sub.Height),12,Color.White);
            Label(g,"粗细",new Rectangle(sub.X+S(55),sub.Y,S(38),sub.Height),11,Color.Silver);
            foreach(var b in buttons)if(b.Key>=20) {
                int i=b.Key;var r=b.Value;
                bool dot=i<30,on=dot?weight==Weights[i-20]:ink==Palette[i-30];
                if(on||hover==i)Fill(g,r,on?Color.FromArgb(150,Prefs.Accent):Color.FromArgb(45,255,255,255),S(6));
                int size=S(dot?Weights[i-20]+3:15);
                var circle=new Rectangle(r.X+(r.Width-size)/2,r.Y+(r.Height-size)/2,size,size);
                using(var brush=new SolidBrush(dot?Color.White:Palette[i-30]))g.FillEllipse(brush,circle);
                if(!dot)g.DrawEllipse(Pens.Gray,circle);
            }
        }
        if(hover>=0&&hover<=17){
            string tip=hover==17?"拖动工具栏":Tips[hover];
            if((hover==11||hover==12)&&!aiReady)tip+=" · 请先在设置中检测 API";
            var hint=Geo.Fit(new Rectangle(buttons[hover].X-S(30),bar.Top-S(34),S(24+tip.Length*12),S(26)),ClientRectangle);
            Fill(g,hint,Color.FromArgb(245,26,26,30),S(6));Label(g,tip,hint,11,Color.White);
        }
    }
    // Linear glyphs on an 18 x 18 grid.
    void IconAt(Graphics g,Rectangle r,int i,Color c) {
        var state=g.Save();g.TranslateTransform(r.X+r.Width/2f-S(9),r.Y+r.Height/2f-S(9));g.ScaleTransform(scale,scale);
        using(var p=new Pen(c,i==16?2.2f:1.55f){StartCap=LineCap.Round,EndCap=LineCap.Round,LineJoin=LineJoin.Round})
        using(var b=new SolidBrush(c)){
            Action<int[]> line=coords=>{
                var a=new Point[coords.Length/2];for(int j=0;j<a.Length;j++)a[j]=new Point(coords[j*2],coords[j*2+1]);g.DrawLines(p,a);
            };
            switch(i){
                case 0:g.DrawRectangle(p,1,3,16,12);break;
                case 1:g.DrawEllipse(p,2,2,14,14);break;
                case 2:line(new[]{3,15,15,3,6,3});g.DrawLine(p,15,3,15,12);break;
                case 3:line(new[]{2,16,3,12,13,2,16,5,6,15,2,16});g.DrawLine(p,11,4,14,7);break;
                case 4:for(int y=0;y<4;y++)for(int x=0;x<4;x++)if((x+y)%2==0)g.FillRectangle(b,1+x*4,1+y*4,4,4);break;
                case 5:line(new[]{3,5,3,2,15,2,15,5});g.DrawLine(p,9,2,9,16);g.DrawLine(p,6,16,12,16);break;
                case 6:g.DrawEllipse(p,1,1,16,16);line(new[]{7,7,9,5,9,13});break;
                case 7:line(new[]{4,5,5,16,13,16,14,5});g.DrawLine(p,2,4,16,4);g.DrawLine(p,7,1,11,1);g.DrawLine(p,8,8,8,13);g.DrawLine(p,11,8,11,13);break;
                case 8:line(new[]{2,5,2,2,14,2,14,13,16,13,16,16,4,16,4,5,2,5});g.DrawLine(p,7,6,11,6);g.DrawLine(p,7,9,11,9);break;
                case 9:g.DrawRectangle(p,1,4,10,10);line(new[]{11,8,17,4,17,14,11,10});break;
                case 10:for(int j=0;j<4;j++){line(new[]{2,6,2,2,6,2});g.TranslateTransform(18,0);g.RotateTransform(90);}g.DrawLine(p,6,6,12,6);g.DrawLine(p,9,6,9,12);break;
                case 11:line(new[]{2,4,11,4,8,10,3,13});g.DrawLine(p,6,1,6,4);g.DrawLine(p,4,7,9,12);line(new[]{9,16,13,7,17,16});g.DrawLine(p,11,13,15,13);break;
                case 12:line(new[]{8,2,10,8,16,10,10,12,8,17,6,12,1,10,6,8,8,2});g.DrawLine(p,14,1,14,5);g.DrawLine(p,12,3,16,3);break;
                case 13:line(new[]{3,8,7,8,12,3,11,2,16,7,15,6,10,11,10,15,3,8});g.DrawLine(p,7,12,2,17);break;
                case 14:line(new[]{2,10,2,16,16,16,16,10});g.DrawLine(p,9,1,9,12);line(new[]{5,8,9,12,13,8});break;
                case 15:g.DrawLine(p,3,3,15,15);g.DrawLine(p,15,3,3,15);break;
                case 16:line(new[]{2,9,7,14,16,4});break;
                case 17:for(int j=0;j<3;j++){g.FillEllipse(b,5,3+j*5,2,2);g.FillEllipse(b,10,3+j*5,2,2);}break;
            }
        }
        g.Restore(state);
    }
}
}
