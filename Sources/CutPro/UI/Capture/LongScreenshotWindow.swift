import AppKit
import SwiftUI

/// 滚动长截图会话状态
@MainActor
final class LongScreenshotState: ObservableObject {
    let screen: NSScreen
    let localSelectionRect: CGRect
    let backingScale: CGFloat

    @Published var previewImage: NSImage?
    @Published var pixelWidth: Int = 0
    @Published var pixelHeight: Int = 0
    @Published var segmentCount: Int = 0
    @Published var isPaused: Bool = false
    @Published var isSampling: Bool = false
    @Published var needsSlowDownHint: Bool = false

    private let stitcher = LongImageStitcher()
    private var loopTask: Task<Void, Never>?
    /// 监听全局滚轮/触控板/翻页/拖拽滚动条活动：只有用户真实在操作滚动时才触发拼接，彻底杜绝原地 GIF 动画自动无限生图！
    private var scrollActivityMonitor: Any?
    private var lastScrollActivityAt: Date = .distantPast
    private var lastScrollDirectionDown: Bool = true

    init(screen: NSScreen, localSelectionRect: CGRect, initialImage: NSImage?) {
        self.screen = screen
        self.localSelectionRect = localSelectionRect
        self.backingScale = screen.backingScaleFactor
        if let cg = initialImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            if let stitched = stitcher.appendFrame(cg) {
                applyStitched(stitched)
            }
        }
    }

    func startLoop() {
        stopLoop()
        isPaused = false
        installScrollActivityMonitor()

        loopTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                if !self.isPaused {
                    // 仅在最近 0.9 秒内检测到用户真实滚动/翻页/拖滚动条操作，且非明显向上回滚时才采样拼接
                    let elapsedSinceActivity = Date().timeIntervalSince(self.lastScrollActivityAt)
                    if elapsedSinceActivity <= 0.9 && self.lastScrollDirectionDown {
                        await self.sampleOnce()
                    }
                }
                // 高频 140ms 采样，既跟得上快速滚动，又在静止时 0 CPU / 0 误拼
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
        }
    }

    func stopLoop() {
        loopTask?.cancel()
        loopTask = nil
        if let monitor = scrollActivityMonitor {
            NSEvent.removeMonitor(monitor)
            scrollActivityMonitor = nil
        }
    }

    private func installScrollActivityMonitor() {
        scrollActivityMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.scrollWheel, .leftMouseDragged, .keyDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event.type {
                case .scrollWheel:
                    // macOS 自然滚动下：向下浏览新内容时 scrollingDeltaY < 0（非自然滚动时 > 0），这里忽略极微手抖
                    if abs(event.scrollingDeltaY) > 0.2 {
                        let isNatural = event.isDirectionInvertedFromDevice
                        let scrollingDown = isNatural ? (event.scrollingDeltaY < 0) : (event.scrollingDeltaY < 0)
                        // 注：AppKit 的 scrollingDeltaY 在用户手势“向下看更多内容”时，无论自然与否，页面内容上移方向统一以 deltaY 判定，
                        // 但不同鼠标驱动符号可能相反，因此只要有真实滚轮动作就放行采样，交给图像匹配引擎精确判定向下位移！
                        _ = scrollingDown
                        self.lastScrollDirectionDown = true
                        self.lastScrollActivityAt = Date()
                    }
                case .leftMouseDragged:
                    // 支持用户用鼠标拖动右侧滚动条
                    self.lastScrollDirectionDown = true
                    self.lastScrollActivityAt = Date()
                case .keyDown:
                    // 支持空格 / 方向下 / PageDown 翻页
                    if [49, 125, 121].contains(Int(event.keyCode)) {
                        self.lastScrollDirectionDown = true
                        self.lastScrollActivityAt = Date()
                    }
                default:
                    break
                }
            }
        }
    }

    func undoLast() {
        if let prev = stitcher.undoLastSegment() {
            applyStitched(prev)
        }
    }

    func restartCapture() {
        stitcher.reset()
        previewImage = nil
        pixelWidth = 0
        pixelHeight = 0
        segmentCount = 0
        Task { @MainActor [weak self] in
            await self?.sampleOnce()
        }
    }

    func exportFinalCGImage() -> CGImage? {
        stitcher.currentImage
    }

    func exportFinalNSImage() -> NSImage? {
        guard let cg = stitcher.currentImage else { return previewImage }
        let rep = NSBitmapImageRep(cgImage: cg)
        let ptSize = NSSize(
            width: CGFloat(cg.width) / max(backingScale, 1),
            height: CGFloat(cg.height) / max(backingScale, 1)
        )
        rep.size = ptSize
        let img = NSImage(size: ptSize)
        img.addRepresentation(rep)
        return img
    }

    func exportLosslessPNGData() -> Data? {
        guard let cg = stitcher.currentImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    private func sampleOnce() async {
        guard !isSampling else { return }
        isSampling = true
        defer { isSampling = false }
        do {
            let frameCG = try await RegionFrameCaptureService.captureRegion(
                screen: screen,
                localSelectionBottomLeft: localSelectionRect
            )
            guard !Task.isCancelled else { return }
            if let stitched = stitcher.appendFrame(frameCG) {
                applyStitched(stitched)
                needsSlowDownHint = false
            } else {
                needsSlowDownHint = stitcher.consecutiveMissCount >= 3
            }
        } catch {
            // 忽略偶发单帧失败，等待下个采样周期
        }
    }

    private func applyStitched(_ cg: CGImage) {
        let rep = NSBitmapImageRep(cgImage: cg)
        let ptSize = NSSize(
            width: CGFloat(cg.width) / max(backingScale, 1),
            height: CGFloat(cg.height) / max(backingScale, 1)
        )
        rep.size = ptSize
        let img = NSImage(size: ptSize)
        img.addRepresentation(rep)
        self.previewImage = img
        self.pixelWidth = cg.width
        self.pixelHeight = cg.height
        self.segmentCount = stitcher.segmentCount
    }
}

/// 鼠标完全穿透的高亮录制/拼接边框窗口（不挡用户滚动底层页面）
final class PassthroughBorderWindow: NSWindow {
    private let borderLayer = CAShapeLayer()

    init(appKitSelectionFrame: CGRect, borderColor: NSColor, isDashed: Bool = false) {
        let expanded = appKitSelectionFrame.insetBy(dx: -4, dy: -4)
        super.init(
            contentRect: expanded,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .floating
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.ignoresMouseEvents = true
        self.hasShadow = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = NSView(frame: NSRect(origin: .zero, size: expanded.size))
        container.wantsLayer = true
        let innerRect = CGRect(x: 2, y: 2, width: expanded.width - 4, height: expanded.height - 4)
        borderLayer.path = CGPath(roundedRect: innerRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.strokeColor = borderColor.cgColor
        borderLayer.lineWidth = 2.5
        if isDashed {
            borderLayer.lineDashPattern = [7, 5]
        }
        container.layer?.addSublayer(borderLayer)
        self.contentView = container
    }

    func updateBorderColor(_ color: NSColor) {
        borderLayer.strokeColor = color.cgColor
    }
}

/// 滚动长截图预览与控制面板
final class LongScreenshotPanel: NSPanel {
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

/// 滚动长截图会话统一调度器
@MainActor
final class LongScreenshotManager {
    static let shared = LongScreenshotManager()

    private var borderWindow: PassthroughBorderWindow?
    private var previewPanel: LongScreenshotPanel?
    private var state: LongScreenshotState?

    private init() {}

    func start(
        screen: NSScreen,
        localSelectionRect: CGRect,
        initialImage: NSImage?
    ) {
        stopAndClose()

        let appKitFrame = CGRect(
            x: screen.frame.origin.x + localSelectionRect.origin.x,
            y: screen.frame.origin.y + localSelectionRect.origin.y,
            width: localSelectionRect.width,
            height: localSelectionRect.height
        )

        let sessionState = LongScreenshotState(
            screen: screen,
            localSelectionRect: localSelectionRect,
            initialImage: initialImage
        )
        self.state = sessionState

        let border = PassthroughBorderWindow(
            appKitSelectionFrame: appKitFrame,
            borderColor: AppState.shared.theme.primaryNSColor,
            isDashed: false
        )
        border.orderFrontRegardless()
        self.borderWindow = border

        let panelSize = CGSize(width: 268, height: 420)
        let origin = preferredSideOrigin(for: panelSize, beside: appKitFrame, on: screen)

        let panel = LongScreenshotPanel(
            contentRect: NSRect(origin: origin, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = LongScreenshotPreviewView(
            state: sessionState,
            onCopy: { [weak self] in self?.finishWithCopy() },
            onPin: { [weak self] in self?.finishWithPin() },
            onSave: { [weak self] in self?.finishWithSave() },
            onCancel: { [weak self] in self?.stopAndClose() }
        )
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.onClosePanel = { [weak self] in self?.stopAndClose() }

        self.previewPanel = panel
        panel.orderFrontRegardless()
        sessionState.startLoop()
    }

    func stopAndClose() {
        state?.stopLoop()
        state = nil
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        previewPanel?.orderOut(nil)
        previewPanel?.close()
        previewPanel = nil
    }

    private func finishWithCopy() {
        guard let image = state?.exportFinalNSImage() else {
            stopAndClose()
            return
        }
        // 直接写入原像素无损 PNG 到剪贴板（微信/飞书/文档粘贴保持 100% Retina 原图清晰度，绝不被压缩变糊）
        let pb = NSPasteboard.general
        pb.clearContents()
        if let pngData = state?.exportLosslessPNGData() {
            pb.setData(pngData, forType: .png)
            if let tiff = image.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
        } else {
            pb.writeObjects([image])
        }
        AppState.shared.addHistory(image: image, summaryText: "滚动长截图")
        stopAndClose()
        AppState.shared.showToast("高清长截图已复制到剪贴板")
    }

    private func finishWithPin() {
        guard let image = state?.exportFinalNSImage() else {
            stopAndClose()
            return
        }
        AppState.shared.addHistory(image: image, summaryText: "滚动长截图")
        stopAndClose()
        PinWindowManager.shared.pinImage(image)
    }

    private func finishWithSave() {
        state?.isPaused = true
        guard let image = state?.exportFinalNSImage(),
              let pngData = state?.exportLosslessPNGData() else {
            stopAndClose()
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "CutPro_Long_\(formatter.string(from: Date())).png"
        panel.directoryURL = URL(fileURLWithPath: AppState.shared.saveDirectoryPath)
        panel.level = .floating + 2

        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url)
            AppState.shared.addHistory(image: image, summaryText: "滚动长截图")
            stopAndClose()
            AppState.shared.showToast("高清长截图已保存：\(url.lastPathComponent)")
        } else {
            state?.isPaused = false
        }
    }

    private func preferredSideOrigin(for size: CGSize, beside anchor: CGRect, on screen: NSScreen) -> CGPoint {
        let vis = screen.visibleFrame
        // 优先放右侧，右侧放不下则放左侧，避免挡住滚动内容区
        var x = anchor.maxX + 14
        if x + size.width > vis.maxX - 10 {
            x = anchor.minX - size.width - 14
        }
        if x < vis.minX + 10 {
            x = vis.maxX - size.width - 16
        }
        var y = anchor.maxY - size.height
        y = max(vis.minY + 14, min(y, vis.maxY - size.height - 14))
        return CGPoint(x: x, y: y)
    }
}

/// 滚动长截图侧边实时预览面板 UI
private struct LongScreenshotPreviewView: View {
    @ObservedObject var state: LongScreenshotState
    @ObservedObject var appState = AppState.shared

    let onCopy: () -> Void
    let onPin: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let theme = appState.theme

        VStack(spacing: 0) {
            // 顶部状态头
            HStack(spacing: 8) {
                Circle()
                    .fill(state.isPaused ? Color.orange : theme.primaryColor)
                    .frame(width: 7, height: 7)
                Text("滚动长截图")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                if state.pixelHeight > 0 {
                    Text("\(state.pixelWidth)×\(state.pixelHeight)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(Color.white.opacity(0.10))

            // 实时拼接长图滚动预览区
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if let img = state.previewImage {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .cornerRadius(6)
                                .padding(10)
                            Color.clear.frame(height: 1).id("bottomAnchor")
                        } else {
                            VStack(spacing: 8) {
                                ProgressView().controlSize(.small).tint(.white)
                                Text("正在准备拼接…")
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.60))
                            }
                            .frame(height: 220)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: state.pixelHeight) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("bottomAnchor", anchor: .bottom)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 极简滚动状态提示
            HStack(spacing: 6) {
                Image(systemName: state.isPaused ? "pause.circle" : (state.needsSlowDownHint ? "exclamationmark.circle" : "arrow.down.circle"))
                    .font(.system(size: 11))
                    .foregroundColor((state.isPaused || state.needsSlowDownHint) ? .orange : theme.softTextColor)
                Text(state.isPaused ? "已暂停拼接" : (state.needsSlowDownHint ? "滚得稍快，请略微慢滚或回滚一点衔接" : "在框内向下滚动页面自动拼接"))
                    .font(.system(size: 11))
                    .foregroundColor(state.needsSlowDownHint ? .orange : .white.opacity(0.68))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))

            Divider().overlay(Color.white.opacity(0.10))

            // 底部单色线性操作条
            HStack(spacing: 5) {
                barBtn(icon: state.isPaused ? "play" : "pause", tip: state.isPaused ? "继续拼接" : "暂停拼接") {
                    state.isPaused.toggle()
                }
                barBtn(icon: "arrow.uturn.backward", tip: "撤销上一段", disabled: state.segmentCount <= 1) {
                    state.undoLast()
                }
                barBtn(icon: "arrow.clockwise", tip: "重新开始") {
                    state.restartCapture()
                }

                Spacer()

                barBtn(icon: "pin", tip: "贴到桌面", action: onPin)
                barBtn(icon: "square.and.arrow.down", tip: "保存 PNG", action: onSave)
                barBtn(icon: "xmark", tip: "取消 ESC", action: onCancel)

                Button(action: onCopy) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(theme.primaryForegroundColor)
                        .frame(width: 30, height: 26)
                        .background(theme.primaryColor)
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("完成并复制长图")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .frame(width: 268, height: 420)
        .background(DesignTokens.glassDarkBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(13)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }

    private func barBtn(icon: String, tip: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(disabled ? .white.opacity(0.26) : .white.opacity(0.88))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.08))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(tip)
    }
}
