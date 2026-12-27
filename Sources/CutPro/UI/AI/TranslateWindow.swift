import AppKit
import SwiftUI

/// 双模式翻译展示形态
enum TranslateDisplayMode: String, CaseIterable, Identifiable {
    case compare = "compare"
    case overlay = "overlay"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compare: return tr("对照", "Compare")
        case .overlay: return tr("原图覆盖", "Overlay")
        }
    }
}

/// 单条原文-译文块对照数据
struct TranslatedBlockPair: Identifiable {
    let id = UUID()
    let sourceText: String
    let translatedText: String
    /// 左上角归一化区域（若有 OCR 位置则支持精准原图覆盖）
    let normalizedTopLeftRect: CGRect?
}

/// 翻译弹窗响应式状态控制器
@MainActor
final class TranslateSessionState: ObservableObject {
    let sourceImage: NSImage
    @Published var mode: TranslateDisplayMode = .compare
    @Published var targetLanguage: TranslationTargetLanguage
    @Published var isLoading: Bool = true
    @Published var errorMessage: String?
    @Published var pairs: [TranslatedBlockPair] = []
    @Published var overlayImage: NSImage?

    private var cachedOCRBlocks: [OCRTextBlock]?
    private var activeTask: Task<Void, Never>?

    init(sourceImage: NSImage) {
        self.sourceImage = sourceImage
        self.targetLanguage = AppState.shared.translationTargetLanguage
    }

    var fullTranslatedText: String {
        pairs.map(\.translatedText).joined(separator: "\n")
    }

    var fullSourceText: String {
        pairs.map(\.sourceText).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var canRenderOverlay: Bool {
        overlayImage != nil
    }

    func startTranslation() {
        activeTask?.cancel()
        isLoading = true
        errorMessage = nil

        let lang = targetLanguage
        activeTask = Task { @MainActor in
            do {
                // 1. 优先用 Mac 原生离线 OCR 提取精准文字与坐标（首次识别后缓存，切语言时零等待）
                let ocrBlocks: [OCRTextBlock]
                if let cached = cachedOCRBlocks {
                    ocrBlocks = cached
                } else {
                    let ocrResult = await OCRService.recognizeText(in: sourceImage)
                    cachedOCRBlocks = ocrResult.blocks
                    ocrBlocks = ocrResult.blocks
                }

                try Task.checkCancellation()

                if !ocrBlocks.isEmpty {
                    let sourceTexts = ocrBlocks.map(\.text)
                    let translated = try await AIService.translateBlocks(texts: sourceTexts, targetLanguage: lang)
                    try Task.checkCancellation()

                    var newPairs: [TranslatedBlockPair] = []
                    for (idx, block) in ocrBlocks.enumerated() {
                        let dst = idx < translated.count ? translated[idx] : block.text
                        newPairs.append(TranslatedBlockPair(
                            sourceText: block.text,
                            translatedText: dst,
                            normalizedTopLeftRect: block.normalizedTopLeftRect
                        ))
                    }
                    self.pairs = newPairs
                    self.overlayImage = TranslationOverlayRenderer.render(sourceImage: sourceImage, pairs: newPairs)
                    self.isLoading = false
                } else {
                    // 2. 兜底：艺术字/低清晰度图片直接走视觉看图翻译
                    let direct = try await AIService.translateImageDirectly(image: sourceImage, targetLanguage: lang)
                    try Task.checkCancellation()

                    self.pairs = [
                        TranslatedBlockPair(
                            sourceText: direct.sourceText,
                            translatedText: direct.translatedText,
                            normalizedTopLeftRect: nil
                        )
                    ]
                    self.overlayImage = nil
                    self.mode = .compare
                    self.isLoading = false
                }
            } catch is CancellationError {
                return
            } catch {
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }
}

/// 原图覆盖翻译高精度合成渲染器（自动采样文字块边缘背景色，自然抹平原文并回填译文）
enum TranslationOverlayRenderer {
    static func render(sourceImage: NSImage, pairs: [TranslatedBlockPair]) -> NSImage? {
        guard let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let bitmapForSampling = NSBitmapImageRep(cgImage: cgImage)
        let imgSize = sourceImage.size
        guard imgSize.width > 10, imgSize.height > 10 else { return nil }

        let scale = max(1.0, CGFloat(cgImage.width) / max(imgSize.width, 1))
        let pixelW = max(1, Int((imgSize.width * scale).rounded()))
        let pixelH = max(1, Int((imgSize.height * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = imgSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        sourceImage.draw(in: CGRect(origin: .zero, size: imgSize))

        for pair in pairs {
            guard let norm = pair.normalizedTopLeftRect else { continue }
            // 左上角归一化坐标转为 AppKit 左下角坐标
            let rect = CGRect(
                x: norm.origin.x * imgSize.width,
                y: (1.0 - norm.origin.y - norm.height) * imgSize.height,
                width: norm.width * imgSize.width,
                height: norm.height * imgSize.height
            ).insetBy(dx: -3, dy: -2)
            let clampedRect = rect.intersection(CGRect(origin: .zero, size: imgSize))
            guard clampedRect.width >= 10, clampedRect.height >= 10 else { continue }

            // 采样文字块四角边缘像素，得到最自然的底色填充
            let bgColor = sampleBackgroundColor(in: clampedRect, imageSize: imgSize, bitmap: bitmapForSampling)
            bgColor.withAlphaComponent(0.96).setFill()
            NSBezierPath(roundedRect: clampedRect, xRadius: 3, yRadius: 3).fill()

            // 根据底色明度自动匹配高对比文字颜色
            let textColor = contrastingTextColor(for: bgColor)
            drawFittedText(pair.translatedText, in: clampedRect.insetBy(dx: 3, dy: 1), color: textColor)
        }

        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: imgSize)
        result.addRepresentation(rep)
        return result
    }

    private static func sampleBackgroundColor(in rect: CGRect, imageSize: CGSize, bitmap: NSBitmapImageRep) -> NSColor {
        let sx = CGFloat(bitmap.pixelsWide) / max(imageSize.width, 1)
        let sy = CGFloat(bitmap.pixelsHigh) / max(imageSize.height, 1)

        // 取矩形外缘 8 个采样点平均色（避开文字中心笔画）
        let pts: [CGPoint] = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.midY)
        ]

        var rSum: CGFloat = 0
        var gSum: CGFloat = 0
        var bSum: CGFloat = 0
        var count: CGFloat = 0

        for p in pts {
            let px = max(0, min(bitmap.pixelsWide - 1, Int((p.x * sx).rounded())))
            let py = max(0, min(bitmap.pixelsHigh - 1, Int(((imageSize.height - p.y) * sy).rounded())))
            if let c = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                rSum += c.redComponent
                gSum += c.greenComponent
                bSum += c.blueComponent
                count += 1
            }
        }
        guard count > 0 else { return .white }
        return NSColor(srgbRed: rSum / count, green: gSum / count, blue: bSum / count, alpha: 1.0)
    }

    private static func contrastingTextColor(for bg: NSColor) -> NSColor {
        let srgb = bg.usingColorSpace(.sRGB) ?? bg
        let lum = 0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent
        return lum > 0.55 ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1) : .white
    }

    private static func drawFittedText(_ text: String, in rect: CGRect, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = .left

        // 从贴合区域高度的最大字号开始向下自适应，确保译文完整容纳不裁切
        var fontSize = min(max(rect.height * 0.72, 10), 28)
        let nsText = text as NSString
        while fontSize > 8.5 {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
            let measured = nsText.boundingRect(
                with: NSSize(width: rect.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            if measured.height <= rect.height + 2 && measured.width <= rect.width + 2 {
                let yOffset = max(0, (rect.height - measured.height) / 2)
                let drawRect = CGRect(x: rect.minX, y: rect.minY + yOffset, width: rect.width, height: measured.height + 2)
                nsText.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
                return
            }
            fontSize -= 1.0
        }

        let fallbackAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        nsText.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: fallbackAttrs)
    }
}

/// 独立可拖拽、支持 ESC 关闭的双模式翻译窗口
final class TranslatePanel: NSPanel {
    var onClosePanel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClosePanel?()
            return
        }
        super.keyDown(with: event)
    }
}

/// 截图翻译窗口统一调度器
@MainActor
final class TranslateWindowManager {
    static let shared = TranslateWindowManager()
    private var panel: TranslatePanel?
    private var currentState: TranslateSessionState?

    private init() {}

    func show(for image: NSImage, nearAppKitFrame anchorFrame: CGRect? = nil) {
        close()

        let state = TranslateSessionState(sourceImage: image)
        self.currentState = state

        let winSize = CGSize(width: 580, height: 420)
        let origin = preferredOrigin(for: winSize, near: anchorFrame)

        let p = TranslatePanel(
            contentRect: NSRect(origin: origin, size: winSize),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.appearance = NSAppearance(named: .darkAqua)
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.hasShadow = true
        p.isMovableByWindowBackground = false
        p.minSize = NSSize(width: 530, height: 320)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = TranslateWindowView(
            state: state,
            onCopy: { [weak self] in self?.copyCurrentResult() },
            onPinOverlay: { [weak self] in self?.pinOverlayResult() },
            onClose: { [weak self] in self?.close() }
        )
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentView = host
        p.onClosePanel = { [weak self] in self?.close() }

        self.panel = p
        SettingsWindowManager.shared.sendToBackIfVisible()
        p.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        SettingsWindowManager.shared.sendToBackIfVisible()
        state.startTranslation()
    }

    func close() {
        currentState?.cancel()
        currentState = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func copyCurrentResult() {
        guard let state = currentState else { return }
        if state.mode == .overlay, let img = state.overlayImage {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([img])
            AppState.shared.showToast(tr("已复制译后图片到剪贴板", "Copied translated image"))
        } else {
            let txt = state.fullTranslatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !txt.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(txt, forType: .string)
            AppState.shared.showToast(tr("已复制译文到剪贴板", "Copied translation"))
        }
    }

    private func pinOverlayResult() {
        guard let state = currentState, let img = state.overlayImage else { return }
        close()
        PinWindowManager.shared.pinImage(img)
    }

    private func preferredOrigin(for size: CGSize, near anchor: CGRect?) -> CGPoint {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else {
            return CGPoint(x: 240, y: 200)
        }
        if let anchor {
            var x = anchor.midX - size.width / 2
            var y = anchor.midY - size.height / 2
            x = max(frame.minX + 16, min(x, frame.maxX - size.width - 16))
            y = max(frame.minY + 16, min(y, frame.maxY - size.height - 16))
            return CGPoint(x: x, y: y)
        }
        return CGPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2
        )
    }
}

/// 双模式翻译主界面（对照 / 原图覆盖）
private struct TranslateWindowView: View {
    @ObservedObject var state: TranslateSessionState
    @ObservedObject var appState = AppState.shared

    let onCopy: () -> Void
    let onPinOverlay: () -> Void
    let onClose: () -> Void

    var body: some View {
        let theme = appState.theme

        VStack(spacing: 0) {
            // 顶部控制条（模式切换 + 目标语言 + 输出按钮）
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(TranslateDisplayMode.allCases) { mode in
                        let selected = state.mode == mode
                        let disabled = (mode == .overlay && !state.canRenderOverlay && !state.isLoading)
                        Button {
                            if !disabled {
                                state.mode = mode
                            }
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(
                                    disabled ? .white.opacity(0.30)
                                    : (selected ? theme.primaryForegroundColor : .white.opacity(0.76))
                                )
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? theme.primaryColor : Color.clear)
                                .cornerRadius(7)
                        }
                        .buttonStyle(.plain)
                        .disabled(disabled)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .cornerRadius(9)

                Menu {
                    ForEach(TranslationTargetLanguage.allCases) { lang in
                        Button {
                            if state.targetLanguage != lang {
                                state.targetLanguage = lang
                                state.startTranslation()
                            }
                        } label: {
                            HStack {
                                Text(lang.displayName)
                                if state.targetLanguage == lang {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(state.targetLanguage.displayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 4)

                if state.mode == .overlay && state.canRenderOverlay {
                    Button(action: onPinOverlay) {
                        Image(systemName: "pin")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.09))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .help(tr("将译后图片贴到桌面", "Pin translated image"))
                }

                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(state.mode == .overlay ? tr("复制译图", "Copy Image") : tr("复制译文", "Copy Translation"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(theme.primaryForegroundColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.primaryColor)
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .disabled(state.isLoading || state.pairs.isEmpty)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.70))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help(tr("关闭 ESC", "Close ESC"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().overlay(Color.white.opacity(0.10))

            // 内容主体区
            Group {
                if state.isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text(tr("正在翻译…", "Translating…"))
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.68))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = state.errorMessage {
                    VStack(spacing: 10) {
                        Text(err)
                            .font(.system(size: 12.5))
                            .foregroundColor(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button(tr("重试", "Retry")) {
                            state.startTranslation()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.primaryColor)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.mode == .overlay, let img = state.overlayImage {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 530)
                            .cornerRadius(8)
                            .padding(14)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    compareContentView
                }
            }
        }
        .frame(minWidth: 530, minHeight: 320)
        .background(DesignTokens.readingPanelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.50), radius: 24, y: 8)
        .preferredColorScheme(.dark)
    }

    private var compareContentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !state.fullSourceText.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(tr("原文", "Original"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.48))
                        Text(state.fullSourceText)
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.72))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(9)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("译文", "Translation"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.48))
                    Text(state.fullTranslatedText)
                        .font(.system(size: 13.5))
                        .foregroundColor(.white.opacity(0.95))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.white.opacity(0.09))
                        .cornerRadius(9)
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
