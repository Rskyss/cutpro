import AppKit
import SwiftUI

/// 截图问 AI 快捷指令预设
private struct AIQuickPrompt: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let prompt: String

    static var presets: [AIQuickPrompt] {
        [
            AIQuickPrompt(
                icon: "list.bullet.rectangle",
                title: tr("总结要点", "Summarize"),
                prompt: tr("请简明扼要地总结这张截图的核心要点。", "Summarize the key points of this screenshot clearly and concisely.")
            ),
            AIQuickPrompt(
                icon: "lightbulb",
                title: tr("解释内容", "Explain"),
                prompt: tr("请清晰通俗地解释这张截图里的核心信息或问题。", "Explain what is shown in this screenshot in clear, simple terms.")
            ),
            AIQuickPrompt(
                icon: "checklist",
                title: tr("提取待办", "Action Items"),
                prompt: tr("请从这张截图中提取出可执行的待办事项或行动建议。", "Extract actionable to-dos or next steps from this screenshot.")
            ),
            AIQuickPrompt(
                icon: "character.bubble",
                title: tr("翻译润色", "Translate"),
                prompt: tr("请将截图中的主要文字准确翻译并润色为自然流畅的简体中文。", "Translate the main text in this screenshot into natural, polished English.")
            )
        ]
    }
}

/// 截图问 AI 会话状态管理器
@MainActor
final class AskAISessionState: ObservableObject {
    let sourceImage: NSImage
    @Published var messages: [AIChatMessage] = []
    @Published var inputText: String = ""
    @Published var isGenerating: Bool = false

    private var activeTask: Task<Void, Never>?

    init(sourceImage: NSImage) {
        self.sourceImage = sourceImage
    }

    func sendPrompt(_ rawPrompt: String) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }

        inputText = ""
        messages.append(AIChatMessage(role: .user, content: trimmed))
        let assistantID = UUID()
        messages.append(AIChatMessage(id: assistantID, role: .assistant, content: "", isStreaming: true))
        isGenerating = true

        let snapshotHistory = messages.filter { $0.id != assistantID }
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await AIService.streamVisionChat(image: self.sourceImage, history: snapshotHistory) { [weak self] delta in
                    guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                    self.messages[idx].content += delta
                }
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].isStreaming = false
                }
            } catch is CancellationError {
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].isStreaming = false
                    if self.messages[idx].content.isEmpty {
                        self.messages.remove(at: idx)
                    }
                }
            } catch {
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].isStreaming = false
                    self.messages[idx].content = tr("请求失败：\(error.localizedDescription)", "Request failed: \(error.localizedDescription)")
                }
            }
            self.isGenerating = false
            self.activeTask = nil
        }
    }

    func stopGeneration() {
        activeTask?.cancel()
        activeTask = nil
        isGenerating = false
    }

    func clearConversation() {
        stopGeneration()
        messages.removeAll()
    }
}

/// 独立可拖拽、可缩放、支持 ESC 关闭的 AI 视觉助手窗口
final class AskAIPanel: NSPanel {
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

/// 截图问 AI 窗口统一调度器
@MainActor
final class AskAIWindowManager {
    static let shared = AskAIWindowManager()
    private var panel: AskAIPanel?
    private var currentState: AskAISessionState?

    private init() {}

    func show(for image: NSImage, nearAppKitFrame anchorFrame: CGRect? = nil) {
        close()

        let state = AskAISessionState(sourceImage: image)
        self.currentState = state

        let winSize = CGSize(width: 480, height: 520)
        let origin = preferredOrigin(for: winSize, near: anchorFrame)

        let p = AskAIPanel(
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
        p.minSize = NSSize(width: 400, height: 380)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = AskAIWindowView(
            state: state,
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
    }

    func close() {
        currentState?.stopGeneration()
        currentState = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func preferredOrigin(for size: CGSize, near anchor: CGRect?) -> CGPoint {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else {
            return CGPoint(x: 260, y: 180)
        }
        if let anchor {
            // 优先贴在原图右侧不遮挡截图本身，空间不足则居中展示
            var x = anchor.maxX + 16
            if x + size.width > frame.maxX - 12 {
                x = anchor.minX - size.width - 16
            }
            if x < frame.minX + 12 {
                x = frame.midX - size.width / 2
            }
            var y = anchor.maxY - size.height
            y = max(frame.minY + 16, min(y, frame.maxY - size.height - 16))
            return CGPoint(x: x, y: y)
        }
        return CGPoint(
            x: frame.midX - size.width / 2,
            y: frame.midY - size.height / 2
        )
    }
}

/// 截图问 AI 对话界面
private struct AskAIWindowView: View {
    @ObservedObject var state: AskAISessionState
    @ObservedObject var appState = AppState.shared
    @FocusState private var isInputFocused: Bool

    let onClose: () -> Void

    var body: some View {
        let theme = appState.theme

        VStack(spacing: 0) {
            // 顶部栏：截图缩略图 + 标题 + 清空/关闭
            HStack(spacing: 10) {
                Color.clear
                    .frame(width: 44, height: 30)
                    .overlay(
                        Image(nsImage: state.sourceImage)
                            .resizable()
                            .scaledToFill()
                            .allowsHitTesting(false)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18), lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 6))

                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(theme.primaryColor)
                    Text(tr("问 AI", "Ask AI"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                }

                Spacer()

                if !state.messages.isEmpty {
                    Button {
                        state.clearConversation()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.66))
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .help(tr("清空对话", "Clear chat"))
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

            // 快捷指令胶囊行
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AIQuickPrompt.presets) { item in
                        Button {
                            state.sendPrompt(item.prompt)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 11))
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundColor(.white.opacity(0.88))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.10), lineWidth: 0.8))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        .disabled(state.isGenerating)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }

            Divider().overlay(Color.white.opacity(0.08))

            // 消息流（空状态时展示大预览图，发起对话后切换为流式对话气泡）
            ScrollViewReader { proxy in
                ScrollView {
                    if state.messages.isEmpty {
                        VStack(spacing: 12) {
                            Image(nsImage: state.sourceImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 230)
                                .cornerRadius(9)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.14), lineWidth: 1))
                            Text(tr("点击上方快捷指令，或在下方直接针对截图提问", "Pick a quick action above or ask anything about this screenshot"))
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.50))
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(state.messages) { msg in
                                messageRow(msg, theme: theme)
                                    .id(msg.id)
                            }
                        }
                        .padding(14)
                    }
                }
                .onChange(of: state.messages.last?.content) { _, _ in
                    if let lastID = state.messages.last?.id {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Color.white.opacity(0.10))

            // 底部输入框（强制暗色外观 + 清晰占位提示）
            HStack(spacing: 8) {
                TextField("", text: $state.inputText, prompt: Text(tr("针对截图提问…", "Ask about this screenshot…")).foregroundColor(.white.opacity(0.45)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                    .focused($isInputFocused)
                    .onSubmit {
                        state.sendPrompt(state.inputText)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .background(Color.white.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.10), lineWidth: 0.8))
                    .cornerRadius(9)

                Button {
                    if state.isGenerating {
                        state.stopGeneration()
                    } else {
                        state.sendPrompt(state.inputText)
                    }
                } label: {
                    Image(systemName: state.isGenerating ? "stop.fill" : "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(theme.primaryForegroundColor)
                        .frame(width: 32, height: 32)
                        .background(
                            (state.isGenerating || !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            ? theme.primaryColor
                            : theme.primaryColor.opacity(0.38)
                        )
                        .cornerRadius(9)
                }
                .buttonStyle(.plain)
                .disabled(!state.isGenerating && state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
        }
        .frame(minWidth: 400, minHeight: 380)
        .background(DesignTokens.readingPanelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.50), radius: 24, y: 8)
        .preferredColorScheme(.dark)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isInputFocused = true
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: AIChatMessage, theme: BrandTheme) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(msg.content)
                    .font(.system(size: 13))
                    .foregroundColor(theme.primaryForegroundColor)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.primaryColor)
                    .cornerRadius(11)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if msg.content.isEmpty && msg.isStreaming {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text(tr("正在看图分析…", "Analyzing screenshot…"))
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.60))
                    }
                    .padding(11)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(11)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        MarkdownContentView(markdown: msg.content, accentColor: theme.primaryColor)

                        if !msg.isStreaming {
                            HStack {
                                Spacer()
                                Button {
                                    let clean = MarkdownTextCleaner.toCleanPlainText(msg.content)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(clean, forType: .string)
                                    AppState.shared.showToast(tr("已复制干净纯文本", "Copied clean text"))
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 10.5))
                                        Text(tr("复制", "Copy"))
                                            .font(.system(size: 11))
                                    }
                                    .foregroundColor(.white.opacity(0.68))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.white.opacity(0.07))
                                    .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(DesignTokens.readingCardSurface)
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.08), lineWidth: 0.8))
                    .cornerRadius(11)
                }
            }
        }
    }
}
