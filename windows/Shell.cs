using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using F=System.Windows.Forms;
using D=System.Drawing;
[assembly:System.Reflection.AssemblyTitle("CutPro")]
[assembly:System.Reflection.AssemblyProduct("CutPro for Windows")]
[assembly:System.Reflection.AssemblyVersion("0.2.3.0")]
// Direct csc builds otherwise inherit the legacy .NET 4.0 TLS defaults.
[assembly:System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]

namespace CutPro {
static class Prefs {
    public static readonly string[] Colors={"#6366F1","#2563EB","#0D9488","#EA580C","#F8FAFC"};
    public static readonly string[] Themes={"极光靛紫","苹果钴蓝","青岚翡翠","炽焰暖橙","石墨极简"};
    public static readonly string[] Titles={"截图","长截图","录屏 / GIF"};
    public static readonly F.Keys[] Shortcuts={F.Keys.Control|F.Keys.Alt|F.Keys.A,F.Keys.Control|F.Keys.Alt|F.Keys.L,F.Keys.Control|F.Keys.Alt|F.Keys.R};
    public static int Theme;
    public static D.Color Accent {get{return D.ColorTranslator.FromHtml(Colors[Theme]);}}
    public static string ButtonColor {get{return Theme==4?"#52525B":Colors[Theme];}}
    public static string Folder=Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
    static string file=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"CutPro","preferences.txt");
    public static void Load() {
        if(!File.Exists(file))return;
        string[] lines=File.ReadAllLines(file);
        if(lines.Length!=5)return;
        int n;
        if(int.TryParse(lines[0],out n)&&n>=0&&n<5)Theme=n;
        if(Directory.Exists(lines[1]))Folder=lines[1];
        for(int i=0;i<3;i++)
            if(int.TryParse(lines[i+2],out n)&&Hotkey.Valid((F.Keys)n))Shortcuts[i]=(F.Keys)n;
    }
    public static void Save() {
        Directory.CreateDirectory(Path.GetDirectoryName(file));
        File.WriteAllLines(file,new[]{Theme.ToString(),Folder}.Concat(Shortcuts.Select(k=>((int)k).ToString())));
    }
}
static class Shell {
    [DllImport("user32.dll")]static extern bool RegisterHotKey(IntPtr h,int id,int mods,int key);
    [DllImport("user32.dll")]static extern bool UnregisterHotKey(IntPtr h,int id);
    [DllImport("user32.dll")]static extern bool SetForegroundWindow(IntPtr hwnd);
    static HwndSource hook;
    static F.NotifyIcon tray;
    static Window menu,settings;
    static Editor editor;
    static bool pending;
    static bool[] registered=new bool[3];
    static Button[] combos=new Button[3];
    static int recording=-1;
    static Application app;
    static void Bind(bool enabled) {
        for(int i=0;i<3;i++){
            if(registered[i])UnregisterHotKey(hook.Handle,i+1);
            var k=Prefs.Shortcuts[i];
            int mods=((k&F.Keys.Control)!=0?2:0)|((k&F.Keys.Alt)!=0?1:0)|((k&F.Keys.Shift)!=0?4:0);
            registered[i]=enabled&&RegisterHotKey(hook.Handle,i+1,mods|0x4000,(int)(k&F.Keys.KeyCode));
            if(combos[i]!=null){
                combos[i].Content=Hotkey.Label(k)+(enabled&&!registered[i]?"  · 已占用":"");
                combos[i].Foreground=enabled&&!registered[i]?Brushes.Firebrick:Brush("#414152");
            }
        }
    }
    static IntPtr Message(IntPtr hwnd,int msg,IntPtr w,IntPtr l,ref bool handled){
        if(msg==0x312){handled=true;Capture(w.ToInt32()-1);}
        return IntPtr.Zero;
    }
    [STAThread] public static void Main(string[] args) {
        bool created;
        using(var mutex=new Mutex(true,@"Local\CutPro.Windows",out created)){
            if(!created){MessageBox.Show("CutPro 正在运行，请点击系统托盘中的剪刀图标。","CutPro");return;}
            app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};
            System.Windows.Forms.Integration.WindowsFormsHost.EnableWindowsFormsInterop();
            app.DispatcherUnhandledException+=(s,e)=>{e.Handled=true;Error(e.Exception);};
            F.Application.ThreadException+=(s,e)=>Error(e.Exception);
            try {
                Prefs.Load();
                hook=new HwndSource(new HwndSourceParameters("CutPro.Hotkeys"){Width=0,Height=0,WindowStyle=0});
                hook.AddHook(Message);
                Bind(true);
                tray=new F.NotifyIcon{Icon=D.Icon.ExtractAssociatedIcon(F.Application.ExecutablePath),Text="CutPro · 截图工具",Visible=true};
                tray.MouseClick+=(s,e)=>Toggle();
                app.Startup+=(s,e)=>{
                    if(args.Contains("--capture"))Capture(0);
                    else if(args.Contains("--settings"))Settings();
                    else if(!args.Contains("--quiet"))Toggle(true);
                };
                app.Run();
            } catch(Exception e){Error(e);}
            finally {
                if(tray!=null){tray.Visible=false;tray.Dispose();}
                if(hook!=null){Bind(false);hook.Dispose();}
            }
        }
    }
    public static void Error(Exception e){MessageBox.Show(e.Message,"CutPro",MessageBoxButton.OK,MessageBoxImage.Warning);}
    static async void Capture(int mode) {
        if(editor!=null||pending)return;
        pending=true;
        try {
            if(menu!=null)menu.Close();
            await System.Threading.Tasks.Task.Delay(155);
            editor=Editor.Snapshot(mode);
            editor.FormClosed+=(s,e)=>editor=null;
            editor.Show();SetForegroundWindow(editor.Handle);editor.Activate();
        }catch(Exception e){editor=null;Error(e);}finally{pending=false;}
    }
    static SolidColorBrush Brush(string s){return new SolidColorBrush((Color)ColorConverter.ConvertFromString(s));}
    static TextBlock Text(string text,double size,string color) {
        return new TextBlock{Text=text,FontSize=size,Foreground=Brush(color),VerticalAlignment=VerticalAlignment.Center};
    }
    static Button Btn(object content,Action action,bool dark=false){
        var b=new Button{Content=content,Cursor=Cursors.Hand,BorderThickness=new Thickness(1),
            Foreground=dark?Brushes.White:Brush("#353545"),Background=Brush(dark?"#12FFFFFF":"#F6F6F9"),
            BorderBrush=Brush(dark?"#18FFFFFF":"#16000000"),Padding=new Thickness(10,4,10,4),
            HorizontalContentAlignment=HorizontalAlignment.Stretch};
        var border=new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty,new CornerRadius(dark?9:6));
        border.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Button.BackgroundProperty));
        border.SetValue(Border.BorderBrushProperty,new TemplateBindingExtension(Button.BorderBrushProperty));
        border.SetValue(Border.BorderThicknessProperty,new TemplateBindingExtension(Button.BorderThicknessProperty));
        border.SetValue(Border.PaddingProperty,new TemplateBindingExtension(Button.PaddingProperty));
        var presenter=new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center);
        border.AppendChild(presenter);
        b.Template=new ControlTemplate(typeof(Button)){VisualTree=border};
        b.MouseEnter+=(s,e)=>b.Background=Brush(dark?"#48"+Prefs.Colors[Prefs.Theme].Substring(1):"#E9E9F1");
        b.MouseLeave+=(s,e)=>b.Background=Brush(dark?"#12FFFFFF":"#F6F6F9");
        b.Click+=(s,e)=>action();
        return b;
    }
    static DockPanel Row(UIElement left,UIElement right) {
        var row=new DockPanel();
        DockPanel.SetDock(right,Dock.Right);
        row.Children.Add(right);row.Children.Add(left);return row;
    }
    static void Toggle(bool startup=false) {
        if(menu!=null){menu.Close();return;}
        var win=MenuContent();
        menu=win;
        // Closing a focused popup can synchronously raise Deactivated.
        // Clear the reference before that event can request a second Close.
        win.Closing+=(s,e)=>{if(menu==win)menu=null;};
        win.Deactivated+=(s,e)=>{if(menu==win)win.Close();};
        var p=F.Cursor.Position;
        var area=F.Screen.FromPoint(p).WorkingArea;
        win.SourceInitialized+=(s,e)=>{
            var matrix=PresentationSource.FromVisual(win).CompositionTarget.TransformFromDevice;
            double dx=matrix.M11,dy=matrix.M22;
            win.Left=Math.Max(area.Left*dx,Math.Min(area.Right*dx-252,startup?area.Right*dx-256:p.X*dx-122));
            win.Top=Math.Max(area.Top*dy,Math.Min(area.Bottom*dy-202,startup?area.Bottom*dy-206:p.Y*dy-196));
        };
        win.Show();SetForegroundWindow(new WindowInteropHelper(win).Handle);win.Activate();
    }
    internal static Window MenuContent(){
        var win=new Window{Title="CutPro",Width=244,SizeToContent=SizeToContent.Height,WindowStyle=WindowStyle.None,
            ResizeMode=ResizeMode.NoResize,AllowsTransparency=true,Topmost=true,ShowInTaskbar=false,Background=Brushes.Transparent,
            FontFamily=new FontFamily("Microsoft YaHei UI")};
        var panel=new StackPanel();
        win.Content=new Border{Child=panel,CornerRadius=new CornerRadius(14),Background=Brush("#F518181C"),
            BorderBrush=Brush("#30FFFFFF"),BorderThickness=new Thickness(1),Padding=new Thickness(10)};
        string[] icons={"\uE8C6","\uE8A5","\uE714"};
        for(int i=0;i<3;i++){
            int mode=i;
            var label=new StackPanel{Orientation=Orientation.Horizontal};
            var icon=Text(icons[i],15,"White");icon.FontFamily=new FontFamily("Segoe MDL2 Assets");icon.Width=29;
            label.Children.Add(icon);label.Children.Add(Text(Prefs.Titles[i],13,"White"));
            var capsule=new Border{Background=Brush("#1EFFFFFF"),CornerRadius=new CornerRadius(5),Padding=new Thickness(6,2,6,2),
                VerticalAlignment=VerticalAlignment.Center,Child=Text(Hotkey.Label(Prefs.Shortcuts[i]),10.5,"#EEEEF2")};
            var b=Btn(Row(label,capsule),()=>Capture(mode),true);b.Height=38;b.Margin=new Thickness(0,0,0,6);
            panel.Children.Add(b);
        }
        panel.Children.Add(new Border{Height=1,Background=Brush("#22FFFFFF"),Margin=new Thickness(1,3,1,6)});
        var gear=Text("\uE713",13,"#DDDDDF");gear.FontFamily=new FontFamily("Segoe MDL2 Assets");gear.Width=20;
        var setting=Btn(Row(gear,Text("设置",12,"#DDDDDF")),()=>{win.Close();Settings();},true);
        var exit=Btn(Text("退出",12,"#BBBBBF"),()=>{
            if(Recorder.IsBusy){MessageBox.Show("请先停止录屏并等待保存完成。","CutPro");return;}
            app.Shutdown();
        },true);
        foreach(var b in new[]{setting,exit}){b.Background=b.BorderBrush=Brushes.Transparent;b.Padding=new Thickness(4);b.MouseLeave+=(s,e)=>b.Background=Brushes.Transparent;}
        setting.HorizontalAlignment=HorizontalAlignment.Left;
        panel.Children.Add(Row(setting,exit));
        win.PreviewKeyDown+=(s,e)=>{if(e.Key==Key.Escape)win.Close();};
        return win;
    }
    static void Group(StackPanel parent,string title,FrameworkElement content){
        var caption=Text(title,12,"#686873");caption.Margin=new Thickness(4,14,0,6);caption.FontWeight=FontWeights.SemiBold;
        parent.Children.Add(caption);
        parent.Children.Add(new Border{Child=content,Background=Brushes.White,BorderBrush=Brush("#15000000"),
            BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(10),Padding=new Thickness(14,4,14,4)});
    }
    static void Line(StackPanel group,string title,FrameworkElement control) {
        if(group.Children.Count>0)group.Children.Add(new Border{Height=1,Background=Brush("#10000000")});
        control.VerticalAlignment=VerticalAlignment.Center;
        var row=Row(Text(title,13,"#27272D"),control);row.Height=44;group.Children.Add(row);
    }
    static void Settings() {
        if(settings!=null){settings.WindowState=WindowState.Normal;settings.Activate();return;}
        var win=settings=new Window{Title="CutPro 设置",Width=514,Height=Math.Min(750,SystemParameters.WorkArea.Height*.9),
            MinWidth=495,MinHeight=350,WindowStartupLocation=WindowStartupLocation.CenterScreen,
            Background=Brush("#F4F4F7"),FontFamily=new FontFamily("Microsoft YaHei UI"),FontSize=13};
        var panel=new StackPanel{Margin=new Thickness(18,2,18,20)};
        win.Content=new ScrollViewer{Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
        var keys=new StackPanel();
        for(int i=0;i<3;i++){
            int index=i;
            combos[i]=Btn("",()=>{Bind(false);recording=index;combos[index].Content="请按组合键 · Esc 取消";});
            Line(keys,new[]{"截图","滚动长截图","区域录屏 / GIF"}[i],combos[i]);
        }
        Group(panel,"快捷键",keys);Bind(true);
        win.PreviewKeyDown+=(s,e)=>{
            if(recording<0)return;
            e.Handled=true;
            var key=e.Key==Key.System?e.SystemKey:e.Key;
            var k=(F.Keys)KeyInterop.VirtualKeyFromKey(key)|F.Control.ModifierKeys;
            if(key!=Key.Escape){
                if(!Hotkey.Valid(k)){combos[recording].Content="Ctrl / Alt + 字母、数字或 F1–F12";return;}
                if(Prefs.Shortcuts.Where((x,i)=>i!=recording).Contains(k)){combos[recording].Content="快捷键重复，请重新输入";return;}
                Prefs.Shortcuts[recording]=k;Prefs.Save();
            }
            recording=-1;Bind(true);
        };
        win.Deactivated+=(s,e)=>{if(recording>=0){recording=-1;Bind(true);}};
        win.Closed+=(s,e)=>{settings=null;recording=-1;combos=new Button[3];Bind(true);};
        var general=new StackPanel();
        var colors=new StackPanel{Orientation=Orientation.Horizontal};
        Action refresh=()=>{
            for(int j=0;j<5;j++){
                var c=(Border)colors.Children[j];
                c.BorderBrush=j==Prefs.Theme?((Border)c.Child).Background:Brushes.Transparent;
            }
        };
        for(int i=0;i<5;i++){
            int ix=i;
            var dot=new Border{Width=16,Height=16,CornerRadius=new CornerRadius(8),Background=Brush(i==4?"#18181B":Prefs.Colors[i])};
            var ring=new Border{Child=dot,Width=24,Height=24,BorderThickness=new Thickness(2),CornerRadius=new CornerRadius(12),ToolTip=Prefs.Themes[i],
                Cursor=Cursors.Hand,Margin=new Thickness(5,0,0,0),Background=Brushes.Transparent};
            ring.MouseLeftButtonDown+=(s,e)=>{Prefs.Theme=ix;refresh();Prefs.Save();};
            colors.Children.Add(ring);
        }
        refresh();Line(general,"强调色",colors);
        var folder=Text(Prefs.Folder,12,"#444451");folder.TextTrimming=TextTrimming.CharacterEllipsis;folder.MaxWidth=300;
        Line(general,"保存位置",Btn(folder,()=>{
            using(var dlg=new F.FolderBrowserDialog{SelectedPath=Prefs.Folder})
                if(dlg.ShowDialog()==F.DialogResult.OK){folder.Text=Prefs.Folder=dlg.SelectedPath;Prefs.Save();}
        }));
        Group(panel,"常规",general);Group(panel,"AI 助手",Reading.Settings());
        var about=new StackPanel();
        Line(about,"CutPro  ·  Windows  0.2.3",Btn("查看发布版本 ↗",()=>System.Diagnostics.Process.Start("https://github.com/Rskyss/cutpro/releases")));
        Group(panel,"关于",about);win.Show();
    }
}
}
