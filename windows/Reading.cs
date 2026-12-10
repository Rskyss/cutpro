using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using D = System.Drawing;
using Imaging = System.Drawing.Imaging;

namespace CutPro
{
    internal static class Reading
    {
        static JavaScriptSerializer Json { get { return new JavaScriptSerializer { MaxJsonLength = 16000000 }; } }

        internal sealed class Config
        {
            public string Url = "https://dashscope.aliyuncs.com/compatible-mode/v1";
            public string Key = "";
            public string Text = "qwen-turbo";
            public string Vision = "qwen-vl-plus";
            public string Verification;
            string Fingerprint()
            {
                using (var hash = SHA256.Create())
                    return Convert.ToBase64String(hash.ComputeHash(Encoding.UTF8.GetBytes(Json.Serialize(new[] { Url, Key, Text, Vision }))));
            }
            internal bool IsVerified { get { return !string.IsNullOrWhiteSpace(Key) && Verification == Fingerprint(); } }
            internal void MarkVerified() { Verification = Fingerprint(); }
            internal bool SameAs(Config other) { return other != null && Fingerprint() == other.Fingerprint(); }

            static readonly string FileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CutPro", "ai.dat");

            internal byte[] Encode()
            {
                return ProtectedData.Protect(Encoding.UTF8.GetBytes(Json.Serialize(this)), null, DataProtectionScope.CurrentUser);
            }

            internal static Config Decode(byte[] data)
            {
                return Json.Deserialize<Config>(Encoding.UTF8.GetString(ProtectedData.Unprotect(data, null, DataProtectionScope.CurrentUser)));
            }

            internal static Config Read()
            {
                return File.Exists(FileName) ? Decode(File.ReadAllBytes(FileName)) : new Config();
            }

            internal void Save()
            {
                Directory.CreateDirectory(Path.GetDirectoryName(FileName));
                byte[] data = Encode();
                File.WriteAllBytes(FileName, data);
            }

            internal void Validate()
            {
                Endpoint(Url);
                if (Key.Any(ch => ch <= 32 || ch >= 127))
                    throw new ArgumentException("密钥中含有空白或无效字符，请重新填写");
                if (string.IsNullOrWhiteSpace(Text) || string.IsNullOrWhiteSpace(Vision))
                    throw new ArgumentException("请填写翻译模型和视觉模型");
            }
        }

        public static bool Ready
        {
            get
            {
                try { var c = Config.Read(); c.Validate(); return c.IsVerified; }
                catch { return false; }
            }
        }

        internal static Uri Endpoint(string url)
        {
            Uri uri;
            string path = (url ?? "").Trim().TrimEnd('/');
            if (!Uri.TryCreate(path, UriKind.Absolute, out uri) || !string.IsNullOrEmpty(uri.UserInfo)
                || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment)
                || !(uri.Scheme == "https" || (uri.Scheme == "http" && uri.IsLoopback)))
                throw new ArgumentException("请填写有效的 HTTPS 接口地址，本机服务可使用 HTTP");
            return path.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase) ? uri : new Uri(path + "/chat/completions");
        }

        internal static string[] Translations(string raw, int count)
        {
            int start = raw.IndexOf('['), end = raw.LastIndexOf(']');
            if (start >= 0 && end > start)
            {
                var values = Json.Deserialize<object[]>(raw.Substring(start, end - start + 1));
                if (values != null && values.Length == count && values.All(s => !string.IsNullOrWhiteSpace(s as string)))
                    return values.Cast<string>().ToArray();
            }
            throw new FormatException("译文未能逐行对应，请重试");
        }

        internal static string Reply(string raw)
        {
            var root = Json.Deserialize<Dictionary<string, object>>(raw);
            object choices;
            if (root != null && root.TryGetValue("choices", out choices) && choices is System.Collections.IList)
            {
                var item = ((System.Collections.IList)choices).Cast<object>().FirstOrDefault() as Dictionary<string, object>;
                object message, text;
                if (item != null && item.TryGetValue("message", out message) && message is Dictionary<string, object>
                    && ((Dictionary<string, object>)message).TryGetValue("content", out text) && text is string)
                    return ((string)text).Trim();
            }
            throw new FormatException("模型未返回有效回答，请检查模型和接口地址");
        }

        internal sealed class Line
        {
            public string Text;
            public D.Rectangle Bounds;
        }

        internal static Line[] WithEdits(Line[] lines, string edited)
        {
            var rows = edited.Split(new[] { "\r\n", "\n", "\r" }, StringSplitOptions.None);
            bool sameLayout = lines.Length == rows.Length;
            return rows.Select((s, i) => new Line {
                Text = s.Trim(), Bounds = sameLayout ? lines[i].Bounds : D.Rectangle.Empty
            }).Where(l => l.Text.Length != 0).ToArray();
        }

        static D.Bitmap Scaled(D.Bitmap source, int max)
        {
            double scale = Math.Min(1, (double)max / Math.Max(source.Width, source.Height));
            var result = new D.Bitmap(Math.Max(1, (int)(source.Width * scale)), Math.Max(1, (int)(source.Height * scale)));
            using (var g = D.Graphics.FromImage(result))
            {
                g.Clear(D.Color.White);
                g.InterpolationMode = D.Drawing2D.InterpolationMode.HighQualityBicubic;
                g.DrawImage(source, 0, 0, result.Width, result.Height);
            }
            return result;
        }

        // DataWriter avoids a build-time dependency on the Windows SDK's combined Windows.winmd.
        static SoftwareBitmap Pixels(D.Bitmap source)
        {
            var data = source.LockBits(new D.Rectangle(D.Point.Empty, source.Size), Imaging.ImageLockMode.ReadOnly, Imaging.PixelFormat.Format32bppArgb);
            try
            {
                var pixels = new byte[data.Stride * data.Height];
                Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
                using (var writer = new DataWriter())
                {
                    writer.WriteBytes(pixels);
                    return SoftwareBitmap.CreateCopyFromBuffer(writer.DetachBuffer(), BitmapPixelFormat.Bgra8, data.Width, data.Height, BitmapAlphaMode.Ignore);
                }
            }
            finally { source.UnlockBits(data); }
        }

        internal static async Task<Line[]> Recognize(D.Bitmap image)
        {
            var engine = OcrEngine.TryCreateFromUserProfileLanguages();
            if (engine == null && OcrEngine.AvailableRecognizerLanguages.Count > 0)
                engine = OcrEngine.TryCreateFromLanguage(OcrEngine.AvailableRecognizerLanguages[0]);
            if (engine == null) throw new InvalidOperationException("请先在 Windows 语言设置中安装文字识别语言包");
            using (var small = Scaled(image, (int)OcrEngine.MaxImageDimension))
            using (var pixels = Pixels(small))
            {
                var done = new TaskCompletionSource<OcrResult>(TaskCreationOptions.RunContinuationsAsynchronously);
                var op = engine.RecognizeAsync(pixels);
                op.Completed = (result, status) =>
                {
                    try { done.TrySetResult(result.GetResults()); }
                    catch (Exception e) { done.TrySetException(e); }
                };
                var recognized = await done.Task.ConfigureAwait(false);
                double sx = (double)image.Width / small.Width, sy = (double)image.Height / small.Height;
                var lines = new List<Line>();
                foreach (var row in recognized.Lines)
                {
                    if (row.Words.Count == 0 || string.IsNullOrWhiteSpace(row.Text)) continue;
                    Rect box = Rect.Empty;
                    foreach (var word in row.Words) { var b = word.BoundingRect; box.Union(new Rect(b.X, b.Y, b.Width, b.Height)); }
                    var bounds = D.Rectangle.FromLTRB((int)(box.Left * sx), (int)(box.Top * sy),
                        (int)Math.Ceiling(box.Right * sx), (int)Math.Ceiling(box.Bottom * sy));
                    string text = Regex.Replace(row.Text.Trim(), @"(?<=[\u3400-\u9fff]) +(?=[\u3400-\u9fff])", "");
                    lines.Add(new Line { Text = text, Bounds = bounds });
                }
                return lines.ToArray();
            }
        }

        internal static D.Bitmap Overlay(D.Bitmap source, Line[] lines, string[] values)
        {
            var output = new D.Bitmap(source);
            using (var g = D.Graphics.FromImage(output))
            using (var format = new D.StringFormat { LineAlignment = D.StringAlignment.Center, FormatFlags = D.StringFormatFlags.NoWrap })
            {
                g.TextRenderingHint = D.Text.TextRenderingHint.AntiAliasGridFit;
                for (int i = 0; i < lines.Length; i++)
                {
                    var box = lines[i].Bounds;
                    box.Inflate(2, 2);
                    box.Intersect(new D.Rectangle(D.Point.Empty, source.Size));
                    if (box.Width < 1 || box.Height < 1) continue;
                    var bg = source.GetPixel(box.Left, box.Top);
                    using (var brush = new D.SolidBrush(bg)) g.FillRectangle(brush, box);
                    var fg = bg.GetBrightness() > .54 ? D.Brushes.Black : D.Brushes.White;
                    using (var measure = new D.Font("Microsoft YaHei UI", 20, D.GraphicsUnit.Pixel))
                    {
                        var size = g.MeasureString(values[i], measure, int.MaxValue, format);
                        float fit = Math.Min(box.Width / size.Width, box.Height / size.Height);
                        using (var font = new D.Font(measure.FontFamily, Math.Max(1, fit * 20), D.GraphicsUnit.Pixel))
                            g.DrawString(values[i], font, fg, box, format);
                    }
                }
            }
            return output;
        }


        static object Message(string role, object content) { return new { role, content }; }

        static string Payload(string model, object[] messages, bool probe = false, bool stream = false)
        {
            var body = new Dictionary<string, object> { { "model", model }, { "messages", messages } };
            if (model.StartsWith("qwen", StringComparison.OrdinalIgnoreCase)) body["enable_thinking"] = false;
            if (probe) body["max_tokens"] = 1;
            if (stream) body["stream"] = true;
            return Json.Serialize(body);
        }

        internal static string Chat(Config config, string picture, IList<string> turns)
        {
            var messages = new List<object> { Message("system", "你是 CutPro 看图助手。用简明的中文回答用户问题，留意图片中的标注。") };
            messages.Add(Message("user", new object[] {
                new { type = "text", text = turns[0] },
                new { type = "image_url", image_url = new { url = picture } }
            }));
            for (int i = 1; i < turns.Count; i++) messages.Add(Message(i % 2 == 0 ? "user" : "assistant", turns[i]));
            return Payload(config.Vision, messages.ToArray(), false, true);
        }

        internal static async Task<string> ReadEvents(TextReader reader, Action<string> emit, CancellationToken token)
        {
            var answer = new StringBuilder();
            string line;
            int bytes = 0;
            while ((line = await reader.ReadLineAsync()) != null)
            {
                token.ThrowIfCancellationRequested();
                bytes += line.Length;
                if (bytes > 4000000) throw new InvalidDataException("回答过长，请缩小提问范围");
                if (!line.StartsWith("data:", StringComparison.Ordinal)) continue;
                string value = line.Substring(5).Trim();
                if (value == "[DONE]") break;
                if (value.Length == 0) continue;
                var item = Json.Deserialize<Dictionary<string, object>>(value);
                if (item.ContainsKey("error")) throw new InvalidDataException("模型未能完成回答");
                object choices, delta, content;
                if (!item.TryGetValue("choices", out choices) || !(choices is System.Collections.IList)) continue;
                var first = ((System.Collections.IList)choices).Cast<object>().FirstOrDefault() as Dictionary<string, object>;
                if (first == null || !first.TryGetValue("delta", out delta) || !(delta is Dictionary<string, object>)) continue;
                if (!((Dictionary<string, object>)delta).TryGetValue("content", out content) || !(content is string)) continue;
                answer.Append((string)content);
                emit((string)content);
            }
            return answer.ToString();
        }

        static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
            { Timeout = TimeSpan.FromSeconds(60), MaxResponseContentBufferSize = 4000000 };

        static async Task<string> Send(Config config, string body, CancellationToken token, bool testing = false, Action<string> emit = null)
        {
            config.Validate();
            if (!testing && !config.IsVerified) throw new ArgumentException("请先在设置中测试连接并保存");
            if (string.IsNullOrWhiteSpace(config.Key)) throw new ArgumentException("请在 CutPro 设置的「AI 助手」中填写并保存 API 密钥");
            using (var request = new HttpRequestMessage(HttpMethod.Post, Endpoint(config.Url)))
            {
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", config.Key);
                request.Content = new StringContent(body, Encoding.UTF8, "application/json");
                using (var response = await Client.SendAsync(request, emit == null ? HttpCompletionOption.ResponseContentRead : HttpCompletionOption.ResponseHeadersRead, token))
                using (token.Register(response.Dispose))
                {
                    var code = (int)response.StatusCode;
                    if (!response.IsSuccessStatusCode)
                        throw new InvalidOperationException(code == 401 ? "密钥无效或已过期" : code == 403 ? "无权调用该模型"
                            : code == 429 ? "调用过于频繁或额度不足" : "请求失败（HTTP " + code + "），请检查接口和模型");
                    var type = response.Content.Headers.ContentType;
                    if (emit != null && type != null && type.MediaType.Equals("text/event-stream", StringComparison.OrdinalIgnoreCase))
                    {
                        using (var reader = new StreamReader(await response.Content.ReadAsStreamAsync(), Encoding.UTF8))
                            return await ReadEvents(reader, emit, token);
                    }
                    await response.Content.LoadIntoBufferAsync(4000000);
                    var reply = Reply(await response.Content.ReadAsStringAsync());
                    if (emit != null) emit(reply);
                    return reply;
                }
            }
        }

        static string Error(Exception e)
        {
            if (e is OperationCanceledException) return "请求已取消或超时";
            if (e is HttpRequestException) return "无法连接 AI 服务，请检查网络与接口地址";
            if (e is CryptographicException) return "无法读取本机密钥，请重新配置";
            return e.Message;
        }

        static SolidColorBrush Color(string hex)
        {
            return new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
        }

        static Button Button(string text, bool primary = false, bool light = false)
        {
            return new Button {
                Content = text, Foreground = light && !primary ? Color("#253043") : Brushes.White,
                Background = Color(primary ? Prefs.ButtonColor : light ? "#E9EDF4" : "#383B45"),
                BorderThickness = new Thickness(0), Padding = new Thickness(12, 6, 12, 6),
                Margin = new Thickness(0, 0, 7, 0), Cursor = Cursors.Hand, MinHeight = 30
            };
        }

        public static FrameworkElement Settings()
        {
            var panel = new StackPanel { MaxWidth = 430, HorizontalAlignment = HorizontalAlignment.Stretch };
            var status = new TextBlock { Foreground = Color("#416398"), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 8, 0, 0) };
            var config = new Config();
            try { config = Config.Read(); }
            catch (Exception e) { status.Text = Error(e); }
            var key = new PasswordBox { Password = config.Key };
            if (config.IsVerified) status.Text = "已验证";
            var url = new TextBox { Text = config.Url };
            var text = new TextBox { Text = config.Text };
            var vision = new TextBox { Text = config.Vision };
            var names = new[] { "API 密钥", "接口地址（兼容 OpenAI）", "翻译模型", "视觉模型" };
            Control[] controls = { key, url, text, vision };
            for (int i = 0; i < controls.Length; i++)
            {
                panel.Children.Add(new TextBlock { Text = names[i], Foreground = Color("#273447"), Margin = new Thickness(0, 8, 0, 4) });
                var input = controls[i];
                input.Padding = new Thickness(7, 5, 7, 5);
                input.Foreground = Color("#202635");
                input.Background = Brushes.White;
                input.BorderBrush = Color("#CDD4DE");
                panel.Children.Add(input);
            }
            panel.Children.Add(new TextBlock {
                Text = "密钥由当前 Windows 账户加密保存。离线识别不联网，翻译发送识别文字，问 AI 发送截图与对话。",
                TextWrapping = TextWrapping.Wrap, Foreground = Color("#5F6C80"), Margin = new Thickness(0, 12, 0, 12)
            });
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            var save = Button("保存", true);
            var test = Button("测试连接", false, true);
            Func<Config> form = () => new Config { Key = key.Password.Trim(), Url = url.Text.Trim(), Text = text.Text.Trim(), Vision = vision.Text.Trim() };
            save.Click += delegate
            {
                try
                {
                    var current = form();
                    current.Validate();
                    if (config.IsVerified && config.SameAs(current)) current.MarkVerified();
                    current.Save();
                    config = current;
                    status.Text = current.IsVerified ? "已验证并保存" : current.Key.Length > 0 ? "已保存，测试连接后才能使用 AI" : "设置已保存，密钥已清除";
                }
                catch (Exception e) { status.Text = Error(e); }
            };
            test.Click += async delegate
            {
                test.IsEnabled = false;
                save.IsEnabled = false;
                status.Text = "正在测试翻译模型…";
                try
                {
                    var current = form();
                    using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15)))
                        await Send(current, Payload(current.Text, new[] { Message("user", "hi") }, true), timeout.Token, true);
                    if (!current.SameAs(form())) { status.Text = "设置已更改，请重新测试"; return; }
                    current.MarkVerified();
                    current.Save();
                    config = current;
                    status.Text = "翻译模型已连接，配置已保存";
                }
                catch (Exception e) { status.Text = Error(e); }
                finally { test.IsEnabled = save.IsEnabled = true; }
            };
            row.Children.Add(save);
            row.Children.Add(test);
            panel.Children.Add(row);
            panel.Children.Add(status);
            return panel;
        }


        public static void Open(D.Bitmap image, int mode)
        {
            try { new Reader(image, mode).Show(); }
            catch { image.Dispose(); throw; }
        }

        internal sealed class Reader : Window
        {
            readonly D.Bitmap source;
            readonly int mode;
            readonly DockPanel body = new DockPanel { Margin = new Thickness(18) };
            readonly WrapPanel actions = new WrapPanel { Margin = new Thickness(0, 0, 0, 12) };
            readonly TextBlock status = new TextBlock { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 12, 0, 0), Foreground = Color("#B8C7E0") };
            readonly TextBox text = Editor();
            readonly TextBox original = Editor();
            readonly TextBox prompt = Editor();
            readonly List<string> turns = new List<string>();
            readonly ComboBox target = new ComboBox { ItemsSource = new[] { "自动中英互译", "简体中文", "英文", "日文", "韩文" }, SelectedIndex = 0,
                Foreground = Brushes.Black, Width = 134, Padding = new Thickness(7, 5, 7, 5), Margin = new Thickness(0, 0, 7, 0) };
            readonly Grid comparison = new Grid();
            readonly Image picture = new Image { Stretch = Stretch.Uniform, Visibility = Visibility.Collapsed };
            readonly Button toggle = Button("原图覆盖");
            readonly Button send = Button("发送", true);
            CancellationTokenSource active;
            bool closed;
            string jpeg;
            Line[] lines;
            Config sessionConfig;
            Config VerifiedConfig()
            {
                var current = Config.Read();
                if (!current.IsVerified) throw new InvalidOperationException("请先在设置中测试 AI 连接");
                if (sessionConfig != null && !sessionConfig.SameAs(current))
                    throw new InvalidOperationException("AI 设置已更改，请重新截图以开始新的会话");
                return sessionConfig = current;
            }

            static TextBox Editor()
            {
                return new TextBox { FontSize = 15, Background = Color("#272932"), Foreground = Brushes.White,
                    BorderThickness = new Thickness(0), Padding = new Thickness(12), CaretBrush = Brushes.White,
                    IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            }

            public Reader(D.Bitmap image, int action)
            {
                source = image;
                mode = action;
                Title = new[] { "提取文字", "翻译", "问 AI" }[mode] + "   ·   CutPro";
                Background = Color("#1B1D24");
                Foreground = Brushes.White;
                FontFamily = new FontFamily("Microsoft YaHei UI");
                FontSize = 13;
                Width = mode == 1 ? 780 : 620;
                Height = 540;
                MinWidth = 450;
                MinHeight = 350;
                WindowStartupLocation = WindowStartupLocation.CenterScreen;
                Content = body;
                Place(actions, Dock.Top);
                Place(status, Dock.Bottom);
                if (mode == 0) BuildOcr();
                else if (mode == 1) BuildTranslate();
                else BuildChat();
                PreviewKeyDown += (s, e) => { if (e.Key == Key.Escape) Close(); };
                Closed += delegate
                {
                    closed = true;
                    if (active != null) active.Cancel();
                    else source.Dispose();
                };
                Loaded += delegate
                {
                    if (mode == 2) prompt.Focus();
                    else Run("");
                };
            }

            void Place(UIElement item, Dock side)
            {
                DockPanel.SetDock(item, side);
                body.Children.Add(item);
            }

            void Action(string title, Action click, bool primary = false)
            {
                var button = Button(title, primary);
                button.Click += delegate
                {
                    try { click(); }
                    catch (Exception e) { status.Text = Error(e); }
                };
                actions.Children.Add(button);
            }

            void Copy()
            {
                if (picture.Visibility == Visibility.Visible) Clipboard.SetImage((BitmapSource)picture.Source);
                else if (!string.IsNullOrEmpty(text.Text)) Clipboard.SetText(text.Text);
                else return;
                status.Text = "已复制";
            }

            void BuildOcr()
            {
                Action("复制全文", Copy, true);
                string before = null, merged = null;
                Action("合并 / 恢复换行", () =>
                {
                    if (text.Text == merged) { text.Text = before; merged = null; }
                    else
                    {
                        before = text.Text;
                        merged = Regex.Replace(before, @"(?<=[\u3400-\u9fff])\r?\n(?=[\u3400-\u9fff])", "");
                        text.Text = merged = Regex.Replace(merged, @"\r?\n", " ");
                    }
                });
                Action("翻译", () =>
                {
                    var edits = WithEdits(lines ?? new Line[0], text.Text);
                    if (edits.Length == 0) { status.Text = "请输入需要翻译的文字"; return; }
                    var other = new Reader(new D.Bitmap(source), 1) { lines = edits };
                    other.Show();
                });
                Action("问 AI", () => Open(new D.Bitmap(source), 2));
                text.TextChanged += delegate { status.Text = text.Text.Length + " 字  ·  离线识别，可直接编辑"; };
                body.Children.Add(text);
            }

            static DockPanel Column(string title, TextBox box)
            {
                var panel = new DockPanel();
                var label = new TextBlock { Text = title, Margin = new Thickness(0, 0, 0, 8), Foreground = Color("#B8C7E0") };
                DockPanel.SetDock(label, System.Windows.Controls.Dock.Top);
                panel.Children.Add(label);
                panel.Children.Add(box);
                return panel;
            }

            void BuildTranslate()
            {
                actions.Children.Add(target);
                target.SelectionChanged += delegate { if (IsLoaded) Run(""); };
                Action("重新翻译", () => Run(""));
                toggle.IsEnabled = false;
                toggle.Click += delegate { View(picture.Visibility != Visibility.Visible); };
                actions.Children.Add(toggle);
                Action("复制结果", Copy, true);
                Action("问 AI", () => Open(new D.Bitmap(source), 2));
                comparison.ColumnDefinitions.Add(new ColumnDefinition());
                comparison.ColumnDefinitions.Add(new ColumnDefinition());
                var left = Column("原文", original);
                left.Margin = new Thickness(0, 0, 6, 0);
                var right = Column("译文", text);
                right.Margin = new Thickness(6, 0, 0, 0);
                Grid.SetColumn(right, 1);
                comparison.Children.Add(left);
                comparison.Children.Add(right);
                body.Children.Add(new Grid { Children = { comparison, picture } });
            }

            void View(bool overlay)
            {
                comparison.Visibility = overlay ? Visibility.Collapsed : Visibility.Visible;
                picture.Visibility = overlay ? Visibility.Visible : Visibility.Collapsed;
                toggle.Content = overlay ? "对照" : "原图覆盖";
            }

            void BuildChat()
            {
                Action("总结要点", () => Run("请总结截图的核心要点。"));
                Action("解释内容", () => Run("请通俗地解释截图中的内容。"));
                Action("提取待办", () => Run("请从截图中提取可执行的待办事项。"));
                Action("翻译润色", () => Run("请将截图中的文字翻译并润色为简体中文。"));
                Action("清空", () => { turns.Clear(); text.Clear(); status.Text = "对话已清空"; });
                Action("复制", Copy);
                prompt.IsReadOnly = false;
                prompt.MaxHeight = 95;
                prompt.MinHeight = 46;
                prompt.ToolTip = "针对截图提问，Enter 发送，Shift + Enter 换行";
                prompt.PreviewKeyDown += (s, e) =>
                {
                    if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.None)
                    {
                        e.Handled = true;
                        Run(prompt.Text);
                    }
                };
                send.Click += delegate
                {
                    if (active == null) Run(prompt.Text);
                    else active.Cancel();
                };
                send.Margin = new Thickness(8, 0, 0, 0);
                var input = new DockPanel { Margin = new Thickness(0, 12, 0, 0) };
                DockPanel.SetDock(send, System.Windows.Controls.Dock.Right);
                input.Children.Add(send);
                input.Children.Add(prompt);
                Place(input, System.Windows.Controls.Dock.Bottom);
                body.Children.Add(text);
                status.Text = "针对截图提问，按 Enter 发送。截图和对话将发给配置的 AI 服务。";
            }

            async void Run(string question)
            {
                question = question.Trim();
                if (active != null || closed || (mode == 2 && question.Length == 0)) return;
                active = new CancellationTokenSource();
                active.CancelAfter(TimeSpan.FromMinutes(3));
                actions.IsEnabled = prompt.IsEnabled = false;
                send.Content = "停止";
                try
                {
                    if (mode == 2) await Ask(question, active.Token);
                    else
                    {
                        if (lines == null)
                        {
                            status.Text = "正在离线识别文字…";
                            lines = await Task.Run(() => Recognize(source));
                            active.Token.ThrowIfCancellationRequested();
                        }
                        var values = lines.Select(l => l.Text).ToArray();
                        if (mode == 0)
                        {
                            text.Text = string.Join(Environment.NewLine, values);
                            text.IsReadOnly = false;
                            text.Focus();
                        }
                        else if (lines.Length > 0) await Translate(values, active.Token);
                        if (lines.Length == 0) status.Text = "未识别到文字，可通过「问 AI」发送截图给视觉模型。";
                    }
                }
                catch (Exception e)
                {
                    status.Text = active.IsCancellationRequested ? "请求已取消或超时" : Error(e);
                    if (mode == 2) prompt.Text = question;
                }
                finally
                {
                    active.Dispose();
                    active = null;
                    actions.IsEnabled = prompt.IsEnabled = true;
                    send.Content = "发送";
                    if (closed) source.Dispose();
                    else if (mode == 2) prompt.Focus();
                }
            }

            async Task Ask(string question, CancellationToken token)
            {
                var config = VerifiedConfig();
                status.Text = "正在看图分析…";
                if (jpeg == null)
                    jpeg = await Task.Run(() =>
                    {
                        using (var small = Scaled(source, 1600))
                        using (var stream = new MemoryStream())
                        {
                            small.Save(stream, Imaging.ImageFormat.Jpeg);
                            return "data:image/jpeg;base64," + Convert.ToBase64String(stream.ToArray());
                        }
                    });
                token.ThrowIfCancellationRequested();
                string previous = text.Text;
                string reply;
                text.AppendText("你\r\n" + question + "\r\n\r\nAI\r\n");
                try
                {
                    reply = await Send(config, Chat(config, jpeg, turns.Concat(new[] { question }).ToArray()), token, false,
                        part => { text.AppendText(part); text.ScrollToEnd(); });
                    token.ThrowIfCancellationRequested();
                    if (reply.Length == 0) throw new FormatException("模型返回了空回答，请重试");
                }
                catch { text.Text = previous; throw; }
                turns.Add(question);
                turns.Add(reply);
                text.AppendText("\r\n\r\n");
                text.ScrollToEnd();
                prompt.Clear();
                status.Text = "可继续追问，Shift + Enter 换行";
            }

            async Task Translate(string[] values, CancellationToken token)
            {
                View(false);
                toggle.IsEnabled = false;
                picture.Source = null;
                text.Clear();
                original.Text = string.Join(Environment.NewLine, values);
                status.Text = "正在翻译识别出的文字…";
                var config = VerifiedConfig();
                string language = target.SelectedIndex == 0 ? "中文译为英语，其他语言译为简体中文" : "译为" + target.SelectedItem;
                var result = new List<string>();
                for (int i = 0; i < values.Length; i += 40)
                {
                    var batch = values.Skip(i).Take(40).ToArray();
                    string body = Payload(config.Text, new[] {
                        Message("system", language + "。输入为 JSON 字符串数组。逐条翻译，保持顺序和条数，只输出等长 JSON 字符串数组。"),
                        Message("user", Json.Serialize(batch))
                    });
                    result.AddRange(Translations(await Send(config, body, token), batch.Length));
                }
                token.ThrowIfCancellationRequested();
                text.Text = string.Join(Environment.NewLine, result);
                if (lines.Any(l => l.Bounds.IsEmpty))
                {
                    status.Text = "已翻译编辑后的文字，行数有变动，无法按原图覆盖";
                    return;
                }
                picture.Source = await Task.Run(() =>
                {
                    using (var output = Overlay(source, lines, result.ToArray()))
                    using (var stream = new MemoryStream())
                    {
                        output.Save(stream, Imaging.ImageFormat.Png);
                        stream.Position = 0;
                        var preview = System.Windows.Media.Imaging.BitmapFrame.Create(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                        preview.Freeze();
                        return preview;
                    }
                });
                toggle.IsEnabled = true;
                status.Text = "已翻译 " + values.Length + " 行，可切换原图覆盖并复制图片";
            }
        }
    }
}
