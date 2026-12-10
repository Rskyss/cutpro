using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace CutPro {
static class Geo {
    public static Rectangle Box(Point a,Point b) {
        return Rectangle.FromLTRB(Math.Min(a.X,b.X),Math.Min(a.Y,b.Y),Math.Max(a.X,b.X),Math.Max(a.Y,b.Y));
    }
    public static int Clamp(int n,int a,int b) { return Math.Max(a,Math.Min(n,b)); }
    public static Rectangle Fit(Rectangle r,Rectangle area) {
        r.X=Clamp(r.X,area.X,area.Right-r.Width);
        r.Y=Clamp(r.Y,area.Y,area.Bottom-r.Height);
        return r;
    }
    // Clockwise from the upper left, including side midpoints.
    public static Point Handle(Rectangle r,int i) {
        return new Point(i==1||i==5?r.Left+r.Width/2:i>=2&&i<=4?r.Right:r.Left,
            i==3||i==7?r.Top+r.Height/2:i<=2?r.Top:r.Bottom);
    }
    public static int Grip(Rectangle r,Point p,int tolerance) {
        for(int i=0;i<8;i++) {
            Point q=Handle(r,i);
            if(Math.Abs(p.X-q.X)<=tolerance && Math.Abs(p.Y-q.Y)<=tolerance)return i;
        }
        return -1;
    }
    public static Rectangle Resize(Rectangle r,int i,Point p) {
        Point a=Handle(r,(i+4)%8);
        if(i==1||i==5){a.X=r.Left;p.X=r.Right;}
        if(i==3||i==7){a.Y=r.Top;p.Y=r.Bottom;}
        return Box(a,p);
    }
}

static class Hotkey {
    public static bool Valid(Keys k) {
        Keys key=k&Keys.KeyCode;
        if(key>=Keys.F1 && key<=Keys.F12)return true;
        return (k&(Keys.Control|Keys.Alt))!=0 && ((key>=Keys.A&&key<=Keys.Z)||
            (key>=Keys.D0&&key<=Keys.D9)||key==Keys.Space||key==Keys.PrintScreen);
    }
    public static string Label(Keys k) {
        var key=k&Keys.KeyCode;
        return ((k&Keys.Control)!=0?"Ctrl+":"")+((k&Keys.Alt)!=0?"Alt+":"")+
            ((k&Keys.Shift)!=0?"Shift+":"")+(key>=Keys.D0&&key<=Keys.D9?((int)key-48).ToString():key.ToString());
    }
}

sealed class Mark {
    public readonly int Tool;
    public Color Ink;
    public int Weight;
    public string Text="";
    public List<Point> Path=new List<Point>();
    public Mark(int tool,Point start,Color color,int weight) {
        Tool=tool;Ink=color;Weight=weight;Path.Add(start);
    }
    public void End(Point p) {
        if(Tool>=5)return;
        if(Path.Count==1 || Tool==3 || Tool==4) {
            if(Path[Path.Count-1]!=p)Path.Add(p);
        } else Path[1]=p;
    }
    public void Move(int x,int y) {
        for(int i=0;i<Path.Count;i++)Path[i]=new Point(Path[i].X+x,Path[i].Y+y);
    }
    public Font Font(){return new Font("Microsoft YaHei UI",12+Weight*3,FontStyle.Bold,GraphicsUnit.Pixel);}
    public Rectangle Bounds {
        get {
            Point a=Path[0];
            if(Tool==5)using(var f=Font())return new Rectangle(a,TextRenderer.MeasureText(Text,f));
            if(Tool==6){int radius=10+Weight;return new Rectangle(a.X-radius,a.Y-radius,radius*2,radius*2);}
            int l=a.X,t=a.Y,r=l,b=t;
            foreach(var p in Path){l=Math.Min(l,p.X);r=Math.Max(r,p.X);t=Math.Min(t,p.Y);b=Math.Max(b,p.Y);}
            return Rectangle.FromLTRB(l,t,r,b);
        }
    }
    public bool Hit(Point p) {
        Rectangle r=Bounds;
        int pad=Tool==4?Weight*4:Weight+4;
        if(!Rectangle.Inflate(r,pad,pad).Contains(p))return false;
        if(Tool>=5 || Path.Count<2)return true;
        if(Tool==0)return !Rectangle.Inflate(r,-pad,-pad).Contains(p);
        using(var shape=new GraphicsPath())
        using(var pen=new Pen(Color.Black,pad*2)) {
            if(Tool==1&&r.Width>0&&r.Height>0)shape.AddEllipse(r);
            else shape.AddLines(Path.ToArray());
            return shape.IsOutlineVisible(p,pen);
        }
    }
    public void Scale(List<Point> original,Rectangle from,Rectangle to) {
        for(int i=0;i<original.Count;i++) {
            var p=original[i];
            Path[i]=new Point(to.Left+(p.X-from.Left)*to.Width/Math.Max(1,from.Width),
                to.Top+(p.Y-from.Top)*to.Height/Math.Max(1,from.Height));
        }
    }
    public void Draw(Graphics g,Bitmap source) {
        Rectangle r=Bounds;
        Point a=Path[0],b=Path[Path.Count-1];
        using(var brush=new SolidBrush(Ink))
        using(var pen=new Pen(Ink,Weight){StartCap=LineCap.Round,EndCap=LineCap.Round,LineJoin=LineJoin.Round}) {
            switch(Tool) {
                case 0:g.DrawRectangle(pen,r);break;
                case 1:if(r.Width>0&&r.Height>0)g.DrawEllipse(pen,r);break;
                case 2:using(var cap=new AdjustableArrowCap(4,5)) {pen.CustomEndCap=cap;g.DrawLine(pen,a,b);}break;
                case 3:if(Path.Count>1)g.DrawLines(pen,Path.ToArray());
                    else g.FillEllipse(brush,a.X-Weight/2,a.Y-Weight/2,Weight,Weight);break;
                case 4:Mosaic(g,source);break;
                case 5:using(var f=Font())g.DrawString(Text,f,brush,a);break;
                case 6:g.FillEllipse(brush,r);
                    using(var font=new Font("Segoe UI",r.Height*.53f,FontStyle.Bold,GraphicsUnit.Pixel))
                    using(var format=new StringFormat{Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center})
                        g.DrawString(Text,font,Ink.GetBrightness()>.84?Brushes.Black:Brushes.White,r,format);
                    break;
            }
        }
    }
    void Mosaic(Graphics g,Bitmap src) {
        int tile=Weight+6, radius=Weight*4;
        Rectangle area=Rectangle.Intersect(Rectangle.Inflate(Bounds,radius+1,radius+1),new Rectangle(Point.Empty,src.Size));
        if(area.IsEmpty)return;
        var state=g.Save();
        try {
            using(var path=new GraphicsPath()) {
                if(Path.Count==1)path.AddEllipse(Path[0].X-radius,Path[0].Y-radius,2*radius,2*radius);
                else {
                    path.AddLines(Path.ToArray());
                    using(var pen=new Pen(Color.Black,2*radius){LineJoin=LineJoin.Round,StartCap=LineCap.Round,EndCap=LineCap.Round})path.Widen(pen);
                }
                g.SetClip(path,CombineMode.Intersect);
            }
            using(var small=new Bitmap(Math.Max(1,area.Width/tile),Math.Max(1,area.Height/tile))) {
                using(var temp=Graphics.FromImage(small)) {
                    temp.InterpolationMode=InterpolationMode.HighQualityBilinear;
                    temp.DrawImage(src,new Rectangle(Point.Empty,small.Size),area,GraphicsUnit.Pixel);
                }
                g.InterpolationMode=InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode=PixelOffsetMode.Half;
                g.DrawImage(small,area,0,0,small.Width,small.Height,GraphicsUnit.Pixel);
            }
        } finally {g.Restore(state);}
    }
}

sealed class DrawingDoc {
    public readonly List<Mark> Items=new List<Mark>();
    public readonly Bitmap Source;
    public DrawingDoc(Bitmap source){Source=source;}
    public void Render(Graphics g,Rectangle crop) {
        var state=g.Save();
        g.SetClip(crop,CombineMode.Intersect);
        g.SmoothingMode=SmoothingMode.AntiAlias;
        foreach(var m in Items)m.Draw(g,Source);
        g.Restore(state);
    }
    public Bitmap Export(Rectangle crop) {
        var result=Source.Clone(crop,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using(var g=Graphics.FromImage(result)) {
            g.TranslateTransform(-crop.X,-crop.Y);
            Render(g,crop);
        }
        return result;
    }
}
}
