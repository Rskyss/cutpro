<div align="center">

# CutPro

**A lightweight, native macOS screenshot & visual productivity tool (~3.9 MB Universal)**

An open-source native alternative to PixPin & Snipaste — built in pure Swift with zero Electron bloat.

[**English**](README.md) · [**简体中文**](README_CN.md) · [**Download DMG (v0.2.6)**](https://github.com/Rskyss/cutpro/releases/download/v0.2.6/CutPro-v0.2.6-macOS.dmg) · [**Changelog**](CHANGELOG.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-100%25%20Native-6366F1?style=flat-square&logo=swift&logoColor=white)
![Size](https://img.shields.io/badge/DMG%20Size-3.9%20MB%20Universal-0EA5E9?style=flat-square)
![Offline](https://img.shields.io/badge/Core%20Features-100%25%20Offline-10B981?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-64748B?style=flat-square)

</div>

---

## Why CutPro?

Most screenshot tools on macOS are either paid subscriptions, bloated Electron apps, or missing scrolling capture / GIF recording / AI vision. **CutPro** packs everything into a **3.9 MB universal native Swift app** (Apple Silicon & Intel) that starts instantly and stays quietly in your menu bar.

| Feature | What It Does | Highlights |
| :--- | :--- | :--- |
| **Smart Screenshot & Annotations** | Capture & explain in seconds | Auto window snapping, pixel-level color magnifier, and 7 editable tools (Rectangle, Circle, Arrow, Pen, Brush Mosaic, Text, Step Number). **Select, move, resize, recolor, or double-click text to edit anytime.** |
| **Floating Pin Windows** | Keep reference info on top | Pin screenshots above all windows. Scroll to zoom smoothly, adjust opacity, and never alt-tab back and forth. |
| **Offline OCR** | Extract text without internet | Powered by Apple Vision locally — **100% offline, zero uploads**. Edit recognized text directly, merge line breaks in one click, or copy all. |
| **Retina Scrolling Screenshot** | Capture long chats & web pages | **Paced scrolling capture** (scroll inside the live preview or selection and CutPro paces the page so frames never drop), auto-crops fixed toolbars/sidebars, lossless Retina stitching up to **64,000 px**, animated sticker protection, and segment undo. |
| **Region Recorder (MP4 / GIF)** | Record demos & bug reports | Capture any screen area to crisp H.264 MP4 or looping GIF with pause/resume and cursor toggle. |
| **AI Translate & Ask AI** *(Optional)* | Read foreign UIs & debug faster | **Zero-popup In-place Overlay Translation** directly inside the capture selection (100% opaque background match, original line-height font alignment, direct mouse text selection & copy, instant 5-language switch & compare), plus streaming multi-turn **Ask AI** that focuses on your drawn arrows/boxes. Works with any OpenAI-compatible API. |

---

## Install (No Coding Required)

### Option 1: Direct Download (Recommended · Universal: Apple Silicon & Intel)

1. Download [**CutPro-v0.2.6-macOS.dmg**](https://github.com/Rskyss/cutpro/releases/download/v0.2.6/CutPro-v0.2.6-macOS.dmg) (~3.9 MB Universal, Apple Silicon & Intel).
2. Open the DMG and **drag CutPro into Applications before launching** (running directly from the disk image shows a reminder and prevents permission persistence).
3. **First launch note (open-source app without notarization)**: If macOS says the app is from an unidentified developer or damaged, run once in Terminal:
   ```bash
   xattr -cr /Applications/CutPro.app
   ```
4. **Screen Recording permission**: Click **前往开启** in Settings, toggle **CutPro** on in *System Settings → Privacy & Security → Screen & System Audio Recording*, then click **重启生效** to activate. If upgrading from an older ad-hoc build leaves an enabled switch ineffective, click **已开无效？** in Settings to reset stale records once (starting with `v0.2.4`, releases use a stable signing certificate so future updates preserve permissions).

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

- **Pure Native, Ultra-Light**: 100% Swift + AppKit + SwiftUI. ~3.9 MB universal package (Apple Silicon & Intel), instant launch, minimal memory footprint, and built-in one-click updates from Settings.
- **WYSIWYG Capture**: Captures your desktop exactly as seen, auto-hides the toolbar while dragging selections, and stays out of your way.
- **Thoughtful Details**: Unified monochrome icons, 5 accent themes, multi-monitor & notch support, and zero bloatware.
- **Clear Privacy Boundary**: Core tools run completely offline. Images are only sent to your own configured API when you explicitly trigger Translate or Ask AI.

---

## License

Released under the [MIT License](LICENSE). If CutPro saves you time, a ⭐️ Star helps others discover it!
