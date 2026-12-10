using System;
using System.Drawing;
using System.Linq;

namespace CutPro
{
    internal static class ReadingTests
    {
        static void Check(bool ok, string why)
        {
            if (!ok) throw new Exception(why);
        }

        public static void Run()
        {
            var protocol = System.Net.ServicePointManager.SecurityProtocol;
            Check((int)protocol == 0 || (protocol & System.Net.SecurityProtocolType.Tls12) != 0,
                "Runtime defaults cannot negotiate modern HTTPS: " + protocol);
            Check(Reading.Endpoint(" https://example.org/v1/ ").AbsoluteUri == "https://example.org/v1/chat/completions", "Base URL");
            Check(Reading.Endpoint("https://example.org/chat/completions/").AbsoluteUri == "https://example.org/chat/completions", "Full URL");
            bool rejected = false;
            try { Reading.Endpoint("http://example.org/v1"); }
            catch (ArgumentException) { rejected = true; }
            Check(rejected, "Do not send API keys over remote plaintext HTTP");
            Check(Reading.Translations(" ```json\n[\"甲\",\"乙\"]\n```", 2).SequenceEqual(new[]{"甲", "乙"}), "Fenced JSON translations");
            rejected = false;
            try { Reading.Translations("[\"甲\"]", 2); }
            catch (FormatException) { rejected = true; }
            Check(rejected, "Do not overlay mismatched translations");
            Check(Reading.Reply("{\"choices\":[{\"message\":{\"content\":\"回答\"}}]}") == "回答", "Chat response");
            var config = new Reading.Config { Key = "synthetic-test-token", Url = "https://example.org/v1", Text = "text", Vision = "vision" };
            Check(!config.IsVerified, "Untested credentials must not enable AI");
            config.MarkVerified();
            byte[] saved = config.Encode();
            var switched = Reading.Config.Decode(saved);
            Check(switched.IsVerified, "Verified credentials lost on reload");
            switched.Url = "https://other.example.org/v1";
            Check(!switched.IsVerified && !config.SameAs(switched), "Provider switch reused previous verification");
            Check(!System.Text.Encoding.UTF8.GetString(saved).Contains(config.Key), "Plaintext key");
            Check(Reading.Config.Decode(saved).Key == config.Key, "Protected settings round trip");

            var malformed = new Reading.Config { Key = "synthetic\nvalue" };
            rejected = false;
            try { malformed.Validate(); }
            catch (ArgumentException e) { rejected = !e.Message.Contains("synthetic"); }
            Check(rejected, "Reject line breaks without exposing the API key");
            var corrected = Reading.WithEdits(new[] {
                new Reading.Line { Text = "old", Bounds = new Rectangle(10, 12, 90, 18) },
                new Reading.Line { Text = "word", Bounds = new Rectangle(10, 32, 90, 18) }
            }, "new\r\nword");
            Check(corrected[0].Text == "new" && corrected[0].Bounds.X == 10, "Keep edited OCR text and matching positions");
            var merged = Reading.WithEdits(corrected, "new word");
            Check(merged.Length == 1 && merged[0].Text == "new word" && merged[0].Bounds.IsEmpty, "Do not overlay after editing line count");

            var turns = new[] { "第一问", "回答", "第二问" };
            var payload = Reading.Chat(config, "data:image/jpeg;base64,AAA", turns);
            Check(payload.Split(new[]{"data:image/jpeg"}, StringSplitOptions.None).Length == 2, "Attach the screenshot once");
            Check(payload.Contains("第一问") && payload.Contains("第二问") && payload.Contains("assistant") && payload.Contains("vision"), "Multi-turn history");
            Check(!payload.Contains(config.Key), "The token belongs only in the HTTP header");
            Check(payload.Contains("\"stream\":true"), "Ask AI should request incremental text");
            var chunks = new System.Collections.Generic.List<string>();
            string wire = ": event\n\ndata: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"content\":\"你\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"content\":\"好\"}}]}\n\ndata: [DONE]\n\n";
            var streamed = Reading.ReadEvents(new System.IO.StringReader(wire), chunks.Add, System.Threading.CancellationToken.None).GetAwaiter().GetResult();
            Check(streamed=="你好" && chunks.SequenceEqual(new[]{"你","好"}), "SSE events arrived in order");
            var panel = Reading.Settings();
            panel.Measure(new System.Windows.Size(430, double.PositiveInfinity));
            Check(panel.DesiredSize.Height > 0 && panel.DesiredSize.Width <= 430, "Embedded AI settings size");

            using (var bitmap = new Bitmap(600, 150))
            {
                using (var g = Graphics.FromImage(bitmap))
                using (var font = new Font("Arial", 48, FontStyle.Bold))
                {
                    g.Clear(Color.White);
                    g.DrawString("12345678", font, Brushes.Black, 60, 36);
                }
                for (int mode = 0; mode < 3; mode++)
                {
                    var window = new Reading.Reader(new Bitmap(bitmap), mode);
                    var body = (System.Windows.FrameworkElement)window.Content;
                    body.Measure(new System.Windows.Size(640, 530));
                    Check(body.DesiredSize.Width <= 640 && body.DesiredSize.Height > 0, "Reader window should fit available width");
                    window.Close();
                }

                if (Windows.Media.Ocr.OcrEngine.AvailableRecognizerLanguages.Count == 0)
                {
                    Console.WriteLine("Skipping OCR image check: no Windows OCR language pack installed.");
                    return;
                }
                var lines = System.Threading.Tasks.Task.Run(() => Reading.Recognize(bitmap)).GetAwaiter().GetResult();
                Check(lines.Any(l => l.Text.Replace(" ", "").Contains("12345678") && l.Bounds.Contains(150, 80)), "Offline OCR numbers and bounds");
                using (var result = Reading.Overlay(bitmap, lines, lines.Select(x => "Test").ToArray()))
                {
                    Check(result.Size == bitmap.Size, "Overlay changed screenshot dimensions");
                    Check(result.GetPixel(1, 1).ToArgb() == Color.White.ToArgb(), "Overlay changed background outside OCR");
                    bool changed = false;
                    for (int x = 70; x < 300; x++)
                        if (result.GetPixel(x, 75) != bitmap.GetPixel(x, 75)) changed = true;
                    Check(changed, "Overlay did not replace text");
                }
            }
        }
    }
}
