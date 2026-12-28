<div align="center">

# CutPro

**A lightweight, native macOS screenshot & visual productivity tool (~4.1 MB Universal)**

An open-source native alternative to PixPin & Snipaste — built in pure Swift with zero Electron bloat.

[**Official Website**](https://cp.aisoup.ai/) · [**Compare Alternatives**](https://cp.aisoup.ai/compare/) · [**Download DMG (v0.4)**](https://github.com/Rskyss/cutpro/releases/download/v0.4/CutPro-v0.4-macOS.dmg) · [**简体中文**](README_CN.md) · [**Changelog**](CHANGELOG.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-100%25%20Native-6366F1?style=flat-square&logo=swift&logoColor=white)
![Size](https://img.shields.io/badge/DMG%20Size-4.1%20MB%20Universal-0EA5E9?style=flat-square)
![Offline](https://img.shields.io/badge/Core%20Features-100%25%20Offline-10B981?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-64748B?style=flat-square)

</div>

---

## Why CutPro?

Most screenshot tools on macOS are either paid subscriptions, bloated Electron apps, or missing scrolling capture / GIF recording / AI vision. **CutPro** is a free, MIT-licensed native Swift alternative to CleanShot X, PixPin, and Snipaste that packs everything into a **4.1 MB universal app** (Apple Silicon & Intel, macOS 14.0+) — instant launch, offline core tools, auto system-matched **English & Simplified Chinese UI**, and quiet menu bar living.

| Feature | What It Does | Highlights |
| :--- | :--- | :--- |
| **Smart Screenshot & Annotations** | Capture & explain in seconds | Auto window snapping, pixel-level color magnifier, and 7 editable tools (Rectangle, Circle, Arrow, Pen, Brush Mosaic, Text, Step Number). **Select, move, resize, recolor, or double-click text to edit anytime.** |
| **Floating Pin Windows** | Keep reference info on top | Pin screenshots above all windows. Scroll to zoom smoothly, adjust opacity, and never alt-tab back and forth. |
| **Offline OCR** | Extract text without internet | Powered by Apple Vision locally — **100% offline, zero uploads**. Edit recognized text directly, merge line breaks in one click, or copy all. |
| **Retina Scrolling Screenshot** | Capture long chats & web pages | **Paced scrolling capture** (scroll inside the live preview or selection and CutPro paces the page so frames never drop), auto-crops fixed toolbars/sidebars, lossless Retina stitching up to **64,000 px**, animated sticker protection, and segment undo. |
| **Region Recorder (MP4 / GIF)** | Record demos & bug reports | Capture any screen area to crisp H.264 MP4 (**with system audio & microphone mixing, live mute/unmute, pause/resume**) or looping GIF with cursor toggle. |
| **AI Translate & Ask AI** *(Optional)* | Read foreign UIs & debug faster | **Zero-popup In-place Overlay Translation** directly inside the capture selection (100% opaque background match, original line-height font alignment, direct mouse text selection & copy, instant 5-language switch & compare), plus streaming multi-turn **Ask AI** that focuses on your drawn arrows/boxes. Works with any OpenAI-compatible API. |

---

## CutPro vs Other macOS Screenshot Tools

Quick objective snapshot (verified 2026-12) — read the full comparison and honest trade-offs on the [**official comparison page**](https://cp.aisoup.ai/compare/).

| Tool | Price & License | Scrolling Capture | Offline OCR | MP4 / GIF | In-Place AI Translate | Platform |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **CutPro (v0.4)** | **Free · MIT open source** | Yes (paced, up to **64,000 px**, auto-crops bars) | Yes (Apple Vision) | **MP4 (system + mic audio) & GIF** | Yes (BYOK) | macOS 14+ (Universal); Windows preview |
| **CleanShot X** | Paid ($29 + optional cloud) | Yes | Yes | MP4 & GIF + audio | No | macOS only |
| **PixPin** | Freemium | Yes | Yes | Yes | Via Pro / extensions | macOS & Windows |
| **Snipaste** | Free / Paid Pro | No | No | No | No | macOS, Windows & Linux |
| **macOS Screenshot** | Free (built-in) | No | Preview / Live Text only | MOV only (no GIF) | No | macOS only |

> **Honest note:** CutPro does not yet include webcam overlays or hosted cloud links (choose CleanShot X if you need those). If Windows is your primary OS, PixPin and Snipaste are more mature cross-platform options today.

---

## Install (No Coding Required)

### Option 1: Direct Download (Recommended · Universal: Apple Silicon & Intel)

1. Download [**CutPro-v0.4-macOS.dmg**](https://github.com/Rskyss/cutpro/releases/download/v0.4/CutPro-v0.4-macOS.dmg) (~4.1 MB Universal, Apple Silicon & Intel).
2. Open the DMG and **drag CutPro into Applications before launching** (running directly from the disk image shows a reminder and prevents permission persistence).
3. **First launch note (open-source app without notarization)**: If macOS says the app is from an unidentified developer or damaged, run once in Terminal:
   ```bash
   xattr -cr /Applications/CutPro.app
   ```
4. **Screen Recording permission**: Click **Enable** in Settings, toggle **CutPro** on in *System Settings → Privacy & Security → Screen & System Audio Recording*, then click **Restart**. If upgrading from an older ad-hoc build (`v0.2.3` or earlier) leaves an enabled switch ineffective, click **Not working?** in Settings once (starting with `v0.2.4`, releases use a stable signing certificate so future updates preserve permissions).

> **Native Bilingual UI (new in v0.3):** CutPro automatically matches your macOS system language — showing **English** on English and all non-Chinese systems, and **Simplified Chinese** on Chinese systems. You can also switch anytime in **Settings → General → Language** with zero restart.

### Option 2: Build from Source (Apple Silicon & Intel)

Requires **macOS 14.0+** and Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/Rskyss/cutpro.git
cd cutpro
./scripts/build_app.sh --universal && open dist/CutPro.app
```

---

## Shortcuts & Quick Tips

CutPro lives quietly in your menu bar (scissors icon). All global shortcuts can be customized in **Menu Bar → Settings → Shortcuts**.

| Action | Default Shortcut |
| :--- | :---: |
| **Screenshot** | `⌃ ⌥ A` |
| **Scrolling Screenshot** | `⌃ ⌥ L` |
| **Screen / GIF Recorder** | `⌃ ⌥ R` |

**Inside the capture canvas:**
- **Copy lossless PNG**: Double-click selection or press `Return`
- **Cancel**: `Esc` or right-click
- **Delete**: Click trash icon or press `Delete` (deletes selected annotation, or removes last step one by one; `⌘ Z` also works)
- **Tool shortcuts**: `R` Rect · `O` Circle · `A` Arrow · `P` Pen · `M` Mosaic · `T` Text · `N` Step

---

## Optional AI Setup (BYOK)

> **Screenshots, annotations, mosaic, pin, offline OCR, scrolling capture, and MP4/GIF recording are 100% local and free forever — no API key needed.**

When no API key is verified, the **Translate** and **Ask AI** icons stay dimmed in the toolbar so they never get in your way. To enable them:

1. Open **Menu Bar → Settings → AI Assistant**.
2. Enter your **API Key** (supports OpenAI, Alibaba Cloud DashScope / Qwen, DeepSeek, or any OpenAI-compatible endpoint) and adjust the Base URL / models if needed.
3. Click **Test Connection** — once verified, both AI icons light up immediately.

---

## Design Principles

- **Pure Native, Ultra-Light**: 100% Swift + AppKit + SwiftUI. ~4.0 MB universal package (Apple Silicon & Intel), instant launch, minimal memory footprint, and built-in one-click updates from Settings.
- **WYSIWYG Capture**: Captures your desktop exactly as seen, auto-hides the toolbar while dragging selections, and stays out of your way.
- **Thoughtful Details**: Unified monochrome icons, 5 accent themes, multi-monitor & notch support, and zero bloatware.
- **Clear Privacy Boundary**: Core tools run completely offline. Images are only sent to your own configured API when you explicitly trigger Translate or Ask AI.

---

## Official Guides & AI Docs

- [**Official Website (Interactive Demos)**](https://cp.aisoup.ai/) · [**中文官网**](https://cp.aisoup.ai/zh/)
- [**CutPro vs CleanShot X, PixPin & Snipaste**](https://cp.aisoup.ai/compare/)
- [**Scrolling Screenshot Guide (up to 64,000 px)**](https://cp.aisoup.ai/scrolling-screenshot/)
- [**Offline OCR, In-Place Translation & Ask AI**](https://cp.aisoup.ai/offline-ocr-translate/)
- [**Installation, Permissions & Shortcuts Guide**](https://cp.aisoup.ai/install-guide/)
- [**AI-Readable Docs (llms.txt)**](https://cp.aisoup.ai/llms.txt) · [**Full Knowledge Base (llms-full.txt)**](https://cp.aisoup.ai/llms-full.txt)
- Built by Rsky at [**AIsoup Lab**](https://www.aisoup.ai/)

---

## License

Released under the [MIT License](LICENSE). If CutPro saves you time, a ⭐️ Star helps others discover it!
