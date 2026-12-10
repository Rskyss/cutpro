using System;
using System.Drawing;
using System.Windows.Forms;
namespace CutPro {
sealed class EditorTests : Editor {
    EditorTests(Bitmap image):base(image,new Rectangle(-100,0,image.Width,image.Height),0){}
    void Drag(int x,int y,int a,int b) {
        OnMouseDown(new MouseEventArgs(MouseButtons.Left,1,x,y,0));
        OnMouseMove(new MouseEventArgs(MouseButtons.Left,0,a,b,0));
        OnMouseUp(new MouseEventArgs(MouseButtons.Left,1,a,b,0));
    }
    public static void Run(){
        var img=new Bitmap(1024,640);
        using(var g=Graphics.FromImage(img))g.Clear(Color.SteelBlue);
        using(var e=new EditorTests(img)) {
            e.Drag(120,80,896,480);
            if(e.Selection!=new Rectangle(120,80,776,400))throw new Exception("selection");
            e.OnKeyDown(new KeyEventArgs(Keys.R));
            e.Drag(260,160,520,300);
            if(e.Document.Items.Count!=1)throw new Exception("rect hotkey");
            using(var preview=new Bitmap(img.Width,img.Height))
            using(var g=Graphics.FromImage(preview)) {
                e.OnPaint(new PaintEventArgs(g,e.ClientRectangle));
                preview.Save(System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"editor.png"));
            }
            e.OnKeyDown(new KeyEventArgs(Keys.Delete));
            if(e.Document.Items.Count!=0)throw new Exception("delete");
            e.OnKeyDown(new KeyEventArgs(Keys.N));
            e.Drag(200,150,200,150);
            e.Drag(400,150,400,150);
            e.Drag(200,150,200,150);
            e.OnKeyDown(new KeyEventArgs(Keys.Delete));
            e.Drag(600,150,600,150);
            if(e.Document.Items[1].Text!="3")throw new Exception("step number reused");
            e.Drag(25,25,360,280);
            if(e.Selection!=new Rectangle(25,25,335,255)||e.Document.Items.Count!=0)throw new Exception("drag outside to reselect");
            Console.WriteLine("PASS editor selection, annotation, toolbar render and delete");
        }
    }
}
}
