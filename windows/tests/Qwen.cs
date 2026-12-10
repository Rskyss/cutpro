using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Text;
using System.Web.Script.Serialization;
namespace CutPro {
static class Qwen {
    static readonly Reading.Config Config=new Reading.Config{
        Url="https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1",
        Text="qwen3.8-flash",Vision="qwen3.8-flash"
    };
    static readonly MethodInfo Send=typeof(Reading).GetMethod("Send",BindingFlags.Static|BindingFlags.NonPublic);
    static readonly MethodInfo Payload=typeof(Reading).GetMethod("Payload",BindingFlags.Static|BindingFlags.NonPublic);
    static string Body(string content,bool probe){
        return (string)Payload.Invoke(null,new object[]{Config.Text,new object[]{new {role="user",content=content}},probe,false});
    }
    static string Request(string label,string body,bool testing=false,bool stream=false){
        var sw=Stopwatch.StartNew();int chunks=0;long first=-1;
        Action<string> emit=s=>{if(s.Length!=0&&chunks++==0)first=sw.ElapsedMilliseconds;};
        using(var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(testing?15:50))){
            var task=(Task<string>)Send.Invoke(null,new object[]{Config,body,deadline.Token,testing,stream?emit:null});
            var output=task.GetAwaiter().GetResult();
            Console.WriteLine("{0}: HTTP success {1}ms chars={2} chunks={3} first={4}ms",label,sw.ElapsedMilliseconds,output.Length,chunks,first);
            return output;
        }
    }
    static void Check(bool ok,string name){if(!ok)throw new InvalidDataException(name);Console.WriteLine("PASS "+name);}
    static string TestImage(){
        using(var b=new Bitmap(480,280))
        using(var g=Graphics.FromImage(b))
        using(var buf=new MemoryStream()){
            g.Clear(Color.White);
            g.FillRectangle(Brushes.RoyalBlue,28,52,172,172);
            g.FillEllipse(Brushes.Red,282,56,164,164);
            b.Save(buf,System.Drawing.Imaging.ImageFormat.Jpeg);
            return "data:image/jpeg;base64,"+Convert.ToBase64String(buf.ToArray());
        }
    }
    public static int Main(){
        Console.WriteLine("Qwen Token Plan / "+Config.Text+" / up to four requests. Key (hidden):");
        if(Console.IsInputRedirected)return 2;
        var input=new StringBuilder();
        while(true){
            var key=Console.ReadKey(true);
            if(key.Key==ConsoleKey.Enter)break;
            if(key.Key==ConsoleKey.Escape)return 2;
            if(key.Key==ConsoleKey.Backspace){if(input.Length>0)input.Length--;}
            else if(key.KeyChar>32)input.Append(key.KeyChar);
        }
        Config.Key=input.ToString();input.Clear();
        if(Config.Key.Length<20){Console.WriteLine("Missing input");return 2;}
        try{
            Request("settings probe",Body("hi",true),true);
            Config.MarkVerified();
            var rows=Reading.Translations(Request("translation",Body("Translate each item into Simplified Chinese. Only a JSON array of two strings, preserving numbers: [\"Save image 4821\",\"Copy text 7539\"]",false)),2);
            Check(rows[0].Contains("4821")&&rows[0].Contains("保存")&&rows[1].Contains("7539")&&rows[1].Contains("复制"),"two aligned translations");
            string img=TestImage(),q="请分别写出左边和右边图形的颜色和形状，中文，只写结果。";
            var a=Request("vision",Reading.Chat(Config,img,new[]{q}),false,true);
            Check(a.Contains("蓝")&&a.Contains("红")&&a.Contains("方")&&a.Contains("圆")&&a.IndexOf("蓝")<a.IndexOf("红"),"blue square and red circle");
            var b=Request("follow-up",Reading.Chat(Config,img,new[]{q,a,"把你上次答案里右侧图形的颜色用英文大写写出，只写一个单词。"}),false,true);
            Check(b.Trim().ToUpperInvariant().Contains("RED"),"follow-up");
            return 0;
        }catch(Exception e){
            for(;e!=null;e=e.InnerException) {
                Console.WriteLine("FAIL "+e.GetType().Name);
                if(e is InvalidOperationException || e is InvalidDataException || e is FormatException)
                    Console.WriteLine(e.Message.Replace(Config.Key,"[redacted]"));
                if(e is System.Net.WebException)Console.WriteLine(((System.Net.WebException)e).Status);
            }
            return 1;
        }finally{Config.Key="";}
    }
}
}
