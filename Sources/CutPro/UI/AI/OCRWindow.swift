import AppKit
import SwiftUI

/// OCR 文字提取结果窗响应式状态控制器
@MainActor
final class OCRSessionState: ObservableObject {
    let sourceImage: NSImage
    @Published var isLoading: Bool = true
    @Published var editableText: String = ""
    @Published var isMergedParagraph: Bool = false

    private var rawRecognizedText: String = ""
    private var activeTask: Task<Void, Never>?

    init(sourceImage: NSImage) {
        self.sourceImage = sourceImage
    }

    var characterCount: Int {
        editableText.filter { !$0.isWhitespace && !$0.isNewline }.count
    }

    func startRecognition() {
        activeTask?.cancel()
        isLoading = true
        isMergedParagraph = false

        activeTask = Task { @MainActor in
            let result = await OCRService.recognizeText(in: sourceImage)
            guard !Task.isCancelled else { return }
            self.rawRecognizedText = result.fullText
            self.editableText = result.fullText
            self.isLoading = false
        }
    }

    func toggleMergeLines() {
        guard !rawRecognizedText.isEmpty else { return }
        if isMergedParagraph {
            editableText = rawRecognizedText
            isMergedParagraph = false
        } else {
            // 智能合并换行：将单行软断行无缝拼回通顺段落（中英文交界自动补空格）
            let lines = editableText
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var merged = ""
            for line in lines {
                if merged.isEmpty {
                    merged = line
                } else {
                    let lastIsASCII = merged.last?.isASCII ?? false
                    let nextIsASCII = line.first?.isASCII ?? false
                    merged += (lastIsASCII && nextIsASCII) ? " \(line)" : line
                }
            }
            editableText = merged
            isMergedParagraph = true
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }
}

/// 独立可拖拽、可缩放、支持 ESC 关闭的 OCR 结果窗
final class OCRPanel: NSPanel {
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

/// OCR 文字提取窗口统一调度器
@MainActor
final class OCRWindowManager {
    static let shared = OCRWindowManager()
    private var panel: OCRPanel?
    private var currentState: OCRSessionState?

    private init() {}

    func show(for image: NSImage, nearAppKitFrame anchorFrame: CGRect? = nil) {
        close()

        let state = OCRSessionState(sourceImage: image)
        self.currentState = state

        let winSize = CGSize(width: 536, height: 380)
        let origin = preferredOrigin(for: winSize, near: anchorFrame)

        let p = OCRPanel(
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
        p.minSize = NSSize(width: 460, height: 280)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = OCRWindowView(
            state: state,
            onCopyAll: { [weak self] in self?.copyAllText() },
            onSwitchToTranslate: { [weak self] in self?.switchToTranslate(anchorFrame: anchorFrame) },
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

        state.startRecognition()
    }

    func close() {
        currentState?.cancel()
        currentState = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func copyAllText() {
        guard let text = currentState?.editableText.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        AppState.shared.showToast(tr("已复制全部文字到剪贴板", "Copied all text to clipboard"))
    }

    private func switchToTranslate(anchorFrame: CGRect?) {
        guard let image = currentState?.sourceImage else { return }
        let frame = panel?.frame ?? anchorFrame
        close()
        TranslateWindowManager.shared.show(for: image, nearAppKitFrame: frame)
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

/// 可预览、可划词复制、可编辑错字、可合并换行的 OCR 结果视图
private struct OCRWindowView: View {
    @ObservedObject var state: OCRSessionState
    @ObservedObject var appState = AppState.shared

    let onCopyAll: () -> Void
    let onSwitchToTranslate: () -> Void
    let onClose: () -> Void

    var body: some View {
        let theme = appState.theme

        VStack(spacing: 0) {
            // 顶部控制条
            HStack(spacing: 8) {
                Color.clear
                    .frame(width: 40, height: 28)
                    .overlay(
                        Image(nsImage: state.sourceImage)
                            .resizable()
                            .scaledToFill()
                            .allowsHitTesting(false)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18), lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 6))

                HStack(spacing: 6) {
                    Text(tr("提取文字", "Extract Text"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if !state.isLoading && state.characterCount > 0 {
                        Text(tr("\(state.characterCount) 字", "\(state.characterCount) chars"))
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.48))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Spacer(minLength: 4)

                if !state.isLoading && !state.editableText.isEmpty {
                    Button {
                        state.toggleMergeLines()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: state.isMergedParagraph ? "arrow.uturn.backward" : "text.alignleft")
                                .font(.system(size: 11))
                            Text(state.isMergedParagraph ? tr("恢复分行", "Restore Lines") : tr("合并换行", "Merge Lines"))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundColor(.white.opacity(0.86))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.09))
                        .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .help(state.isMergedParagraph ? tr("恢复原始分行", "Restore original line breaks") : tr("去除多余换行合并成完整段落", "Merge extra line breaks into paragraphs"))

                    let aiReady = appState.isAIReady
                    Button {
                        guard aiReady else { return }
                        onSwitchToTranslate()
                    } label: {
                        Image(systemName: "translate")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(aiReady ? .white.opacity(0.88) : .white.opacity(0.28))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(aiReady ? 0.09 : 0.04))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .help(aiReady ? tr("转为截图翻译", "Translate screenshot") : tr("需在设置中配置并检测通过 API 后方可使用翻译", "Configure & verify API Key in Settings to translate"))

                    Button(action: onCopyAll) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                            Text(tr("复制全文", "Copy All"))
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
                }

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

            // 内容区（支持直接划词挑字或编辑错别字）
            Group {
                if state.isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text(tr("正在离线识别文字…", "Recognizing text offline…"))
                            .font(.system(size: 12.5))
                            .foregroundColor(.white.opacity(0.66))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.editableText.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 24))
                            .foregroundColor(.white.opacity(0.35))
                        Text(tr("未在截图中识别到文字", "No text detected in screenshot"))
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.60))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TextEditor(text: $state.editableText)
                        .font(.system(size: 13.5))
                        .lineSpacing(5)
                        .foregroundColor(.white.opacity(0.94))
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(10)
                        .padding(12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 460, minHeight: 280)
        .background(DesignTokens.readingPanelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.50), radius: 24, y: 8)
        .preferredColorScheme(.dark)
    }
}
