<div align="center">

# CutPro

[Windows x64 预览版 · 构建与使用说明](windows/README.md)

**为 macOS 精心打造的原生截图与视觉效率工具（双芯片通用安装包仅 3.2 MB）**

免费开源的 macOS 原生 PixPin / Snipaste 替代方案 —— 纯 Swift 原生构建，告别 Electron 臃肿

[**English**](README.md) · [**简体中文**](README_CN.md) · [**直接下载 DMG (v0.2.3)**](https://github.com/Rskyss/cutpro/releases/download/v0.2.3/CutPro-v0.2.3-macOS.dmg) · [**更新记录**](CHANGELOG.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-纯原生开发-6366F1?style=flat-square&logo=swift&logoColor=white)
![Size](https://img.shields.io/badge/通用包体积-3.2%20MB-0EA5E9?style=flat-square)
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
| **高清滚动长截图** | 完整保存长聊天记录与网页 | 框选后正常滚动即自动无缝拼接，最高支持 **64,000px 无损 Retina 清晰度**，内置动态表情防误拼、侧边实时预览与分段撤销 |
| **区域录屏与 GIF** | 演示操作流程、制作动图 | 自由框选区域一键录制高清 MP4 或循环 GIF，支持录制中暂停/续录与鼠标光标显隐开关 |
| **AI 翻译与问图** *(可选)* | 看懂外文界面、快速读懂报错 | **原图覆盖翻译**（自动采底色自然回填）与**双语对照**双模式；**截图问 AI** 支持流式多轮追问，并优先聚焦你用箭头或红框圈出的位置 |

---

## 安装与启动

### 方式一：直接下载安装（推荐 · 同时支持 M 系列与 Intel 芯片 Mac）

1. 点击下载 [**CutPro-v0.2.3-macOS.dmg**](https://github.com/Rskyss/cutpro/releases/download/v0.2.3/CutPro-v0.2.3-macOS.dmg)（双芯片通用版约 **3.2 MB**，M 系列与 Intel Mac 通用）。
2. 双击打开后，将 **CutPro** 拖入右侧 **Applications（应用程序）** 文件夹。
3. **首次打开提示**：由于开源项目未购买苹果公证证书，如果 macOS 提示“无法打开”或“已损坏”，在终端运行一次以下命令即可正常打开：
   ```bash
   xattr -cr /Applications/CutPro.app
   ```
4. 首次启动按提示在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 **CutPro**，即可使用全部功能。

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
- **长截图小技巧**：框选区域后按正常速度向下滚动即可；若滚得太快出现提示，放慢一点或点「撤销上一段」即可精准补齐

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

- **纯原生，轻快到底**：100% Swift + AppKit + SwiftUI 原生构建，无 Electron 臃肿体积，双芯片通用安装包仅 3.2 MB，常驻后台几乎零感知，并内置应用内一键自动更新。
- **所见即所得**：截图不隐藏桌面窗口，拖动选区时工具栏自动隐去、停稳后再浮现，把视野完整留给屏幕内容。
- **克制且顺手**：统一单色线性图标、5 款强调色随心切换、原生适配多显示器与刘海屏，拒绝多余弹窗与干扰文案。
- **隐私边界清晰**：高频核心功能全部本地离线完成；仅在你主动点击「翻译」或「问 AI」时，才会将当前截图发往你自己配置的接口。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。如果 CutPro 帮到了你，欢迎点一颗 ⭐️ Star 支持一下！
