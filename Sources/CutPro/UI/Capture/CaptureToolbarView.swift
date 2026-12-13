import SwiftUI

/// 截图选区控制态模型（与 AppKit 画布双向同步）
@MainActor
final class CaptureToolbarState: ObservableObject {
    @Published var activeTool: AnnotationTool? = nil
    @Published var strokeWeight: StrokeWeight = .medium
    @Published var activeColor: NSColor = DesignTokens.annotationPalette[0]
    @Published var annotationCount: Int = 0
    @Published var hasSelectedAnnotation: Bool = false
    @Published var isRecognizingOCR: Bool = false
    @Published var isTranslateActive: Bool = false
    @Published var isTranslating: Bool = false
    @Published var isComparingOriginal: Bool = false
    @Published var translateLanguage: TranslationTargetLanguage = AppState.shared.translationTargetLanguage
    @Published var isShowingLanguagePicker: Bool = false
    @Published var totalTranslateFieldCount: Int = 0
    @Published var translateCopyButtonTitle: String = "复制译文"
    @Published var bottomTipMessage: String? = nil

    var hasSecondaryBar: Bool {
        (activeTool != nil && activeTool != .select) || isTranslateActive
    }

    private var bottomTipClearWorkItem: DispatchWorkItem?

    let onSelectTool: (AnnotationTool?) -> Void
    let onStrokeWeightChanged: (StrokeWeight) -> Void
    let onColorChanged: (NSColor) -> Void
    let onDelete: () -> Void
    let onLongScreenshot: () -> Void
    let onScreenRecord: () -> Void
    let onOCR: () -> Void
    let onTranslate: () -> Void
    var onTranslateLanguageChanged: ((TranslationTargetLanguage) -> Void)?
    var onToggleCompareOriginal: (() -> Void)?
    var onCopyTranslatedText: (() -> Void)?
    let onAskAI: () -> Void
    let onPin: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let onCopy: () -> Void
    var onLayoutNeeded: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((CGSize) -> Void)?

    func showBottomTip(_ message: String) {
        bottomTipClearWorkItem?.cancel()
        bottomTipMessage = message
        let work = DispatchWorkItem { [weak self] in
            self?.bottomTipMessage = nil
        }
        bottomTipClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    func hideBottomTip() {
        bottomTipClearWorkItem?.cancel()
        bottomTipMessage = nil
    }

    init(
        onSelectTool: @escaping (AnnotationTool?) -> Void,
        onStrokeWeightChanged: @escaping (StrokeWeight) -> Void,
        onColorChanged: @escaping (NSColor) -> Void,
        onDelete: @escaping () -> Void,
        onLongScreenshot: @escaping () -> Void,
        onScreenRecord: @escaping () -> Void,
        onOCR: @escaping () -> Void,
        onTranslate: @escaping () -> Void,
        onAskAI: @escaping () -> Void,
        onPin: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        self.onSelectTool = onSelectTool
        self.onStrokeWeightChanged = onStrokeWeightChanged
        self.onColorChanged = onColorChanged
        self.onDelete = onDelete
        self.onLongScreenshot = onLongScreenshot
        self.onScreenRecord = onScreenRecord
        self.onOCR = onOCR
        self.onTranslate = onTranslate
        self.onAskAI = onAskAI
        self.onPin = onPin
        self.onSave = onSave
        self.onCancel = onCancel
        self.onCopy = onCopy
    }
}

/// 1:1 极光靛紫纯反白效率工具栏（单行紧凑纯图标 + 悬停小 Tips 提示 + 二级粗细色板条）
struct CaptureToolbarView: View {
    @ObservedObject var state: CaptureToolbarState
    @ObservedObject var appState = AppState.shared

    var body: some View {
        let theme = appState.theme

        VStack(alignment: .trailing, spacing: 6) {
            // 1. 主工具栏（全反白单色线性图标 + 唯一极光靛紫聚焦点）
            HStack(spacing: 2) {
                // 左侧极简拖拽把手：按住可将整条工具栏自由拖到屏幕任意位置避让画面
                ToolbarDragHandle(
                    onDragBegan: { state.onDragBegan?() },
                    onDragMoved: { delta in state.onDragMoved?(delta) }
                )
                .frame(width: 14, height: 28)
                .help("按住拖动工具栏位置")

                // 标注工具组
                toolButton(.rect, icon: "rectangle", tip: "矩形 R")
                toolButton(.circle, icon: "circle", tip: "圆形 O")
                toolButton(.arrow, icon: "arrow.up.right", tip: "箭头 A")
                toolButton(.pen, icon: "pencil", tip: "画笔 P")
                toolButton(.mosaic, icon: "__MOSAIC_B__", tip: "马赛克 M")
                toolButton(.text, icon: "__TEXT_T__", tip: "文字 T")
                toolButton(.step, icon: "1.circle", tip: "序号笔 N")

                toolbarDivider

                // 单步删除（优先删除当前选中标注，无选中时逐个删掉最近一步）
                iconButton(
                    icon: "trash",
                    tip: state.hasSelectedAnnotation ? "删除选中 ⌫" : "删除上一步 ⌘Z",
                    disabled: state.annotationCount == 0,
                    action: state.onDelete
                )

                toolbarDivider

                // 扩展捕获：滚动长截图 / 区域录屏(MP4/GIF)
                iconButton(icon: "scroll", tip: "滚动长截图", action: state.onLongScreenshot)
                iconButton(icon: "video", tip: "区域录屏 / GIF", action: state.onScreenRecord)

                toolbarDivider

                // 离线文字识别 + AI 翻译 / 问 AI（必须先在设置中配置并检测通过，图标才会点亮）
                let aiReady = appState.isAIReady
                iconButton(icon: state.isRecognizingOCR ? "hourglass" : "text.viewfinder", tip: "提取文字 OCR", action: state.onOCR)
                ToolbarIconButton(
                    systemIcon: "translate",
                    tip: aiReady ? (state.isTranslateActive ? "关闭原位翻译" : "原位翻译") : "原位翻译（需在设置中配置并检测通过 API）",
                    isActive: state.isTranslateActive,
                    isDisabled: !aiReady,
                    showTipWhenDisabled: true,
                    onDisabledTap: {
                        state.showBottomTip("请先在「设置 → AI 助手」配置并检测 API 密钥")
                    },
                    theme: theme,
                    action: {
                        state.hideBottomTip()
                        state.onTranslate()
                    }
                )
                iconButton(
                    icon: "sparkles",
                    tip: aiReady ? "问 AI" : "问 AI（需在设置中配置并检测通过 API）",
                    disabled: !aiReady,
                    showTipWhenDisabled: true,
                    onDisabledTap: {
                        state.showBottomTip("请先在「设置 → AI 助手」配置并检测 API 密钥")
                    },
                    action: state.onAskAI
                )

                toolbarDivider

                // 终结输出区
                iconButton(icon: "pin", tip: "贴图", action: state.onPin)
                iconButton(icon: "square.and.arrow.down", tip: "保存 ⌘S", action: state.onSave)
                iconButton(icon: "xmark", tip: "取消 ESC", action: state.onCancel)

                // 唯一高对比主按钮：复制 ✓
                PrimaryToolbarButton(tip: "复制 ⏎", theme: theme, action: state.onCopy)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(DesignTokens.glassDarkBackground)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(DesignTokens.glassDarkBorder, lineWidth: 1))
            .cornerRadius(12)
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture { }

            // 2. 二级控制条（选中标注工具时展示粗细/色板条；否则若开启原位翻译，展示极简二级翻译条）
            if let tool = state.activeTool, tool != .select {
                HStack(spacing: 10) {
                    Text(toolTipDescription(tool))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white)

                    Rectangle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 1, height: 14)

                    // 粗细选择
                    HStack(spacing: 5) {
                        Text("粗细")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.56))
                        ForEach(StrokeWeight.allCases, id: \.rawValue) { weight in
                            let selected = state.strokeWeight == weight
                            Button {
                                state.strokeWeight = weight
                                state.onStrokeWeightChanged(weight)
                            } label: {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: dotDiameter(weight), height: dotDiameter(weight))
                                    .frame(width: 24, height: 24)
                                    .background(selected ? theme.primaryColor.opacity(0.65) : Color.clear)
                                    .cornerRadius(6)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if tool != .mosaic {
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 1, height: 14)

                        // 色板
                        HStack(spacing: 6) {
                            ForEach(0..<DesignTokens.annotationPalette.count, id: \.self) { idx in
                                let nsColor = DesignTokens.annotationPalette[idx]
                                let selected = state.activeColor == nsColor
                                Button {
                                    state.activeColor = nsColor
                                    state.onColorChanged(nsColor)
                                } label: {
                                    Circle()
                                        .fill(Color(nsColor: nsColor))
                                        .frame(width: 14, height: 14)
                                        .overlay(
                                            Circle()
                                                .stroke(Color.white, lineWidth: selected ? 2 : 0.6)
                                                .padding(selected ? -2 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(DesignTokens.glassDarkBackground)
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(DesignTokens.glassDarkBorder, lineWidth: 1))
                .cornerRadius(11)
                .contentShape(RoundedRectangle(cornerRadius: 11))
                .onTapGesture { }
            } else if state.isTranslateActive {
                inlineTranslateSecondaryBar(theme: theme)
            }
        }
        .padding(.top, 30) // 为顶部悬停 Tips 气泡留出展示空间
        .padding(.bottom, 42) // 为下方点击提示预留固定透明层，弹出时主工具栏绝对纹丝不动
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if let tipMessage = state.bottomTipMessage {
                Text(tipMessage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.94))
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.84))
                    .cornerRadius(8)
                    .padding(.trailing, 8)
                    .offset(y: state.hasSecondaryBar ? 116 : 74)
                    .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
    }

    /// 极简二级翻译控制条（语言切换原地展开 · 对比原文 · 复制译文）
    /// 采用原地胶囊展开替代系统 NSMenu，彻底避免在 .screenSaver 截图顶层窗中被原生菜单层级遮挡
    private func inlineTranslateSecondaryBar(theme: BrandTheme) -> some View {
        let canOperateResult = !state.isTranslating && state.totalTranslateFieldCount > 0

        return Group {
            if state.isShowingLanguagePicker {
                HStack(spacing: 5) {
                    Button {
                        state.isShowingLanguagePicker = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .help("返回翻译操作条")

                    ForEach(TranslationTargetLanguage.allCases) { lang in
                        let selected = state.translateLanguage == lang
                        Button {
                            state.isShowingLanguagePicker = false
                            if state.translateLanguage != lang {
                                state.translateLanguage = lang
                                state.onTranslateLanguageChanged?(lang)
                            }
                        } label: {
                            Text(shortLanguageLabel(lang))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundColor(selected ? theme.primaryForegroundColor : .white.opacity(0.88))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(selected ? theme.primaryColor : Color.white.opacity(0.08))
                                .cornerRadius(7)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        state.isShowingLanguagePicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(state.translateLanguage.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.white.opacity(0.68))
                        }
                        .foregroundColor(.white.opacity(0.94))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.10))
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 1, height: 14)

                    Button {
                        state.onToggleCompareOriginal?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: state.isComparingOriginal ? "eye.slash" : "eye")
                                .font(.system(size: 11, weight: .medium))
                            Text(state.isComparingOriginal ? "返回译文" : "对比原文")
                                .font(.system(size: 11.5, weight: state.isComparingOriginal ? .semibold : .medium))
                        }
                        .foregroundColor(
                            !canOperateResult ? .white.opacity(0.32)
                            : (state.isComparingOriginal ? theme.softTextColor : .white.opacity(0.88))
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(state.isComparingOriginal ? theme.softBackgroundColor : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(state.isComparingOriginal ? theme.primaryColor.opacity(0.55) : Color.clear, lineWidth: 1)
                        )
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canOperateResult)

                    Rectangle()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 1, height: 14)

                    Button {
                        state.onCopyTranslatedText?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                            Text(state.translateCopyButtonTitle)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(canOperateResult ? theme.primaryForegroundColor : .white.opacity(0.38))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(canOperateResult ? theme.primaryColor : Color.white.opacity(0.08))
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canOperateResult)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(DesignTokens.glassDarkBackground)
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(DesignTokens.glassDarkBorder, lineWidth: 1))
        .cornerRadius(11)
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .onTapGesture { }
    }

    private func shortLanguageLabel(_ lang: TranslationTargetLanguage) -> String {
        switch lang {
        case .auto: return "自动中英"
        case .zh:   return "中文"
        case .en:   return "英文"
        case .ja:   return "日文"
        case .ko:   return "韩文"
        }
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private func toolButton(_ tool: AnnotationTool, icon: String, tip: String) -> some View {
        let active = state.activeTool == tool
        return ToolbarIconButton(
            systemIcon: icon,
            tip: tip,
            isActive: active,
            isDisabled: false,
            theme: appState.theme
        ) {
            state.hideBottomTip()
            if state.activeTool == tool {
                state.activeTool = nil
                state.onSelectTool(nil)
            } else {
                state.activeTool = tool
                state.onSelectTool(tool)
            }
        }
    }

    private func iconButton(
        icon: String,
        tip: String,
        disabled: Bool = false,
        showTipWhenDisabled: Bool = false,
        onDisabledTap: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) -> some View {
        ToolbarIconButton(
            systemIcon: icon,
            tip: tip,
            isActive: false,
            isDisabled: disabled,
            showTipWhenDisabled: showTipWhenDisabled,
            onDisabledTap: onDisabledTap,
            theme: appState.theme,
            action: action
        )
    }

    private func dotDiameter(_ weight: StrokeWeight) -> CGFloat {
        switch weight {
        case .thin: return 5
        case .medium: return 8.5
        case .bold: return 12
        }
    }

    private func toolTipDescription(_ tool: AnnotationTool) -> String {
        switch tool {
        case .select:    return "选择"
        case .rect:      return "矩形"
        case .circle:    return "圆形"
        case .arrow:     return "箭头"
        case .pen:    return "画笔"
        case .mosaic: return "马赛克"
        case .text:      return "文字"
        case .step:      return "序号"
        }
    }
}

private struct ToolbarIconButton: View {
    let systemIcon: String
    let tip: String
    let isActive: Bool
    let isDisabled: Bool
    var showTipWhenDisabled: Bool = false
    var onDisabledTap: (() -> Void)? = nil
    let theme: BrandTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            if isDisabled {
                onDisabledTap?()
                return
            }
            action()
        } label: {
            Group {
                if systemIcon == "__TEXT_T__" {
                    Text("T")
                        .font(.system(size: 14.5, weight: .semibold, design: .serif))
                } else if systemIcon == "__MOSAIC_B__" {
                    MosaicCheckerIcon()
                } else {
                    Image(systemName: systemIcon)
                        .font(.system(size: 13.5, weight: .medium))
                }
            }
            .foregroundColor(
                isDisabled ? .white.opacity(0.28)
                : (isActive ? theme.primaryForegroundColor : .white.opacity(0.92))
            )
            .frame(width: 28, height: 28)
            .background(
                isActive
                ? theme.primaryColor
                : (isHovered && !isDisabled ? Color.white.opacity(0.14) : Color.clear)
            )
            .cornerRadius(7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .overlay(alignment: .top) {
            if isHovered && (!isDisabled || showTipWhenDisabled) {
                Text(tip)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.90))
                    .cornerRadius(6)
                    .offset(y: -30)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// B 款「外框棋盘格」马赛克矢量图标（1:1 对齐工具栏线性粗细与圆角）
private struct MosaicCheckerIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.6)
                .stroke(lineWidth: 1.35)
                .frame(width: 14, height: 14)

            // 内部 3x3 交错棋盘像素格
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Rectangle().frame(width: 3.4, height: 3.4)
                    Color.clear.frame(width: 3.4, height: 3.4)
                    Rectangle().frame(width: 3.4, height: 3.4)
                }
                HStack(spacing: 0) {
                    Color.clear.frame(width: 3.4, height: 3.4)
                    Rectangle().frame(width: 3.4, height: 3.4)
                    Color.clear.frame(width: 3.4, height: 3.4)
                }
                HStack(spacing: 0) {
                    Rectangle().frame(width: 3.4, height: 3.4)
                    Color.clear.frame(width: 3.4, height: 3.4)
                    Rectangle().frame(width: 3.4, height: 3.4)
                }
            }
        }
        .frame(width: 15, height: 15)
    }
}

/// 左侧极简 6 点拖拽把手（基于全局屏幕坐标增量驱动，120Hz 跟手零抖动，悬停显示抓手光标）
private struct ToolbarDragHandle: NSViewRepresentable {
    let onDragBegan: () -> Void
    let onDragMoved: (CGSize) -> Void

    func makeNSView(context: Context) -> DragHandleNSView {
        let v = DragHandleNSView()
        v.onDragBegan = onDragBegan
        v.onDragMoved = onDragMoved
        return v
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.onDragBegan = onDragBegan
        nsView.onDragMoved = onDragMoved
    }

    final class DragHandleNSView: NSView {
        var onDragBegan: (() -> Void)?
        var onDragMoved: ((CGSize) -> Void)?
        private var startScreenMouse: CGPoint = .zero
        private var isHovering = false
        private var isDragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach { removeTrackingArea($0) }
            addTrackingArea(NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            let dotColor = NSColor.white.withAlphaComponent((isHovering || isDragging) ? 0.72 : 0.34)
            dotColor.setFill()
            let dotSize: CGFloat = 2.4
            let cols: [CGFloat] = [bounds.midX - 2.6, bounds.midX + 2.6]
            let rows: [CGFloat] = [bounds.midY - 5.2, bounds.midY, bounds.midY + 5.2]
            for x in cols {
                for y in rows {
                    let r = NSRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize)
                    NSBezierPath(ovalIn: r).fill()
                }
            }
        }

        override func mouseEntered(with event: NSEvent) {
            isHovering = true
            NSCursor.openHand.set()
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovering = false
            if !isDragging {
                NSCursor.arrow.set()
            }
            needsDisplay = true
        }

        override func mouseDown(with event: NSEvent) {
            isDragging = true
            startScreenMouse = NSEvent.mouseLocation
            NSCursor.closedHand.set()
            onDragBegan?()
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDragging else { return }
            let now = NSEvent.mouseLocation
            onDragMoved?(CGSize(width: now.x - startScreenMouse.x, height: now.y - startScreenMouse.y))
        }

        override func mouseUp(with event: NSEvent) {
            isDragging = false
            if isHovering {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
            needsDisplay = true
        }
    }
}

private struct PrimaryToolbarButton: View {
    let tip: String
    let theme: BrandTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(theme.primaryForegroundColor)
                .frame(width: 34, height: 28)
                .background(isHovered ? theme.primaryHoverColor : theme.primaryColor)
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .padding(.leading, 3)
        .onHover { isHovered = $0 }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Text(tip)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.90))
                    .cornerRadius(6)
                    .offset(y: -30)
                    .allowsHitTesting(false)
            }
        }
    }
}
