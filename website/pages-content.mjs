import {
  APP_ARCH,
  APP_ARCH_ZH,
  APP_MIN_OS,
  APP_SIZE,
  APP_TAG,
  APP_VERSION,
  COMPARE_VERIFIED_DATE,
  DOWNLOAD_URL,
  GITHUB_REPO_URL,
  MAX_SCROLL_HEIGHT,
  RELEASE_PAGE_URL,
} from './site-data.mjs';

// 4 组中英文深度专题页的结构化内容（事实口径与 v0.2.6 / README / 台账 100% 一致）
export const SUBPAGES = {
  compare: {
    routeId: 'compare',
    en: {
      title: `CutPro vs CleanShot X, PixPin & Snipaste — Mac Screenshot Comparison`,
      description: `Objective comparison of CutPro (${APP_SIZE}, free MIT) vs CleanShot X, PixPin, Snipaste & macOS Screenshot: scrolling capture, OCR, recording & privacy.`,
      eyebrow: 'Objective comparison',
      h1: 'CutPro vs CleanShot X, PixPin & Snipaste on Mac',
      lead: 'Looking for a free, open-source macOS screenshot tool with scrolling capture, MP4/GIF recording, offline OCR, and AI translation? Here is a side-by-side comparison based on verified public specs.',
      meta: [`Verified: ${COMPARE_VERIFIED_DATE}`, `CutPro ${APP_TAG} (${APP_SIZE})`, 'MIT Open Source'],
      tldrTitle: '30-second takeaway',
      tldrText: `CutPro is best if you want a tiny (${APP_SIZE}), native Swift, completely free and MIT-licensed Mac utility that bundles scrolling screenshots up to ${MAX_SCROLL_HEIGHT}, MP4/GIF screen recording, offline Apple Vision OCR, floating pins, and optional BYOK AI translation with zero subscription fees.`,
      tldrBullets: [
        'Free forever & MIT open source — no trial timer, no watermark, no account required.',
        `Pure native Swift universal binary (${APP_SIZE}) for Apple Silicon and Intel Macs.`,
        'Core features stay 100% offline on your Mac; AI features use your own API key.',
        'Trade-off: no webcam overlay, built-in cloud link hosting, or stable Windows build yet.',
      ],
      sections: [
        {
          type: 'table',
          h2: 'Feature-by-feature comparison',
          intro: `Public specifications verified as of ${COMPARE_VERIFIED_DATE}. Features evolve quickly across apps—check each vendor’s official page before purchasing.`,
          caption: 'Comparison of macOS screenshot tools: CutPro, CleanShot X, PixPin, Snipaste and macOS built-in Screenshot',
          columns: [
            { label: `CutPro (${APP_TAG})`, highlight: true },
            { label: 'CleanShot X' },
            { label: 'PixPin' },
            { label: 'Snipaste' },
            { label: 'macOS Screenshot' },
          ],
          rows: [
            {
              feature: 'Price & license',
              cells: [
                { badge: 'yes', text: 'Free · MIT open source' },
                'Paid ($29 one-time + optional cloud sub)',
                'Freemium (paid Pro for advanced features)',
                'Free basic / Paid Pro license',
                'Free (built into macOS)',
              ],
            },
            {
              feature: 'Native app & size',
              cells: [
                { badge: 'yes', text: `Swift native · ${APP_SIZE}` },
                'Native macOS app',
                'Cross-platform desktop app',
                'Cross-platform desktop app',
                'System built-in utility',
              ],
            },
            {
              feature: 'Scrolling screenshot',
              cells: [
                { badge: 'yes', text: `Paced, up to ${MAX_SCROLL_HEIGHT}, auto-crops fixed bars` },
                { badge: 'yes', text: 'Scrolling Capture built in' },
                { badge: 'yes', text: 'Scrolling capture built in' },
                { badge: 'no', text: 'Not built in' },
                { badge: 'no', text: 'Not built in' },
              ],
            },
            {
              feature: 'Offline OCR',
              cells: [
                { badge: 'yes', text: '100% local Apple Vision' },
                { badge: 'yes', text: 'Local OCR built in' },
                { badge: 'yes', text: 'Built-in OCR' },
                { badge: 'no', text: 'Not built in' },
                { badge: 'part', text: 'Via Preview / Live Text only' },
              ],
            },
            {
              feature: 'MP4 / GIF recording',
              cells: [
                { badge: 'yes', text: 'MP4 (system + mic audio, live mute) & GIF' },
                { badge: 'yes', text: 'MP4 & GIF + system/mic audio' },
                { badge: 'yes', text: 'Screen & GIF recording' },
                { badge: 'no', text: 'Not built in' },
                { badge: 'part', text: 'MOV video only, no GIF' },
              ],
            },
            {
              feature: 'Floating pin windows',
              cells: [
                { badge: 'yes', text: 'Zoom, opacity & tall-image scroll view' },
                { badge: 'yes', text: 'Overlay pinning built in' },
                { badge: 'yes', text: 'Pinning built in' },
                { badge: 'yes', text: 'Signature pinning workflow' },
                { badge: 'no', text: 'Not built in' },
              ],
            },
            {
              feature: 'In-place AI translate & Ask AI',
              cells: [
                { badge: 'yes', text: 'Opaque in-place overlay + Ask AI (BYOK)' },
                { badge: 'no', text: 'Not built in' },
                { badge: 'part', text: 'Translation via Pro/extensions' },
                { badge: 'no', text: 'Not built in' },
                { badge: 'no', text: 'Not built in' },
              ],
            },
            {
              feature: 'Cloud link sharing',
              cells: [
                { badge: 'no', text: 'Local-first (no cloud hosting)' },
                { badge: 'yes', text: 'CleanShot Cloud built in' },
                { badge: 'no', text: 'Local save / copy' },
                { badge: 'no', text: 'Local save / copy' },
                { badge: 'no', text: 'iCloud / AirDrop only' },
              ],
            },
            {
              feature: 'Privacy & open source',
              cells: [
                { badge: 'yes', text: 'Auditable MIT source; zero core uploads' },
                'Closed source; optional cloud upload',
                'Closed source',
                'Closed source',
                'Closed source (Apple system)',
              ],
            },
            {
              feature: 'Platform support',
              cells: [
                `macOS 14+ (${APP_ARCH.replaceAll('&', '&amp;')}); Windows preview`,
                'macOS only',
                'macOS &amp; Windows',
                'macOS, Windows &amp; Linux',
                'macOS only',
              ],
            },
          ],
          hint: 'Scroll horizontally to inspect all 5 tools on smaller screens.',
        },
        {
          type: 'cards',
          h2: 'Honest guide: which tool should you pick?',
          cols: 2,
          items: [
            {
              highlight: true,
              title: 'Choose CutPro if you want…',
              bullets: [
                '<strong>Zero subscription, open-source transparency:</strong> free forever under MIT license with inspectable Swift code.',
                `<strong>Ultra-light native speed:</strong> just ${APP_SIZE} universal binary with no Electron memory overhead.`,
                '<strong>Long chats &amp; articles without tearing:</strong> paced scrolling, auto-cropped fixed toolbars, and lazy-load ad recovery.',
                '<strong>In-place screenshot translation &amp; Ask AI:</strong> bring your own OpenAI, DeepSeek, or Qwen API key only when you need it.',
              ],
            },
            {
              title: 'Choose an alternative instead if you need…',
              bullets: [
                '<strong>Webcam overlays or instant cloud share links:</strong> CleanShot X is built for camera-in-corner demos and hosted team links.',
                '<strong>A single paid license synced across Windows and macOS:</strong> PixPin or Snipaste are stronger cross-platform daily drivers today.',
                '<strong>Zero third-party installs:</strong> macOS built-in Screenshot (⌘⇧4 / ⌘⇧5) handles quick static captures out of the box.',
              ],
            },
          ],
        },
      ],
      faqs: [
        {
          q: 'Is CutPro really a free alternative to CleanShot X?',
          a: 'Yes for core workflows. CutPro covers annotations, scrolling screenshots, floating pins, offline OCR, and MP4 region recording (with system audio & microphone mixing and live mute) plus GIF completely free under the MIT license. You only pay a commercial tool like CleanShot X if you specifically need webcam overlays or hosted cloud sharing links.',
        },
        {
          q: 'How does CutPro compare to PixPin and Snipaste on macOS?',
          a: `Unlike PixPin and Snipaste, CutPro is open source and written in pure native Swift (~${APP_SIZE} universal). It focuses deeply on macOS scrolling reliability (paced control up to ${MAX_SCROLL_HEIGHT} and fixed-bar cropping) plus zero-popup in-place AI translation. For heavy Windows users, PixPin and Snipaste remain more mature cross-platform options.`,
        },
        {
          q: 'Does CutPro use Electron or drain memory in the background?',
          a: `No. CutPro is built 100% with Swift, AppKit, and SwiftUI—no bundled browser engine. The universal macOS DMG is about ${APP_SIZE} and sits quietly in your menu bar with minimal idle footprint.`,
        },
        {
          q: 'Why does CutPro require my own API key for AI translation?',
          a: 'Because CutPro is free and open source with no subscription or telemetry backend. Keeping AI strictly Bring-Your-Own-Key (BYOK) ensures your screenshots only ever go to the provider you choose (OpenAI, DeepSeek, Qwen, or any compatible endpoint), and all local tools work offline forever.',
        },
        {
          q: 'Does CutPro currently support Apple Silicon and Intel Macs?',
          a: `Yes. Starting from v0.2.2, every official DMG is a universal binary supporting both Apple Silicon (M-series) and Intel Macs running ${APP_MIN_OS}.`,
        },
      ],
      ctaTitle: `Try CutPro ${APP_TAG} for free`,
      ctaDesc: `Download the ${APP_SIZE} universal macOS app—no account, no trial timer, and full MIT source code on GitHub.`,
    },
    zh: {
      title: `CutPro 对比 CleanShot X、PixPin 与 Snipaste｜Mac 免费开源截图工具横评`,
      description: `客观对比 CutPro（${APP_SIZE}，MIT 免费开源原生 Swift）与 CleanShot X、PixPin、Snipaste 及 macOS 自带截图在长截图、离线 OCR、录屏与隐私方面的真实差异。`,
      eyebrow: '客观选型对比',
      h1: 'CutPro 与 CleanShot X、PixPin、Snipaste 怎么选？',
      lead: '想在 Mac 上找一款免费开源、体积小、能稳稳截长图、录 GIF 又支持离线提字的截图工具？下面按公开可核实的真实规格做一份不拉踩的横向对比。',
      meta: [`核对时间：${COMPARE_VERIFIED_DATE}`, `CutPro ${APP_TAG}（${APP_SIZE}）`, 'MIT 开源协议'],
      tldrTitle: '30 秒选型结论',
      tldrText: `如果你想要一款仅 ${APP_SIZE}、纯 Swift 原生、永久免费且 MIT 开源的 Mac 截图工具，同时涵盖最高 ${MAX_SCROLL_HEIGHT} 控速长截图、MP4/GIF 录屏、本机离线文字识别、桌面贴图与零弹窗原位翻译，CutPro 非常契合。`,
      tldrBullets: [
        '永久免费 + MIT 开源，无试用倒计时、无水印、无需注册登录。',
        `纯 Swift 原生双芯片通用包（仅 ${APP_SIZE}），Apple 芯片与 Intel Mac 一包通吃。`,
        '所有高频核心功能 100% 本机离线运行；可选 AI 功能由你自己填写 API 密钥。',
        '坦诚短板：目前暂不含摄像头人像画中画、无自带云端图床短链、Windows 仅预览版。',
      ],
      sections: [
        {
          type: 'table',
          h2: '五款 Mac 截图工具核心能力横评',
          intro: `以下信息基于 ${COMPARE_VERIFIED_DATE} 公开版本核对。各产品都会持续迭代，付费购买前建议再核查对应官网最新说明。`,
          caption: 'Mac 截图工具客观对比：CutPro、CleanShot X、PixPin、Snipaste 与 macOS 自带截图',
          columns: [
            { label: `CutPro (${APP_TAG})`, highlight: true },
            { label: 'CleanShot X' },
            { label: 'PixPin' },
            { label: 'Snipaste' },
            { label: 'macOS 自带截图' },
          ],
          rows: [
            {
              feature: '价格与协议',
              cells: [
                { badge: 'yes', text: '永久免费 · MIT 开源' },
                '付费买断（约 $29，云空间另计）',
                '基础免费 + 高级功能付费',
                '基础免费 + 专业版付费',
                '免费（系统自带）',
              ],
            },
            {
              feature: '原生架构与体积',
              cells: [
                { badge: 'yes', text: `纯 Swift 原生 · ${APP_SIZE}` },
                'macOS 原生应用',
                '跨平台桌面应用',
                '跨平台桌面应用',
                '系统内置工具',
              ],
            },
            {
              feature: '滚动长截图',
              cells: [
                { badge: 'yes', text: `控速防断档，最高 ${MAX_SCROLL_HEIGHT}，自动去固定栏` },
                { badge: 'yes', text: '支持滚动长截图' },
                { badge: 'yes', text: '支持滚动长截图' },
                { badge: 'no', text: '不支持' },
                { badge: 'no', text: '不支持' },
              ],
            },
            {
              feature: '离线文字识别',
              cells: [
                { badge: 'yes', text: '100% 本地 Apple Vision' },
                { badge: 'yes', text: '内置本地 OCR' },
                { badge: 'yes', text: '内置 OCR' },
                { badge: 'no', text: '不支持' },
                { badge: 'part', text: '仅支持预览/实况文本查看' },
              ],
            },
            {
              feature: '区域录屏 / GIF',
              cells: [
                { badge: 'yes', text: '支持 MP4（电脑声音 + 麦克风混音，中途可静音）与 GIF' },
                { badge: 'yes', text: 'MP4/GIF + 系统与麦克风声音' },
                { badge: 'yes', text: '支持录屏与 GIF' },
                { badge: 'no', text: '不支持' },
                { badge: 'part', text: '仅 MOV 视频，不支持 GIF' },
              ],
            },
            {
              feature: '桌面悬浮贴图',
              cells: [
                { badge: 'yes', text: '滚轮缩放、透明调节、超长图滚动阅读' },
                { badge: 'yes', text: '支持悬浮贴图' },
                { badge: 'yes', text: '支持贴图' },
                { badge: 'yes', text: '经典强项贴图体验' },
                { badge: 'no', text: '不支持' },
              ],
            },
            {
              feature: '原位翻译与问 AI',
              cells: [
                { badge: 'yes', text: '零弹窗实底覆盖 + 圈选问 AI（自备密钥）' },
                { badge: 'no', text: '不支持' },
                { badge: 'part', text: '需扩展或付费版支持翻译' },
                { badge: 'no', text: '不支持' },
                { badge: 'no', text: '不支持' },
              ],
            },
            {
              feature: '云端短链分享',
              cells: [
                { badge: 'no', text: '本地优先，不建云图床' },
                { badge: 'yes', text: '自带 CleanShot Cloud' },
                { badge: 'no', text: '本地保存/复制' },
                { badge: 'no', text: '本地保存/复制' },
                { badge: 'no', text: '仅隔空投送 / iCloud' },
              ],
            },
            {
              feature: '隐私与开源透明',
              cells: [
                { badge: 'yes', text: 'MIT 源码公开可审计，核心功能零上传' },
                '闭源；可选云端上传',
                '闭源',
                '闭源',
                '闭源（苹果系统）',
              ],
            },
            {
              feature: '支持平台',
              cells: [
                `macOS 14+（${APP_ARCH_ZH}）；Windows 预览版`,
                '仅 macOS',
                'macOS 与 Windows',
                'macOS、Windows 与 Linux',
                '仅 macOS',
              ],
            },
          ],
          hint: '手机屏幕较窄时可左右滑动表格查看全部 5 款工具。',
        },
        {
          type: 'cards',
          h2: '坦诚建议：什么时候选 CutPro，什么时候选其他？',
          cols: 2,
          items: [
            {
              highlight: true,
              title: '这些情况建议首选 CutPro',
              bullets: [
                '<strong>不想为截图工具持续付费：</strong>MIT 开源永久免费，无水印、无功能锁、不用登录账号。',
                `<strong>极度在意轻快与原生手感：</strong>纯 Swift 原生双芯片仅 ${APP_SIZE}，常驻菜单栏几乎零占用。`,
                '<strong>经常截长聊天记录与长网页：</strong>控速滚动防漏截，自动剔除顶栏/侧栏，懒加载广告也不容易断层。',
                '<strong>想要清爽原位翻译与 AI 看图：</strong>无需弹独立大窗，自带 OpenAI / DeepSeek / 百炼密钥即可启用。',
              ],
            },
            {
              title: '这些情况建议选其他工具',
              bullets: [
                '<strong>需要摄像头人像画中画，或一键生成云端分享短链：</strong>CleanShot X 更适合带真人出镜与云端托管的团队分享。',
                '<strong>主力系统是 Windows 且追求双端完全一致体验：</strong>PixPin 或 Snipaste 在 Windows 端目前更成熟。',
                '<strong>只需偶尔静帧截图、不想装任何第三方软件：</strong>系统自带截图（⌘⇧4 / ⌘⇧5）就足够。',
              ],
            },
          ],
        },
      ],
      faqs: [
        {
          q: 'CutPro 能免费替代 CleanShot X 吗？',
          a: '对日常高频截图、标注、长截图、贴图、离线提字以及带电脑原声和麦克风讲解的 MP4 录屏 / GIF 来说完全可以。只有当你明确需要摄像头画中画或官方云端短链托管时，才更值得付费购买 CleanShot X。',
        },
        {
          q: 'CutPro 和 PixPin、Snipaste 相比核心优势在哪？',
          a: `CutPro 最大的差异是纯 Swift 原生开源、通用安装包仅 ${APP_SIZE}，并且针对 macOS 长截图做了控速防断档、自动去固定栏与抗懒加载广告优化，同时自带零弹窗原位覆盖翻译。`,
        },
        {
          q: 'CutPro 会像某些工具那样常驻占很大内存吗？',
          a: '不会。它没有捆绑 Electron 浏览器内核，全部使用苹果原生框架构建，启动迅速、日常静默驻留顶部菜单栏几乎感觉不到存在。',
        },
        {
          q: '为什么 AI 翻译和问图需要自备 API 密钥？',
          a: 'CutPro 是永久免费开源软件，不设订阅付费也没有中转服务器。自备密钥能保证你的隐私边界绝对清晰——只有你主动点击 AI 功能时，截图才会发往你自己配置的服务商，其余本地功能永久断网可用。',
        },
        {
          q: 'Intel 老款 Mac 能用吗？',
          a: `可以。自 v0.2.2 起，官方安装包升级为 Apple 芯片与 Intel 双架构通用包，只要系统在 ${APP_MIN_OS} 及以上都可以原生流畅运行。`,
        },
      ],
      ctaTitle: `免费体验 CutPro ${APP_TAG}`,
      ctaDesc: `双芯片通用原生 Mac 安装包仅 ${APP_SIZE}，无需登录、无试用限制，GitHub 源码全程公开。`,
    },
  },

  scrolling: {
    routeId: 'scrolling',
    en: {
      title: `Free Mac Scrolling Screenshot up to ${MAX_SCROLL_HEIGHT} — CutPro Guide`,
      description: `Capture long chats & lazy-loaded webpages on Mac up to ${MAX_SCROLL_HEIGHT} with paced scrolling, auto-cropped fixed bars, ad recovery & lossless undo.`,
      eyebrow: 'Scrolling capture deep dive',
      h1: `Smooth, tear-free scrolling screenshots up to ${MAX_SCROLL_HEIGHT}`,
      lead: 'Traditional Mac scrolling tools break the moment you scroll too fast, include a fixed sidebar, or hit a lazy-loaded ad. CutPro paces the scroll for you so long chats, tables, and web articles stitch cleanly on the first try.',
      meta: [`Up to ${MAX_SCROLL_HEIGHT}`, 'Fixed-bar auto crop', 'Lazy-load ad recovery'],
      tldrTitle: 'How CutPro scrolling capture works',
      tldrText: `Press Control + Option + L, click any window (like Slack, WeChat, Chrome, or Excel), and scroll downward inside the preview or selection. CutPro drives the scroll at a safe capture pace, strips static toolbars/sidebars, protects animated stickers and lazy-loaded images, and exports a lossless Retina PNG up to ${MAX_SCROLL_HEIGHT} tall.`,
      tldrBullets: [
        'One-click whole-window selection automatically removes fixed top bars, sidebars, and input boxes.',
        'Local stable-band matching keeps stitches intact even when half-screen ads load late.',
        'Gentle recovery bar lets you undo the last segment or continue from the current frame if a modal pops up.',
        'Ultra-tall pinned screenshots open in a smooth scrollable floating window instead of hitting GPU limits.',
      ],
      sections: [
        {
          type: 'steps',
          h2: 'Capture an entire chat or webpage in 3 steps',
          intro: 'Works across Chrome, Safari, Slack, WeChat, Notion, PDF viewers, and long tables on macOS 14+.',
          howtoName: 'How to take a scrolling screenshot on Mac with CutPro',
          howtoDesc: `Use CutPro paced scrolling capture to stitch a long chat or webpage up to ${MAX_SCROLL_HEIGHT} into one crisp PNG.`,
          items: [
            {
              title: 'Start & select the whole window',
              text: 'Press Control + Option + L (or click the Scissors icon in the menu bar) and click once to capture the entire scrollable window—no need to carefully crop out sidebars.',
            },
            {
              title: 'Scroll downward at your own pace',
              text: 'With Accessibility access enabled (Device Control & Data Access on macOS 27+), scroll down inside the left preview pane or directly inside the frame. CutPro paces the page automatically so fast flicks never skip messages. Scroll up anytime to inspect or undo the last section.',
            },
            {
              title: 'Export lossless PNG or pin as a scrollable note',
              text: `Click Finish to copy a single crisp Retina PNG, save to disk, or pin it to your desktop. Images taller than normal screen limits automatically open inside a smooth scrollable reading window up to ${MAX_SCROLL_HEIGHT}.`,
            },
          ],
        },
        {
          type: 'cards',
          h2: 'Built to solve real-world stitching failures',
          cols: 2,
          items: [
            {
              title: 'Paced scrolling stops skipped sections',
              text: 'Instead of chasing a runaway trackpad flick, CutPro intercepts the scroll gesture and advances the page only as fast as crisp frames are captured and aligned.',
            },
            {
              title: 'Whole-window smart bar cropping',
              text: 'Fixed navigation bars, chat input boxes, and left conversation lists are detected automatically. The top bar stays once at the top; sidebars and footers are trimmed seamlessly.',
            },
            {
              title: 'Lazy-load ad & animated sticker protection',
              text: 'When a blank ad slot suddenly turns into a full-color banner, CutPro shifts the seam above it to overwrite the blank placeholder cleanly. Moving GIFs and animated emojis are masked out before alignment.',
            },
            {
              title: 'Gentle recovery when pages jump',
              text: 'If a full-screen login popup interrupts your capture, CutPro switches to a clear recovery notice instead of failing permanently. Close the popup to resume automatically, or click Undo Last / Continue Here.',
            },
            {
              title: 'Flat O(1) memory while capturing',
              text: 'CutPro stores lightweight incremental slices while you scroll and stitches the master PNG once at export—so screen 40 feels just as snappy as screen 1.',
            },
            {
              title: 'Pixel-accurate segment undo',
              text: 'Each stitched slice keeps its trimmed overlap tail, letting you undo multiple sections in a row and resume scrolling without losing a single line.',
            },
          ],
        },
      ],
      faqs: [
        {
          q: 'What is the maximum height of a single scrolling screenshot?',
          a: `CutPro caps a single image at ${MAX_SCROLL_HEIGHT} (roughly 40–45 laptop screens). At 85% height you receive a gentle heads-up, and at the limit capture pauses cleanly so you can save without crashing or truncation.`,
        },
        {
          q: 'Why does CutPro ask for Accessibility / Device Control permission?',
          a: 'Mac apps need Accessibility access (called Device Control & Data Access on macOS 27+) to smoothly advance the underlying window when you scroll inside the preview. Without it, you can still scroll the webpage manually, and the compact status bar at the bottom lets you enable or reset it anytime without blocking the view.',
        },
        {
          q: 'Does it work with WeChat, Slack, Notion, and Chrome?',
          a: 'Yes. Whole-window paced scrolling has been tested extensively on long chat threads, dynamic news pages with lazy-loaded banners, repeating card grids, and wide data tables.',
        },
        {
          q: 'Can I stitch pages with large blank white gaps?',
          a: 'Yes. CutPro refuses to blindly match pure white space (preventing the classic bug that jumps straight to the footer), and paced scrolling safely steps past blank areas nearly as tall as the capture frame.',
        },
        {
          q: 'How do I view an ultra-tall screenshot on my desktop?',
          a: 'Pin it from the toolbar. CutPro automatically wraps ultra-tall captures inside a crisp scrollable floating window—scroll to read, use Command + scroll to resize, Option + scroll to adjust opacity, and double-click to close.',
        },
      ],
      ctaTitle: 'Stop stitching screenshots by hand',
      ctaDesc: `Download CutPro ${APP_TAG} (${APP_SIZE}) and capture your longest chats and articles in one crisp PNG.`,
    },
    zh: {
      title: `Mac 免费滚动长截图指南（最高 ${MAX_SCROLL_HEIGHT} 控速防断层）｜CutPro`,
      description: `告别滚太快漏截、固定栏挡字和懒加载广告断层。详解 CutPro 控速滚动长截图、整窗智能去固定栏、动态表情防重拼、最高 ${MAX_SCROLL_HEIGHT} 无损导出与超长桌面贴图体验。`,
      eyebrow: '滚动长截图深度指南',
      h1: `最高 ${MAX_SCROLL_HEIGHT}，再长的聊天和网页一张稳稳截完`,
      lead: '平时用截图工具截长图，最容易遇到“手滑滚太快断开”、“聊天窗侧栏重复拼进图里”、“新闻页突然刷出广告出现白框断层”。CutPro 把滚动节奏交给软件接管，你只管轻松往下滚。',
      meta: [`最高 ${MAX_SCROLL_HEIGHT}`, '整窗自动去固定栏', '抗懒加载广告断层'],
      tldrTitle: '30 秒看懂核心体验',
      tldrText: `按下 Control + Option + L，单击选中整个窗口（如微信、飞书、Chrome、表格），在左侧预览窗或框选区内自然往下滚即可。CutPro 会按安全节奏推动页面逐段对齐，自动去掉顶栏/侧栏/输入框，防动态表情和懒加载广告断层，最后一次性导出最高 ${MAX_SCROLL_HEIGHT} 的无损高清长图。`,
      tldrBullets: [
        '直接单击整窗框选，自动剔除顶部固定栏、侧边会话列表与底部输入框。',
        '支持局部连续锚点匹配：网页广告延迟加载后自动把白框无损覆盖为完整图片。',
        '偶遇全屏登录弹窗时弹出柔和恢复条，支持「撤回上一段」或「从这里继续」。',
        '超长图点「贴到桌面」自动启用清晰可滚的阅读小窗，告别压成一条细线。',
      ],
      sections: [
        {
          type: 'steps',
          h2: '三步截出完整高清长图',
          intro: '适配 macOS 14+，实测覆盖微信聊天、公众号长文、新闻网站、飞书文档与长数据表。',
          howtoName: '如何在 Mac 上用 CutPro 截取超长聊天记录或网页',
          howtoDesc: `使用 CutPro 控速滚动长截图，最高可无缝拼接 ${MAX_SCROLL_HEIGHT} 高清 PNG。`,
          items: [
            {
              title: '唤起并单击选中整个窗口',
              text: '按默认快捷键 Control + Option + L（或点顶部菜单栏小剪刀），直接单击想截取的整个窗口即可，不用费力避开侧边栏和底部输入框。',
            },
            {
              title: '在预览窗或框选区内轻松往下滚',
              text: '开启辅助功能权限（macOS 27 称「设备控制和数据访问」）后，只需向下滚动滚轮，CutPro 会按截得过来的安全速度稳稳推动原页面逐段拼接；向上滚可随时回看或撤销上一段。',
            },
            {
              title: '一键导出无损长图，或贴到桌面慢慢读',
              text: `点击完成即可秒级复制无损 Retina 长图或保存到本地；点「贴图」会把超长图放进流畅可滚的悬浮小窗，支持滚轮阅读、⌘+滚轮调大小、⌥+滚轮调透明度，双击即关。`,
            },
          ],
        },
        {
          type: 'cards',
          h2: '专治长截图 6 大翻车现场',
          cols: 2,
          items: [
            {
              title: '控速滚动，猛甩也不漏截',
              text: '接管滚轮手势，只按软件对齐得过来的节奏推进原页面，彻底解决“滚太快断开、怎么回滚都接不上”的挫败感。',
            },
            {
              title: '整窗智能剔除固定栏',
              text: '自动识别浏览器顶栏、微信标题栏、左侧会话列表与底部输入框：成品顶部保留一次清晰标题栏，中间正文无缝连成一片。',
            },
            {
              title: '懒加载广告与动态表情防断层',
              text: '空白占位半秒后突变成半屏彩图广告时，自动把接缝上移无损覆盖白框；动画表情与动图会先被排除再对齐，大幅减少重复拼接。',
            },
            {
              title: '极端遮挡温和可复原',
              text: '突然弹出全屏登录框或广告遮罩时，不再报让人摸不着头脑的「漏截了」，而是提示「画面变化较大，暂未自动接上」，关弹窗可自动恢复，也可一键「撤回上一段 / 从这里继续」。',
            },
            {
              title: '采集期轻量流畅，截 40 屏不卡死',
              text: '滚动途中只保存轻量增量切片和缩略预览，绝不每滚一下就重画整张巨型长图；仅在点完成/保存/贴图时后台一次性无损合成。',
            },
            {
              title: '任意次数无损撤销上一段',
              text: '每段都保留被裁去的交界尾部，连撤多屏再继续往下滚，衔接处依然像素级严丝合缝，不丢字不重行。',
            },
          ],
        },
      ],
      faqs: [
        {
          q: '单张长截图最多能截多长？',
          a: `单张长图清晰度上限为 ${MAX_SCROLL_HEIGHT}（约 40～45 屏笔记本画面）。滚到 85% 时会温和预警，到达极限时自动暂停封顶并提示先保存，不会闪退或丢失内容。`,
        },
        {
          q: '为什么长截图会提示开启「辅助功能 / 设备控制」权限？',
          a: '因为你在左侧预览窗里滚动时，CutPro 需要通过该系统权限稳稳推动底下的原页面。未开启时底部状态条会提供紧凑引导（不再挡住预览画面）；若开关已开却不生效，点一下「已开无效？」即可单清旧记录（不影响录屏权限）。',
        },
        {
          q: '微信、飞书、公众号长文、BBC 新闻页都能截吗？',
          a: '可以。已真机实测覆盖微信聊天记录（含大动画表情与侧边列表）、36 张同模板编号卡片、带半屏异步懒加载广告的长网页与长数据表。',
        },
        {
          q: '文章中间有大片纯白留白会误接跳过吗？',
          a: '不会。CutPro 严禁把纯白背景当作有效拼接依据，且控速滚动能稳稳越过接近一屏高的大段留白。',
        },
        {
          q: '长截图如果超出单屏高度，贴到桌面上看得清吗？',
          a: '非常清楚。超长图贴到桌面后会自动开启舒适可读的滚动阅读小窗，直接上下滚动即可看完每一行，不用被迫缩放成细线。',
        },
      ],
      ctaTitle: '告别手工拼接长图',
      ctaDesc: `下载 ${APP_SIZE} 双芯片通用版 CutPro ${APP_TAG}，打开即可免费使用全部长截图功能。`,
    },
  },

  ocr: {
    routeId: 'ocr',
    en: {
      title: `Offline Mac OCR & In-Place AI Screenshot Translation — CutPro`,
      description: `Offline Apple Vision OCR on macOS, zero-popup in-place screenshot translation with opaque background matching, and BYOK Ask AI for circled areas.`,
      eyebrow: 'Offline OCR & AI tools',
      h1: 'Copy text offline. Translate images right where they are.',
      lead: 'CutPro draws a bright, honest line between local and cloud: text extraction runs 100% offline on your Mac with Apple Vision, while optional in-place translation and Ask AI connect strictly to your own API key.',
      meta: ['100% offline OCR', 'Zero-popup in-place translate', 'Bring Your Own API Key'],
      tldrTitle: 'Clear privacy boundary at a glance',
      tldrText: 'Offline OCR, screenshots, annotations, scrolling capture, floating pins, and MP4/GIF recording never touch the internet. Only when you explicitly click Translate or Ask AI does CutPro send the selected text or image directly to your configured OpenAI-compatible provider.',
      tldrBullets: [
        'Apple Vision OCR runs locally on macOS—works offline on airplanes with zero uploads.',
        'In-place translation paints over the original text using 100% opaque sampled background colors.',
        'Select translated words directly with your mouse and press ⌘C without leaving the screenshot.',
        'Supports OpenAI, Alibaba Cloud Qwen / DashScope, DeepSeek, or any OpenAI-compatible endpoint.',
      ],
      sections: [
        {
          type: 'cards',
          h2: 'Three visual productivity workflows in one capture bar',
          cols: 3,
          items: [
            {
              title: '100% Offline OCR (Apple Vision)',
              text: 'Select any poster, book page, slide, or locked PDF. Edit extracted text right in the dark reading pane, merge broken line wraps in one click, restore paragraphs, or copy all—zero network needed.',
            },
            {
              title: 'Zero-Popup In-Place Translation',
              text: 'No giant popup window blocking your screen. CutPro samples each background color solidly, aligns font size to the original line height, keeps menu items from merging accidentally, switches across 5 languages, and lets you highlight-copy directly.',
            },
            {
              title: 'Annotation-Aware Ask AI',
              text: 'Circle an error code or price table with a red box or arrow, then click Ask AI. CutPro streams formatted Markdown answers in a dark reader pane and lets you ask multi-turn follow-ups focusing on what you highlighted.',
            },
          ],
        },
        {
          type: 'table',
          h2: 'Local offline vs optional BYOK AI — data flow transparency',
          intro: 'Know exactly what stays on your Mac and what leaves your device.',
          caption: 'Privacy and network data flow across CutPro features',
          compact: true,
          columns: [
            { label: 'Where it runs', highlight: true },
            { label: 'Requires API key?' },
            { label: 'Works offline?' },
          ],
          rows: [
            {
              feature: 'Screenshot & 7 editable annotations',
              cells: [{ badge: 'yes', text: '100% local on Mac' }, 'No', 'Yes'],
            },
            {
              feature: `Scrolling capture (up to ${MAX_SCROLL_HEIGHT})`,
              cells: [{ badge: 'yes', text: '100% local on Mac' }, 'No', 'Yes'],
            },
            {
              feature: 'MP4 & GIF region recording',
              cells: [{ badge: 'yes', text: '100% local on Mac' }, 'No', 'Yes'],
            },
            {
              feature: 'Floating pin windows',
              cells: [{ badge: 'yes', text: '100% local on Mac' }, 'No', 'Yes'],
            },
            {
              feature: 'Apple Vision OCR',
              cells: [{ badge: 'yes', text: '100% local on Mac' }, 'No', 'Yes'],
            },
            {
              feature: 'In-place screenshot translation',
              cells: [{ badge: 'part', text: 'Sent to your chosen API endpoint' }, 'Yes (BYOK)', 'No'],
            },
            {
              feature: 'Ask AI multi-turn chat',
              cells: [{ badge: 'part', text: 'Sent to your chosen API endpoint' }, 'Yes (BYOK)', 'No'],
            },
          ],
        },
      ],
      faqs: [
        {
          q: 'Can I extract text from images without Wi-Fi or an API key?',
          a: 'Yes. Offline OCR uses Apple Vision directly on your Mac hardware. It works completely offline, requires zero keys or accounts, and never uploads a single pixel.',
        },
        {
          q: 'How does in-place translation handle dark interfaces and sidebars?',
          a: 'CutPro samples outer edge median colors at 100% opacity so dark UIs stay dark and light pages stay light with zero ghosting underneath. It anchors font sizing to the original single-line height and prevents adjacent short menu items from mistakenly merging together.',
        },
        {
          q: 'Can I annotate a translated screenshot before copying or pinning?',
          a: 'Yes. Draw arrows, rectangles, text, or mosaic directly on top of the translated overlay. Copying, saving, or pinning composites the original capture, translated overlay, and annotations into one crisp Retina image.',
        },
        {
          q: 'Which AI providers work with CutPro?',
          a: 'Any OpenAI-compatible API endpoint works—including OpenAI, Alibaba Cloud DashScope / Qwen, DeepSeek, or your own self-hosted gateway. Configure your Base URL, API key, and translation/vision model names in Settings.',
        },
        {
          q: 'What happens if I never configure an API key?',
          a: 'CutPro keeps Translate and Ask AI quietly dimmed on the toolbar so they never interrupt you. Every other feature remains 100% active and free forever.',
        },
      ],
      ctaTitle: 'Fast offline OCR. Clean AI when you want it.',
      ctaDesc: `Get CutPro ${APP_TAG} (${APP_SIZE}) free for Mac—zero telemetry, zero forced accounts.`,
    },
    zh: {
      title: `Mac 离线文字识别（OCR）与零弹窗原位截图翻译｜CutPro`,
      description: `详解 CutPro 的 Apple Vision 本机 100% 离线提字、零弹窗实底覆盖原位截图翻译（支持直接划词复制、5 语秒切与三层合一导出）以及自带密钥的圈选流式问 AI。`,
      eyebrow: '离线提字 · 原位翻译 · 问 AI',
      h1: '图片文字离线秒提，外文界面原地无痛翻译',
      lead: 'CutPro 把本地和联网的边界划得很清楚：离线文字识别 100% 在你的 Mac 本机完成、断网可用零上传；可选的截图翻译与问 AI 只在你主动点击时，把内容发往你自己配置的 API 接口。',
      meta: ['100% 离线 OCR', '零弹窗原位翻译', '自备 API 密钥'],
      tldrTitle: '核心隐私与体验摘要',
      tldrText: '截图、标注、长截图、贴图、录屏/GIF 与 Apple Vision 离线文字识别全部在 Mac 本地处理，永久免费不联网。只有当你主动点击「翻译」或「问 AI」时，相关文字或截图才会直接发送给你填写的 OpenAI 兼容服务商。',
      tldrBullets: [
        '基于苹果原生 Apple Vision 引擎，断网也能精准提取海报、书页、幻灯片与截图文字。',
        '原位翻译采用 100% 不透明外缘采底色覆盖，彻底告别底层英文残影与大黑窗遮挡。',
        '鼠标移到译文上就能像网页一样直接拖选或双击划词，按 ⌘C 复制且不退出截图。',
        '兼容 OpenAI、阿里云百炼 / Qwen、DeepSeek 及任意 OpenAI 格式中转接口。',
      ],
      sections: [
        {
          type: 'cards',
          h2: '截图之后的三大高频提效场景',
          cols: 3,
          items: [
            {
              title: '100% 本机离线提字（OCR）',
              text: '框住海报、扫描书页或不可复制的表格图片，独立深色阅读窗支持直接改字、一键合并多余换行或恢复分段、一键复制全文，全程零上传。',
            },
            {
              title: '零弹窗原位实底覆盖翻译',
              text: '不再弹出笨重大黑窗打断思路。按原图单行高度对齐字号，智能隔离菜单项不误并，右侧同底色空白自适应舒展防折词；极简二级条支持原地切换 5 种语言、对比原文与复制划选。',
            },
            {
              title: '圈选重点流式问 AI',
              text: '先用红框或箭头圈出报错代码、复杂图表或外文条款，再点「问 AI」。回复以干净的原生富文本排版展示（支持复制去星号纯文本），并支持多轮连续追问。',
            },
          ],
        },
        {
          type: 'table',
          h2: '本地离线 vs 可选 AI 功能：隐私边界一览',
          intro: '每一项功能到底在不在本机跑、会不会联网，这里写得明明白白。',
          caption: 'CutPro 各功能数据流与隐私边界对照表',
          compact: true,
          columns: [
            { label: '处理位置', highlight: true },
            { label: '需要 API 密钥吗？' },
            { label: '断网能用吗？' },
          ],
          rows: [
            {
              feature: '截图与 7 大可二次编辑标注',
              cells: [{ badge: 'yes', text: '100% Mac 本地' }, '不需要', '可以'],
            },
            {
              feature: `滚动长截图（最高 ${MAX_SCROLL_HEIGHT}）`,
              cells: [{ badge: 'yes', text: '100% Mac 本地' }, '不需要', '可以'],
            },
            {
              feature: '区域录屏（MP4 / GIF）',
              cells: [{ badge: 'yes', text: '100% Mac 本地' }, '不需要', '可以'],
            },
            {
              feature: '桌面悬浮贴图',
              cells: [{ badge: 'yes', text: '100% Mac 本地' }, '不需要', '可以'],
            },
            {
              feature: 'Apple Vision 离线提字（OCR）',
              cells: [{ badge: 'yes', text: '100% Mac 本地' }, '不需要', '可以'],
            },
            {
              feature: '原位实底覆盖截图翻译',
              cells: [{ badge: 'part', text: '发往你自己配置的服务商' }, '需要（自备密钥）', '否'],
            },
            {
              feature: '截图问 AI 多轮对话',
              cells: [{ badge: 'part', text: '发往你自己配置的服务商' }, '需要（自备密钥）', '否'],
            },
          ],
        },
      ],
      faqs: [
        {
          q: '断网环境或没填密钥时，离线提字能正常用吗？',
          a: '完全可以。离线提字调用的是 macOS 系统内置的 Apple Vision 引擎，不依赖网络、不需要密钥、也不会把图片发到任何服务器。',
        },
        {
          q: '深色界面、设置侧边栏列表的原位翻译效果如何？',
          a: 'CutPro 会按外缘中位数采底色并以 100% 不透明覆盖，深色底保持深色、浅色底保持浅色；同时按原图单行高度锚定并统一同层级字号，避免短菜单项误合并成怪句子。',
        },
        {
          q: '翻译完的截图还能继续画箭头、贴图或保存吗？',
          a: '可以。你可以直接在译图上叠加矩形、箭头、马赛克和文字标注，点贴图、保存或完成复制时会三层合一输出为清晰 Retina 高清图。',
        },
        {
          q: 'AI 功能支持哪些模型服务商？',
          a: '支持阿里云百炼 / Qwen、OpenAI、DeepSeek 以及任意兼容 OpenAI 格式的接口地址。在「设置 → AI 助手」填写密钥并点「检测连接」通过后即可点亮使用。',
        },
        {
          q: '不打算用 AI 功能会有弹窗打扰吗？',
          a: '完全不会。未配置或未检测通过时，工具栏上的「翻译」和「问 AI」图标会自动保持置灰，绝不弹窗催促或干扰正常截图。',
        },
      ],
      ctaTitle: '离线提字永久免费，AI 翻译干净顺手',
      ctaDesc: `立即下载 ${APP_SIZE} 原生通用版 CutPro ${APP_TAG}，打开即可离线使用。`,
    },
  },

  install: {
    routeId: 'install',
    en: {
      title: `Install CutPro on Mac — First Launch, Permissions & Shortcuts Guide`,
      description: `Install CutPro ${APP_TAG} on ${APP_MIN_OS}, clear unnotarized warnings safely, fix Screen Recording & Accessibility permissions, and learn shortcuts.`,
      eyebrow: 'Install & troubleshooting',
      h1: `Install CutPro ${APP_TAG}, fix permissions & master shortcuts`,
      lead: `Everything you need after downloading the ${APP_SIZE} universal DMG: safe first-launch setup for an open-source build, one-click permission recovery, and a complete shortcut & UI quick-reference.`,
      meta: [`Latest: ${APP_TAG}`, `${APP_SIZE} Universal`, `${APP_MIN_OS}`],
      tldrTitle: 'Quick install summary',
      tldrText: `Download CutPro-${APP_TAG}-macOS.dmg, drag CutPro into /Applications before launching, clear macOS Gatekeeper quarantine once if prompted (xattr -cr /Applications/CutPro.app), then grant Screen Recording and Accessibility (Device Control & Data Access on macOS 27+).`,
      tldrBullets: [
        'Always drag CutPro into Applications—never run directly from the read-only DMG.',
        'Builds from v0.2.4 onward use a stable signing certificate so future updates preserve permissions.',
        'Use the built-in permission reset helper if macOS keeps asking after a toggle is turned on.',
        'Universal binary works natively on both Apple Silicon and Intel Macs running macOS 14.0+.',
      ],
      notice: {
        title: 'Native English & Simplified Chinese UI (new in v0.3)',
        text: 'CutPro automatically matches your macOS language—displaying native English on English and all non-Chinese systems, and Simplified Chinese on Chinese systems. You can also switch manually anytime in Settings → General → Language with zero restart.',
      },
      sections: [
        {
          type: 'steps',
          h2: '4-step installation & permission setup',
          intro: `Verified on ${APP_MIN_OS} including Apple Silicon and Intel Macs.`,
          howtoName: 'How to install CutPro and enable macOS permissions',
          howtoDesc: `Install CutPro ${APP_TAG} from the official GitHub DMG, clear the unnotarized warning if needed, and enable Screen Recording and Accessibility permissions.`,
          items: [
            {
              title: 'Download and move to Applications',
              text: `Download CutPro-${APP_TAG}-macOS.dmg from the official GitHub release page (${APP_SIZE}). Open it and drag CutPro into your Applications folder before launching so macOS can persist your permissions and support in-app updates.`,
            },
            {
              title: 'Allow first launch (open-source unnotarized build)',
              text: 'Because this free MIT project does not pay for an Apple notarization certificate, macOS may warn that the developer cannot be verified. Only if you downloaded from the official GitHub release, run this single Terminal command to clear the quarantine flag:',
              cmd: 'xattr -cr /Applications/CutPro.app',
            },
            {
              title: 'Enable Screen Recording permission',
              text: 'Open CutPro Settings, click the button to open System Settings → Privacy & Security → Screen & System Audio Recording, toggle CutPro ON, and restart CutPro. System audio in MP4 recordings reuses this permission with no virtual driver needed; Microphone access is only requested the first time you click the mic button. If you upgraded from an older ad-hoc build (v0.2.3 or earlier) and an enabled switch still fails, click the permission reset helper once and restart.',
            },
            {
              title: 'Enable Accessibility for paced scrolling screenshots',
              text: 'For hands-free paced scrolling capture, turn CutPro ON in Accessibility (called “Device Control & Data Access” on macOS 27+). CutPro automatically re-checks the toggle in the background and activates paced scrolling the moment you switch back.',
            },
          ],
        },
        {
          type: 'table',
          h2: 'Default keyboard shortcuts',
          intro: 'All global shortcuts can be customized inside Menu Bar → Settings → Shortcuts.',
          caption: 'CutPro default global and capture canvas keyboard shortcuts',
          compact: true,
          columns: [
            { label: 'Shortcut', highlight: true },
            { label: 'What it does' },
          ],
          rows: [
            { feature: 'Screenshot & annotations', cells: ['<kbd>⌃ ⌥ A</kbd>', 'Select a region, annotate, pin, OCR, translate or ask AI'] },
            { feature: 'Scrolling screenshot', cells: ['<kbd>⌃ ⌥ L</kbd>', `Click a window and scroll to stitch up to ${MAX_SCROLL_HEIGHT}`] },
            { feature: 'Region video / GIF', cells: ['<kbd>⌃ ⌥ R</kbd>', 'Record MP4 (system & mic audio, live mute) or looping GIF'] },
            { feature: 'Annotation tools', cells: ['<kbd>R</kbd> <kbd>O</kbd> <kbd>A</kbd> <kbd>P</kbd> <kbd>M</kbd> <kbd>T</kbd> <kbd>N</kbd>', 'Rect, Circle, Arrow, Pen, Mosaic, Text, Step Number'] },
            { feature: 'Copy / Cancel / Delete', cells: ['<kbd>Return</kbd> / <kbd>Esc</kbd> / <kbd>Delete</kbd>', 'Copy lossless PNG, exit capture, or delete selected/last step'] },
          ],
        },
        {
          type: 'steps',
          h2: 'Optional: build from source yourself',
          intro: 'Requires macOS 14.0+ and Xcode Command Line Tools.',
          items: [
            {
              title: 'Clone and run the universal build script',
              text: 'Inspect every line of Swift code yourself and compile a local universal binary in under 20 seconds:',
              cmd: 'git clone https://github.com/Rskyss/cutpro.git && cd cutpro && ./scripts/build_app.sh --universal && open dist/CutPro.app',
            },
          ],
        },
        {
          type: 'releases',
          h2: 'Recent release highlights',
          items: [
            { ver: 'v0.4', date: '2026-12-28', text: 'Added system audio and microphone recording for MP4 screen captures with live single-track stereo mixing, soft limiting, real-time mute/unmute during recording, smart mic permission fallback, and extra crash hardening.' },
            { ver: 'v0.3.1', date: '2026-12-27', text: 'Fixed an intermittent macOS 27 crash in the screenshot pixel magnifier and hardened all canvas text rendering with cached, null-safe typography fallback.' },
            { ver: 'v0.3', date: '2026-12-27', text: 'Native system-matched English & Simplified Chinese UI across all windows, menus, and toolbars (auto-fallbacks to English on non-Chinese systems, with instant manual switch in Settings), plus synced Ask AI prompts and reply language.' },
            { ver: 'v0.2.6', date: '2026-12-13', text: 'Local stable-band alignment for lazy-loaded ad recovery, gentle Undo / Continue recovery bar, removed blocking permission overlay in scrolling preview, and added Accessibility / Device Control self-healing.' },
            { ver: 'v0.2.5', date: '2026-12-13', text: 'Zero-popup opaque in-place screenshot translation, direct mouse highlight-copy, single-line font height alignment, and smart menu-row separation.' },
            { ver: 'v0.2.4', date: '2026-12-11', text: 'Paced scrolling capture with smart fixed-bar cropping, animated sticker protection, stable signing certificate for permission persistence, and permission reset helper.' },
            { ver: 'v0.2.3', date: '2026-12-09', text: 'O(1) incremental scrolling capture up to 64,000 px, blank-space mismatch guard, and scrollable floating window for ultra-tall pinned captures.' },
          ],
        },
      ],
      faqs: [
        {
          q: 'Is running xattr -cr safe on CutPro?',
          a: 'Yes, provided you downloaded the DMG directly from the official github.com/Rskyss/cutpro/releases page. That command only removes macOS’s downloaded quarantine attribute for an unnotarized open-source app—it never disables System Integrity Protection or Gatekeeper globally.',
        },
        {
          q: 'I enabled Screen Recording, why does CutPro still fail to capture?',
          a: 'First verify you are running CutPro from /Applications and not from the mounted DMG. Next restart CutPro once (macOS requires a restart after Screen Recording changes). If it still fails after upgrading from an old build, click the built-in permission reset helper once and re-enable the switch.',
        },
        {
          q: 'Will updates erase my macOS permissions?',
          a: 'Not since v0.2.4. Releases use a stable signing identity so future in-app updates preserve your Screen Recording and Accessibility permissions automatically.',
        },
        {
          q: 'Where can I check if a Windows version exists?',
          a: 'An early Windows preview is linked from the footer and release page (v0.2.4). macOS remains the flagship native Swift build.',
        },
        {
          q: 'Does CutPro support native English menus?',
          a: 'Yes. Starting in v0.3, CutPro automatically matches your macOS system language—showing native English on English and any non-Chinese system, and Simplified Chinese on Chinese systems. You can also switch languages manually in Settings → General → Language without restarting.',
        },
      ],
      ctaTitle: `Ready to install CutPro ${APP_TAG}?`,
      ctaDesc: `Download the official ${APP_SIZE} universal DMG or inspect the full release history on GitHub.`,
    },
    zh: {
      title: `CutPro Mac 安装指南、免公证打开与权限排障教程`,
      description: `手把手教你安装 CutPro ${APP_TAG}（${APP_SIZE} 双芯片通用版）：拖入应用程序、首次打开无法验证安全处理、录屏与辅助功能/设备控制权限一键自救及全部默认快捷键表。`,
      eyebrow: '安装与权限排障',
      h1: `CutPro ${APP_TAG} 安装、首次打开与权限自救指南`,
      lead: `下载好仅 ${APP_SIZE} 的双芯片通用安装包后，按下面 4 步即可在 1 分钟内顺畅启用截图、长截图、录屏和离线提字，顺带把常见问题一次讲透。`,
      meta: [`最新版：${APP_TAG}`, `${APP_SIZE} 双芯片通用`, `${APP_MIN_OS}`],
      tldrTitle: '极简安装摘要',
      tldrText: `下载官方 CutPro-${APP_TAG}-macOS.dmg → 务必先拖进「应用程序」再打开 → 若提示无法验证执行一次官方放行命令 → 按指引开启屏幕录制与辅助功能（macOS 27 称「设备控制和数据访问」）并点「重启生效」即可使用。`,
      tldrBullets: [
        '切勿直接在只读 DMG 安装镜像里双击运行，否则权限无法保存且无法自动更新。',
        '从 v0.2.4 起公开包已启用固定证书签名，后续升级将自动保留系统权限。',
        '老用户遇到“开关已开却截不了图”，在设置页点一下「已开无效？」即可单清旧记录恢复。',
        '同时原生支持 Apple Silicon（M 系列）和 Intel 芯片 Mac，最低要求 macOS 14.0。',
      ],
      notice: {
        title: '中英双语自动匹配（v0.3 新特性）',
        text: '自 v0.3 起，CutPro 默认跟随 macOS 系统语言自动匹配界面（中文系统显示简体中文，英文及其他语种系统自动显示 English），也可在「设置 → 常规 → 界面语言」中随时手动切换，无需重启立即生效。',
      },
      sections: [
        {
          type: 'steps',
          h2: '四步完成安装与权限开启',
          intro: `适配 ${APP_MIN_OS}，覆盖 M 系列与 Intel 双架构 Mac。`,
          howtoName: '如何安装 CutPro 并正确开启 macOS 录屏与辅助功能权限',
          howtoDesc: `从官方发布页下载 CutPro ${APP_TAG} 并拖入应用程序，安全处理首次打开提示后完成录屏与长截图权限开启。`,
          items: [
            {
              title: '下载并拖入「应用程序」文件夹',
              text: `从 GitHub 官方发布页下载 CutPro-${APP_TAG}-macOS.dmg（仅 ${APP_SIZE}），打开后务必先将 CutPro 拖到右侧 Applications（应用程序）再启动，避免在只读镜像里运行。`,
            },
            {
              title: '首次打开提示「无法验证」的安全处理',
              text: '开源免费项目暂未购买苹果公证证书，macOS 首次会弹出拦截提醒。请先确认下载来源为官方 GitHub 发布页，再在终端执行一次以下命令即可正常启动：',
              cmd: 'xattr -cr /Applications/CutPro.app',
            },
            {
              title: '开启「屏幕录制」权限并重启生效',
              text: '在 CutPro 设置页点击「前往开启」，到系统设置 → 隐私与安全性 → 录屏与系统录音打开 CutPro 开关，再点「重启生效」。录屏的电脑内部原声直接复用此权限免装虚拟声卡；仅在首次主动点开麦克风开关时才申请麦克风权限。若是 v0.2.3 及更早临时签名版升级后开关已开却截不了图，点一次「已开无效？」按引导重开即可。',
            },
            {
              title: '开启「辅助功能 / 设备控制」权限解锁控速长截图',
              text: 'macOS 14～26 在「辅助功能」里开启 CutPro，macOS 27+ 在「设备控制和数据访问」里开启。开关拨好切回软件后，底部引导条会自动收起并立刻激活控速滚动，无需退出长截图。',
            },
          ],
        },
        {
          type: 'table',
          h2: '全部默认快捷键速查',
          intro: '所有全局快捷键都可在「顶部菜单栏小剪刀 → 设置 → 快捷键」中点击录制自定义。',
          caption: 'CutPro 全局与画布标注默认快捷键表',
          compact: true,
          columns: [
            { label: '默认快捷键', highlight: true },
            { label: '作用说明' },
          ],
          rows: [
            { feature: '智能截图与标注', cells: ['<kbd>⌃ ⌥ A</kbd>', '框选截图、7 大标注、贴图、离线提字、原位翻译与问 AI'] },
            { feature: '滚动长截图', cells: ['<kbd>⌃ ⌥ L</kbd>', `单击整窗自动去固定栏，控速滚动最高拼接 ${MAX_SCROLL_HEIGHT}`] },
            { feature: '区域录屏 / GIF', cells: ['<kbd>⌃ ⌥ R</kbd>', '录制高清 MP4（电脑原声 + 麦克风混音，中途可静音）或 GIF'] },
            { feature: '画布标注工具切换', cells: ['<kbd>R</kbd> <kbd>O</kbd> <kbd>A</kbd> <kbd>P</kbd> <kbd>M</kbd> <kbd>T</kbd> <kbd>N</kbd>', '依次为矩形、圆形、箭头、画笔、马赛克、文字、序号笔'] },
            { feature: '完成 / 取消 / 删除', cells: ['<kbd>Return</kbd> / <kbd>Esc</kbd> / <kbd>Delete</kbd>', '双击或回车无损复制、取消退出、删除选中或最近一步标注'] },
          ],
        },
        {
          type: 'steps',
          h2: '进阶：自己从源码一键编译',
          intro: '需 macOS 14.0+ 及 Xcode 命令行工具（xcode-select --install）。',
          items: [
            {
              title: '克隆仓库并运行双芯片通用构建脚本',
              text: '所有源码透明公开，本机约 20 秒内即可编出属于自己的双架构原生应用：',
              cmd: 'git clone https://github.com/Rskyss/cutpro.git && cd cutpro && ./scripts/build_app.sh --universal && open dist/CutPro.app',
            },
          ],
        },
        {
          type: 'releases',
          h2: '近期核心版本演进',
          items: [
            { ver: 'v0.4', date: '2026-12-28', text: '上线 MP4 区域录屏「电脑声音 + 麦克风」双源独立开关与单轨实时混音（默认开电脑声音、关麦克风），支持录制中途一键静音/闭麦、无麦/拒权优雅降级及极端边界防闪退加固。' },
            { ver: 'v0.3.1', date: '2026-12-27', text: '根治 macOS 27 下截图像素放大镜偶发闪退，并为全软件画布文字渲染建立统一预缓存与防空保护层。' },
            { ver: 'v0.3', date: '2026-12-27', text: '上线客户端跟随系统自动匹配中英双语界面（非中文系统自动兜底英文，设置页支持零重启即时切换，问 AI 快捷指令与回答语言同步联动）。' },
            { ver: 'v0.2.6', date: '2026-12-13', text: '根治长截图懒加载广告断层与「漏截了」回滚死锁，新增温和恢复条；去掉预览区居中黑卡并补齐辅助功能 / 设备控制一键自救。' },
            { ver: 'v0.2.5', date: '2026-12-13', text: '上线零弹窗原位实底覆盖翻译、直接划词复制、原图单行字号对齐排版与列表防误合并。' },
            { ver: 'v0.2.4', date: '2026-12-11', text: '上线长截图控速滚动与整窗智能去固定栏、动态表情防重拼；启用固定签名证书与录屏权限一键修复入口。' },
            { ver: 'v0.2.3', date: '2026-12-09', text: '升级轻量增量拼接架构（最高 64,000 px）、防纯白误接校验与超长桌面贴图滚动阅读小窗。' },
          ],
        },
      ],
      faqs: [
        {
          q: '执行 xattr -cr 这条命令安全吗？',
          a: '只要确认安装包来自官方 GitHub 发布页就完全安全。它只清除 CutPro 这一个开源应用上的“网络下载隔离标记”，不会关闭或削弱 macOS 任何全局安全机制。',
        },
        {
          q: '我已经在系统设置里开了录屏权限，为什么还是截不了图？',
          a: '先确认是否误在 DMG 安装镜像里直接运行（必须先拖入「应用程序」），并重启一次 CutPro。若仍未生效，直接点设置页的「已开无效？」，按引导重新打开开关并点「重启生效」即可。',
        },
        {
          q: '以后通过软件内自动更新升级，权限会失效吗？',
          a: '从 v0.2.4 起不会了。公开版已使用固定代码签名证书打包，后续版本升级会自动延续你的录屏和辅助功能权限。',
        },
        {
          q: '如何验证下载的安装包没有被篡改？',
          a: '务必只从官方发布页 github.com/Rskyss/cutpro/releases 下载，不下载来源不明的第三方搬运包；有疑问也可以随时查看开源代码或本地自编译。',
        },
        {
          q: '客户端支持英文界面吗？',
          a: '支持。自 v0.3 起，CutPro 默认跟随 macOS 系统语言自动切换简体中文与 English（非中文系统自动兜底英文），你也可以随时在「设置 → 常规 → 界面语言」中手动切换，无需重启。',
        },
      ],
      ctaTitle: `准备好安装 CutPro ${APP_TAG} 了吗？`,
      ctaDesc: `点击下载官方 ${APP_SIZE} 双芯片通用安装包，也可前往 GitHub 查看完整更新日志。`,
    },
  },
};

// 极简时间轴「更新日志 / Changelog」专页唯一事实数据源（与已获批 1:1 高保真定稿保持一致）
export const CHANGELOG_PAGE = {
  en: {
    title: 'CutPro Changelog — Release History & Updates for Mac',
    description: 'All CutPro for Mac releases, new features, improvements, and stability fixes from v0.1 to v0.4.',
    h1: 'Changelog',
    lead: 'New features, improvements, and fixes in CutPro.',
  },
  zh: {
    title: 'CutPro 更新日志 — Mac 版历次版本更新与改进记录',
    description: 'CutPro Mac 版从 v0.1 到 v0.4 的历次版本功能更新、体验打磨与稳定性修复记录。',
    h1: '更新日志',
    lead: 'CutPro 历次版本更新与改进记录。',
  },
  releases: [
    {
      ver: 'v0.4',
      isoDate: '2026-12-28',
      dateZh: '2026-12-28',
      dateEn: 'Dec 28, 2026',
      latest: true,
      titleZh: '录屏支持电脑声音与麦克风',
      titleEn: 'Audio recording for MP4 screen captures',
      pointsZh: [
        'MP4 录屏新增电脑声音与麦克风独立开关，双开自动混成单条立体声音轨',
        '录制与暂停中途可随时一键静音或闭麦，关闭麦克风立即熄灭橙点',
        '无麦、未授权或拔麦温和降级不中断录屏，加固极端情况防闪退',
      ],
      pointsEn: [
        'Added independent System Audio and Microphone toggles, mixed into one stereo track',
        'Mute or unmute either source live during recording or while paused',
        'Graceful fallback when unplugged or denied, plus extra stability hardening',
      ],
    },
    {
      ver: 'v0.3.1',
      isoDate: '2026-12-27',
      dateZh: '2026-12-27',
      dateEn: 'Dec 27, 2026',
      titleZh: '修复截图像素放大镜闪退',
      titleEn: 'Fixed pixel magnifier crash on macOS 27',
      pointsZh: [
        '修复 macOS 27 下截图移动鼠标时放大镜偶发闪退的问题',
        '全软件画布文字统一接入安全防空与预缓存机制',
      ],
      pointsEn: [
        'Eliminated intermittent crashes when moving the magnifier on macOS 27',
        'Unified canvas text rendering under cached, null-safe fallbacks',
      ],
    },
    {
      ver: 'v0.3',
      isoDate: '2026-12-27',
      dateZh: '2026-12-27',
      dateEn: 'Dec 27, 2026',
      titleZh: '支持跟随系统自动切换中英文',
      titleEn: 'Native English & Simplified Chinese UI',
      pointsZh: [
        '默认跟随 macOS 系统语言（非中文系统显示英文），设置页可免重启秒切',
        '问 AI 快捷指令与回答语言自动匹配当前界面语言',
      ],
      pointsEn: [
        'Auto-matches macOS language with zero-restart switching in Settings',
        'Synced Ask AI prompts and replies with the active UI language',
      ],
    },
    {
      ver: 'v0.2.6',
      isoDate: '2026-12-13',
      dateZh: '2026-12-13',
      dateEn: 'Dec 13, 2026',
      titleZh: '优化长截图防断层与权限引导',
      titleEn: 'Ad recovery & smoother permission prompts',
      pointsZh: [
        '解决网页懒加载广告导致长截图断层，新增「撤回上一段 / 从这里继续」',
        '移除长截图预览区居中黑卡，改为底部紧凑引导条',
        '设置页新增辅助功能 / 设备控制权限状态与一键修复入口',
      ],
      pointsEn: [
        'Handled late-loading web ads cleanly with Undo / Continue recovery',
        'Replaced the blocking overlay with a compact bottom permission bar',
        'Added an inline Accessibility / Device Control reset row in Settings',
      ],
    },
    {
      ver: 'v0.2.5',
      isoDate: '2026-12-13',
      dateZh: '2026-12-13',
      dateEn: 'Dec 13, 2026',
      titleZh: '升级原位实底覆盖翻译',
      titleEn: 'In-place opaque screenshot translation',
      pointsZh: [
        '点击翻译直接在截图原位覆盖译文，无需弹出独立大窗',
        '鼠标滑上可直接拖选或双击划词复制，并支持叠加标注导出',
      ],
      pointsEn: [
        'Translate directly inside your selection with background color matching',
        'Select text and copy straight from the overlay, or keep annotating',
      ],
    },
    {
      ver: 'v0.2.4',
      isoDate: '2026-12-11',
      dateZh: '2026-12-11',
      dateEn: 'Dec 11, 2026',
      titleZh: '长截图控速滚动与固定签名',
      titleEn: 'Paced scrolling & stable code signing',
      pointsZh: [
        '新增控速滚动与整窗智能去固定栏，快速滚动也不容易漏截',
        '启用固定签名证书，后续升级自动保留系统权限',
      ],
      pointsEn: [
        'Added paced scrolling and automatic fixed toolbar/sidebar cropping',
        'Enabled stable signing so future updates preserve permissions',
      ],
    },
    {
      ver: 'v0.2.3',
      isoDate: '2026-12-09',
      dateZh: '2026-12-09',
      dateEn: 'Dec 9, 2026',
      titleZh: '优化超长滚动截图性能',
      titleEn: 'Smooth scrolling up to 64,000 px',
      pointsZh: [
        '升级轻量增量拼接，连截几十屏依然流畅不卡顿',
        '超长贴图自动切换为清晰滚动阅读小窗',
      ],
      pointsEn: [
        'Incremental stitching keeps ultra-tall captures fast and stable',
        'Pinned tall screenshots open in a scrollable floating window',
      ],
    },
    {
      ver: 'v0.2.2',
      isoDate: '2026-12-09',
      dateZh: '2026-12-09',
      dateEn: 'Dec 9, 2026',
      titleZh: '支持 Apple 芯片与 Intel 双架构通用',
      titleEn: 'Universal Apple Silicon & Intel build',
      pointsZh: [
        '单个安装包原生同时支持 M 系列与 Intel Mac，体积仅 3.2 MB',
      ],
      pointsEn: [
        'Single 3.2 MB native installer for both Apple Silicon and Intel Macs',
      ],
    },
    {
      ver: 'v0.2.1',
      isoDate: '2026-12-09',
      dateZh: '2026-12-09',
      dateEn: 'Dec 9, 2026',
      titleZh: '升级更新小红点提醒',
      titleEn: 'Subtle menu bar update indicator',
      pointsZh: [
        '有新版本时在顶部菜单栏小剪刀与设置旁亮起小红点提醒',
      ],
      pointsEn: [
        'Shows a clean red dot on the menu bar icon when an update is ready',
      ],
    },
    {
      ver: 'v0.2',
      isoDate: '2026-12-09',
      dateZh: '2026-12-09',
      dateEn: 'Dec 9, 2026',
      titleZh: '新增内置自动检查与一键更新',
      titleEn: 'Built-in one-click auto-updater',
      pointsZh: [
        '启动静默检查新版本，设置页一键下载并原地重启升级',
        '内置替换异常自动回滚机制，升级更安心',
      ],
      pointsEn: [
        'Silent update checks with one-click download and relaunch in Settings',
        'Automatic rollback protection if installation is interrupted',
      ],
    },
    {
      ver: 'v0.1.2',
      isoDate: '2026-12-09',
      dateZh: '2026-12-09',
      dateEn: 'Dec 9, 2026',
      titleZh: '修复快捷键录制与贴图体验',
      titleEn: 'Shortcut recorder fix & pin redesign',
      pointsZh: [
        '修复密码框焦点冲突导致快捷键无法录制的问题',
        '简化桌面贴图操作，工具栏新增拖拽把手，问 AI 支持富文本排版',
      ],
      pointsEn: [
        'Fixed focus lock blocking global shortcut recording in Settings',
        'Simplified pin windows, added a toolbar drag handle, and rich Ask AI replies',
      ],
    },
    {
      ver: 'v0.1.1',
      isoDate: '2026-12-08',
      dateZh: '2026-12-08',
      dateEn: 'Dec 8, 2026',
      titleZh: '修复输入框复制粘贴快捷键',
      titleEn: 'Fixed copy/paste across all inputs',
      pointsZh: [
        '全软件输入框恢复支持 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z 标准快捷键',
      ],
      pointsEn: [
        'Restored standard ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z shortcuts in every text field',
      ],
    },
    {
      ver: 'v0.1',
      isoDate: '2026-12-08',
      dateZh: '2026-12-08',
      dateEn: 'Dec 8, 2026',
      titleZh: 'CutPro 首个版本发布',
      titleEn: 'Initial release of CutPro',
      pointsZh: [
        '支持高清截图与 7 大可二次编辑标注、桌面贴图、离线 OCR',
        '支持滚动长截图、区域录屏 / GIF，以及可选 AI 翻译与问图',
      ],
      pointsEn: [
        'Editable annotations, floating pins, and offline Apple Vision OCR',
        'Scrolling capture, MP4/GIF recording, plus optional BYOK AI tools',
      ],
    },
  ],
};
