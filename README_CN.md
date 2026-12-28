<div align="center">

# CutPro

**为 macOS 精心打造的原生截图与视觉效率工具（双芯片通用安装包仅 4.1 MB）**

免费开源的 macOS 原生 PixPin / Snipaste 替代方案 —— 纯 Swift 原生构建，告别 Electron 臃肿

[**中文官网**](https://cp.aisoup.ai/zh/) · [**竞品对比**](https://cp.aisoup.ai/zh/compare/) · [**直接下载 DMG (v0.4)**](https://github.com/Rskyss/cutpro/releases/download/v0.4/CutPro-v0.4-macOS.dmg) · [**English**](README.md) · [**更新记录**](CHANGELOG.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-纯原生开发-6366F1?style=flat-square&logo=swift&logoColor=white)
![Size](https://img.shields.io/badge/通用包体积-4.1%20MB-0EA5E9?style=flat-square)
![Offline](https://img.shields.io/badge/核心功能-100%25%20离线免费-10B981?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-64748B?style=flat-square)

</div>

---

## 核心功能一览

| 功能模块 | 解决什么问题 | 关键体验 |
| :--- | :--- | :--- |
| **智能截图与标注** | 精准框选、随手标注说明 | 自动吸附窗口边界、放大镜像素取色；内置矩形、圆形、箭头、画笔、涂抹马赛克、文字、序号笔 7 大高频工具，**画完随时可点选移动、拖手柄缩放、双击原位改字或改色** |
| **桌面悬浮贴图** | 对照信息不用来回切窗口 | 一键将截图钉在所有窗口最前方，支持滚轮无级缩放、调节透明度 |
| **离线文字识别（OCR）** | 从图片中快速提取文字 | 基于 Apple Vision 本地引擎，**断网可用、不上传任何图片**；独立结果窗支持划词改字、一键合并换行或恢复分段 |
| **高清滚动长截图** | 完整保存长聊天记录与网页 | **控速滚动防漏截**（在左侧预览窗或框选区往下滚，由 CutPro 稳稳跟进），自动剔除顶栏/侧栏/底栏、最高支持 **64,000px 无损 Retina 清晰度**，内置动态表情防误拼与无损分段撤销 |
| **区域录屏与 GIF** | 演示操作流程、制作动图 | 自由框选区域一键录制高清 MP4（**支持电脑原声与麦克风讲解独立开关、单轨实时混音及录制中途一键静音**）或循环 GIF，支持暂停/续录与鼠标光标显隐开关 |
| **AI 翻译与问图** *(可选)* | 看懂外文界面、快速读懂报错 | **零弹窗原位实底覆盖翻译**（按原图单行字号对齐、直接划词复制、原地切 5 种语言、一键对比原文，支持继续叠加标注导出）；**截图问 AI** 支持流式多轮追问，并优先聚焦你用箭头或红框圈出的位置 |

---

## 与主流 Mac 截图工具客观对比

以下基于公开规格核对（2026-12），完整对比与坦诚选型建议详见 [**中文官网竞品对比页**](https://cp.aisoup.ai/zh/compare/)。

| 工具 | 价格与协议 | 滚动长截图 | 离线 OCR | 录屏 / GIF | 原位翻译 / 问 AI | 支持平台 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **CutPro (v0.4)** | **永久免费 · MIT 开源** | 支持（控速，最高 **64,000 px**，自动去固定栏） | 支持（Apple Vision） | **MP4（电脑原声+麦克风） / GIF** | 支持（自备密钥） | macOS 14+ 双芯片；Win 预览版 |
| **CleanShot X** | 付费买断（约 $29 + 云服务） | 支持 | 支持 | MP4 / GIF + 声音 | 不支持 | 仅 macOS |
| **PixPin** | 基础免费 + 专业版付费 | 支持 | 支持 | 支持 | 需付费/扩展 | macOS / Windows |
| **Snipaste** | 基础免费 + 专业版付费 | 不支持 | 不支持 | 不支持 | 不支持 | macOS / Windows / Linux |
| **macOS 自带截图** | 免费（系统自带） | 不支持 | 仅预览/实况文本 | 仅 MOV（无 GIF） | 不支持 | 仅 macOS |

> **坦诚边界：** 若你需要摄像头人像画中画或自带云端短链分享，更推荐 CleanShot X；若主力系统是 Windows，PixPin 或 Snipaste 目前更成熟。

---

## 安装与启动

### 方式一：直接下载安装（推荐 · 同时支持 M 系列与 Intel 芯片 Mac）

1. 点击下载 [**CutPro-v0.4-macOS.dmg**](https://github.com/Rskyss/cutpro/releases/download/v0.4/CutPro-v0.4-macOS.dmg)（双芯片通用版约 **4.1 MB**，M 系列与 Intel Mac 通用）。
2. 双击打开后，**务必先将 CutPro 拖入右侧 Applications（应用程序）** 文件夹再打开（直接从安装包里运行会弹出提醒且导致权限无法留存）。
3. **首次打开提示**：由于开源项目未购买苹果公证证书，如果 macOS 提示“无法打开”或“已损坏”，在终端运行一次以下命令即可正常打开：
   ```bash
   xattr -cr /Applications/CutPro.app
   ```
4. **开启录屏权限**：在设置页点 **「前往开启」**，在「系统设置 → 隐私与安全性 → 录屏与系统录音」打开 **CutPro** 后，按提示点击 **「重启生效」** 即可开始截图。若从旧版升级后遇到“开关已开却截不了图”，在设置页点一下 **「已开无效？」** 并按提示重启一次即可恢复（从 `v0.2.4` 起采用固定证书打包，后续升级将自动保留权限）。

### 方式二：从源码编译（同时支持 Apple Silicon 与 Intel）

需 macOS 14.0 及以上，并已安装 Xcode 命令行工具（`xcode-select --install`）：

```bash
git clone https://github.com/Rskyss/cutpro.git
cd cutpro
./scripts/build_app.sh --universal && open dist/CutPro.app
```

---

## 怎么使用

启动后，CutPro 会安静常驻在顶部菜单栏（小剪刀图标）。你可以点击小剪刀选择功能，也可以直接按全局快捷键随时唤起。

### 默认全局快捷键

所有全局快捷键均可在 **菜单栏小剪刀 → 设置 → 快捷键** 中点击录制修改，冲突时会自动提醒。

| 功能 | 默认快捷键 | 说明 |
| :--- | :---: | :--- |
| **截图** | `⌃ ⌥ A` | 框选截图、标注、贴图、OCR、AI 翻译与问图 |
| **滚动长截图** | `⌃ ⌥ L` | 框选滚动区域后正常滚动页面，自动拼接长图 |
| **区域录屏 / GIF** | `⌃ ⌥ R` | 框选录制区域，支持导出 MP4 视频或 GIF 动图 |

### 截图界面高频操作

- **完成复制**：双击选区或按 `Return`（无损写入剪贴板）
- **取消操作**：按 `Esc` 或右键单击
- **单步删除**：点垃圾桶图标或按 `Delete`（有选中标注时只删选中的那一条，没选中时一步一步删掉最近一步；也支持 `⌘ Z`）
- **标注工具快捷键**：`R` 矩形 · `O` 圆形 · `A` 箭头 · `P` 画笔 · `M` 马赛克 · `T` 文字 · `N` 序号笔
- **长截图小技巧**：直接单击整个窗口框选（推荐），在左侧预览窗或框选区内向下滚动，CutPro 会按截得过来的速度稳步跟上；网页懒加载图片或广告会自动无损覆盖拼接，偶遇大弹窗遮挡可关弹窗自动恢复或点「从这里继续」

---

## AI 功能配置（可选）

> **截图、标注、马赛克、贴图、离线 OCR、滚动长截图、录屏 / GIF 全部在本地运行，无需任何 API 密钥即可永久免费使用。** 未配置或未通过连接检测时，工具栏上的「截图翻译」与「问 AI」图标会自动置灰。

如需启用「截图翻译」和「截图问 AI」：

1. 点击顶部菜单栏小剪刀 → **设置** → **AI 助手**；
2. 填入你的 **API 密钥**（兼容阿里云百炼 / Qwen、OpenAI、DeepSeek 及任意 OpenAI 格式接口），按需调整 **接口地址** 与 **翻译 / 识图模型**；
3. 点击 **检测连接**，显示「已连接可用」后，截图工具栏里的翻译与问 AI 图标将自动点亮。

*进阶提示：如需在本机打包时自动预置默认配置，可将 `.env.example` 复制为 `.env.local` 并填入参数后运行 `./scripts/build_app.sh`（`.env.local` 已被 `.gitignore` 忽略，不会进入代码仓库）。*

---

## 设计理念

- **纯原生，轻快到底**：100% Swift + AppKit + SwiftUI 原生构建，无 Electron 臃肿体积，双芯片通用安装包仅 4.1 MB，内置跟随系统自动匹配中英双语界面，常驻后台几乎零感知，并内置应用内一键自动更新。
- **所见即所得**：截图不隐藏桌面窗口，拖动选区时工具栏自动隐去、停稳后再浮现，把视野完整留给屏幕内容。
- **克制且顺手**：统一单色线性图标、5 款强调色随心切换、原生适配多显示器与刘海屏，拒绝多余弹窗与干扰文案。
- **隐私边界清晰**：高频核心功能全部本地离线完成；仅在你主动点击「翻译」或「问 AI」时，才会将当前截图发往你自己配置的接口。

---

## 官网深度指南与出品方

- [**CutPro 中文官网（互动演示）**](https://cp.aisoup.ai/zh/) · [**English Website**](https://cp.aisoup.ai/)
- [**CutPro 与 CleanShot X / PixPin / Snipaste 客观对比**](https://cp.aisoup.ai/zh/compare/)
- [**滚动长截图深度指南（最高 64,000 px）**](https://cp.aisoup.ai/zh/scrolling-screenshot/)
- [**离线文字识别、原位翻译与问 AI**](https://cp.aisoup.ai/zh/offline-ocr-translate/)
- [**安装指南、免公证打开与权限排障**](https://cp.aisoup.ai/zh/install-guide/)
- 出品方：Rsky · [**AIsoup Lab**](https://www.aisoup.ai/)（原生支持跟随系统自动匹配简体中文与 English 双语界面）

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。如果 CutPro 帮到了你，欢迎点一颗 ⭐️ Star 支持一下！
