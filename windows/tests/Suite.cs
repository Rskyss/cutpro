using System;
namespace CutPro {
static class Suite {
    [STAThread] public static int Main() {
        try {
            CoreTests.Main();
            EditorTests.Run();
            ScrollTests.Run();
            ReadingTests.Run();
            Console.WriteLine("PASS OCR/settings, translation overlay, API validation and streaming");
            RecorderTests.Run();
            Console.WriteLine("PASS H.264 MP4 and animated GIF decode, orientation and pause timing");
            Console.WriteLine("PASS CutPro Windows");
            return 0;
        } catch(Exception e) { Console.Error.WriteLine(e); return 1; }
    }
}
}
