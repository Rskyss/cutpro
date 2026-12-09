import AppKit
import SwiftUI

/// 侧边预览窗口中的单段轻量缩略图条目
struct PreviewSliceUIItem: Identifiable {
    let id: UUID
    let image: NSImage
    let aspectRatio: CGFloat
    let pixelHeight: Int
}

/// 滚动长截图会话状态
@MainActor
final class LongScreenshotState: ObservableObject {
    let screen: NSScreen
    let displayID: CGDirectDisplayID?
    let screenHeight: CGFloat
    let localSelectionRect: CGRect
    let backingScale: CGFloat

    @Published var previewSlices: [PreviewSliceUIItem] = []
    @Published var pixelWidth: Int = 0
    @Published var pixelHeight: Int = 0
    @Published var segmentCount: Int = 0
    @Published var isPaused: Bool = false
    @Published var isSampling: Bool = false
    @Published var isDisconnectedWarning: Bool = false
    @Published var isNearHeightLimit: Bool = false
    @Published var isAtHeightLimit: Bool = false
    @Published var isExporting: Bool = false
    private(set) var isClosed: Bool = false

    var onBorderStateChanged: ((NSColor) -> Void)?

    private let stitcher = LongImageStitcher()
    private let captureSession = RegionCaptureSession()
    private var sliceCache: [UUID: PreviewSliceUIItem] = [:]
    private var pendingInitialCG: CGImage?
    private var loopTask: Task<Void, Never>?
    private var lastAppliedBorderIsAlert: Bool?
    private var sessionGeneration: UInt64 = 0
    private var pendingForceContinue: Bool = false
    private var pendingRestartSample: Bool = false
    /// 监听全局滚轮/触控板/翻页/拖拽滚动条活动：只有用户真实在操作滚动时才触发拼接，彻底杜绝原地 GIF 动画自动无限生图
    private var scrollActivityMonitor: Any?
    private var lastScrollActivityAt: Date = .distantPast
    private var lastScrollDirectionDown: Bool = true

    init(screen: NSScreen, localSelectionRect: CGRect, initialImage: NSImage?) {
        self.screen = screen
        self.displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
            CGDirectDisplayID($0.uint32Value)
        }
        self.screenHeight = screen.frame.height
        self.localSelectionRect = localSelectionRect
        self.backingScale = screen.backingScaleFactor
        self.pendingInitialCG = initialImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func startLoop() {
        cancelLoopResources()
        guard !isClosed else { return }
        isPaused = false
        installScrollActivityMonitor()

        loopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.feedInitialFrameIfNeeded()
            while !Task.isCancelled && !self.isClosed {
                if !self.isPaused && !self.isAtHeightLimit && !self.isExporting {
                    let elapsedSinceActivity = Date().timeIntervalSince(self.lastScrollActivityAt)
                    if elapsedSinceActivity <= 0.9 && self.lastScrollDirectionDown {
                        await self.sampleOnce()
                    }
                }
                // 高频 95ms 采样，既跟得上正常快速浏览滚动，又在静止时 0 CPU / 0 误拼
                try? await Task.sleep(nanoseconds: 95_000_000)
            }
        }
    }

    func stopLoop() {
        isClosed = true
        sessionGeneration &+= 1
        pendingForceContinue = false
        pendingRestartSample = false
        cancelLoopResources()
    }

    private func cancelLoopResources() {
        loopTask?.cancel()
        loopTask = nil
        if let monitor = scrollActivityMonitor {
            NSEvent.removeMonitor(monitor)
            scrollActivityMonitor = nil
        }
    }

    func togglePauseOrNotifyLimit() {
        if isAtHeightLimit {
            isPaused = true
            AppState.shared.showToast("已达单张长图极限长度，请先完成保存")
            return
        }
        isPaused.toggle()
    }

    func continueFromCurrentPosition() {
        guard !isClosed, !isExporting, !isAtHeightLimit else { return }
        isPaused = false
        pendingForceContinue = true
        if !isSampling {
            Task { @MainActor [weak self] in
                await self?.sampleOnce()
            }
        }
    }

    func undoLast() {
        guard !isClosed, !isExporting else { return }
        sessionGeneration &+= 1
        let targetGen = sessionGeneration
        pendingForceContinue = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await self.stitcher.undoLastSegment()
            guard !self.isClosed, self.sessionGeneration == targetGen else { return }
            self.applySnapshot(snapshot, reachedLimitOverride: false)
        }
    }

    func restartCapture() {
        guard !isClosed, !isExporting else { return }
        sessionGeneration &+= 1
        let targetGen = sessionGeneration
        pendingForceContinue = false
        pendingRestartSample = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stitcher.reset()
            await self.captureSession.invalidate()
            guard !self.isClosed, self.sessionGeneration == targetGen else { return }
            self.sliceCache.removeAll()
            self.previewSlices = []
            self.pixelWidth = 0
            self.pixelHeight = 0
            self.segmentCount = 0
            self.isPaused = false
            self.isDisconnectedWarning = false
            self.isNearHeightLimit = false
            self.isAtHeightLimit = false
            self.syncBorderColorIfNeeded()
            if !self.isSampling {
                await self.sampleOnce()
            }
        }
    }

    /// 导出时在后台线程一次性完成 1:1 高清长图合成与无损 PNG 编码，避免阻塞界面
    func exportFinalArtifacts() async -> (nsImage: NSImage, pngData: Data)? {
        guard !isExporting else { return nil }
        isExporting = true
        defer { isExporting = false }

        guard let finalCG = await stitcher.composeFinalImage() else { return nil }
        let encodedPNG: Data? = await Task.detached(priority: .userInitiated) {
            LosslessPNGEncoder.encode(finalCG)
        }.value

        guard let pngData = encodedPNG else { return nil }
        let scale = max(backingScale, 1)
        let ptSize = NSSize(
            width: CGFloat(finalCG.width) / scale,
            height: CGFloat(finalCG.height) / scale
        )
        let nsImage = NSImage(cgImage: finalCG, size: ptSize)
        return (nsImage, pngData)
    }

    private func feedInitialFrameIfNeeded() async {
        let fallbackCG = pendingInitialCG
        pendingInitialCG = nil

        // 优先实时抓取排除了 CutPro 自身窗口（设置窗、贴图等）的纯净首帧，与后续所有帧口径完全一致
        if let displayID {
            do {
                let cleanFirstCG = try await captureSession.captureRegion(
                    displayID: displayID,
                    screenHeight: screenHeight,
                    backingScale: backingScale,
                    localSelectionBottomLeft: localSelectionRect
                )
                guard !Task.isCancelled, !isClosed else { return }
                _ = await stitcher.appendFrame(cleanFirstCG)
                let snapshot = await stitcher.snapshotState()
                applySnapshot(snapshot, reachedLimitOverride: nil)
                return
            } catch {
                // 若瞬时抓屏异常再回退使用冻结首帧
            }
        }

        guard let initialCG = fallbackCG else {
            await sampleOnce()
            return
        }
        _ = await stitcher.appendFrame(initialCG)
        let snapshot = await stitcher.snapshotState()
        applySnapshot(snapshot, reachedLimitOverride: nil)
    }

    private func installScrollActivityMonitor() {
        scrollActivityMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.scrollWheel, .leftMouseDragged, .keyDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event.type {
                case .scrollWheel:
                    if abs(event.scrollingDeltaY) > 0.2 {
                        self.lastScrollDirectionDown = true
                        self.lastScrollActivityAt = Date()
                    }
                case .leftMouseDragged:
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

    private func sampleOnce() async {
        guard !isClosed, !isSampling, !isExporting, let displayID else { return }
        isSampling = true
        defer { isSampling = false }

        while !Task.isCancelled && !isClosed && !isExporting {
            let myGen = sessionGeneration
            let shouldForce = pendingForceContinue
            pendingForceContinue = false
            pendingRestartSample = false

            do {
                if shouldForce {
                    await stitcher.requestForceContinue()
                }
                let frameCG = try await captureSession.captureRegion(
                    displayID: displayID,
                    screenHeight: screenHeight,
                    backingScale: backingScale,
                    localSelectionBottomLeft: localSelectionRect
                )
                guard !Task.isCancelled, !isClosed, !isExporting else { break }
                if sessionGeneration != myGen {
                    if pendingRestartSample || pendingForceContinue {
                        continue
                    }
                    break
                }

                let outcome = await stitcher.appendFrame(frameCG)
                guard !Task.isCancelled, !isClosed else { break }
                if sessionGeneration != myGen {
                    if pendingRestartSample || pendingForceContinue {
                        continue
                    }
                    break
                }

                switch outcome {
                case .appended(_, _, _, let reachedLimit):
                    let snapshot = await stitcher.snapshotState()
                    guard !isClosed, sessionGeneration == myGen else { break }
                    applySnapshot(snapshot, reachedLimitOverride: reachedLimit)
                case .stationary:
                    break
                case .missedOverlap(let consecutiveMisses):
                    isDisconnectedWarning = consecutiveMisses >= 3
                    syncBorderColorIfNeeded()
                case .reachedMaxHeight:
                    let snapshot = await stitcher.snapshotState()
                    guard !isClosed, sessionGeneration == myGen else { break }
                    applySnapshot(snapshot, reachedLimitOverride: true)
                }
            } catch {
                // 忽略偶发单帧抓屏异常，等待下个采样周期
            }

            if !pendingForceContinue && !pendingRestartSample {
                break
            }
        }
    }

    private func applySnapshot(_ snapshot: StitcherSnapshot, reachedLimitOverride: Bool?) {
        var newItems: [PreviewSliceUIItem] = []
        newItems.reserveCapacity(snapshot.previewSlices.count)
        var validIDs = Set<UUID>()
        validIDs.reserveCapacity(snapshot.previewSlices.count)

        for payload in snapshot.previewSlices {
            validIDs.insert(payload.id)
            if let cached = sliceCache[payload.id], cached.pixelHeight == payload.pixelHeight {
                newItems.append(cached)
            } else {
                let ptSize = NSSize(width: CGFloat(payload.pixelWidth), height: CGFloat(payload.pixelHeight))
                let img = NSImage(cgImage: payload.cgImage, size: ptSize)
                let ratio = CGFloat(payload.pixelWidth) / max(1, CGFloat(payload.pixelHeight))
                let item = PreviewSliceUIItem(
                    id: payload.id,
                    image: img,
                    aspectRatio: ratio,
                    pixelHeight: payload.pixelHeight
                )
                sliceCache[payload.id] = item
                newItems.append(item)
            }
        }
        // 清理已撤销或失效的切片缓存
        if sliceCache.count > validIDs.count {
            sliceCache = sliceCache.filter { validIDs.contains($0.key) }
        }

        self.previewSlices = newItems
        self.pixelWidth = snapshot.totalWidth
        self.pixelHeight = snapshot.totalHeight
        self.segmentCount = snapshot.segmentCount
        self.isDisconnectedWarning = snapshot.consecutiveMissCount >= 3

        let reachedLimit = reachedLimitOverride ?? (snapshot.totalHeight >= LongImageStitcher.maxPixelHeight)
        self.isAtHeightLimit = reachedLimit
        if reachedLimit {
            self.isPaused = true
            self.isNearHeightLimit = false
            self.isDisconnectedWarning = false
        } else {
            self.isNearHeightLimit = snapshot.totalHeight >= LongImageStitcher.warningPixelHeight
        }
        syncBorderColorIfNeeded()
    }

    private func syncBorderColorIfNeeded() {
        let shouldAlert = isDisconnectedWarning || isAtHeightLimit
        guard lastAppliedBorderIsAlert != shouldAlert else { return }
        lastAppliedBorderIsAlert = shouldAlert
        let color = shouldAlert ? NSColor.systemOrange : AppState.shared.theme.primaryNSColor
        onBorderStateChanged?(color)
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

        sessionState.onBorderStateChanged = { [weak border] color in
            border?.updateBorderColor(color)
        }

        let panelSize = CGSize(width: 276, height: 428)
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
        guard let session = state, !session.isClosed, !session.isExporting else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let artifacts = await session.exportFinalArtifacts() else {
                if self.state === session { self.stopAndClose() }
                return
            }
            guard self.state === session, !session.isClosed else { return }
            // 仅写入单份无损高清 PNG 到剪贴板（兼顾微信/飞书/文档 100% 锐利与秒级复制）
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(artifacts.pngData, forType: .png)
            AppState.shared.addHistory(image: artifacts.nsImage, summaryText: "滚动长截图")
            self.stopAndClose()
            AppState.shared.showToast("高清长截图已复制到剪贴板")
        }
    }

    private func finishWithPin() {
        guard let session = state, !session.isClosed, !session.isExporting else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let artifacts = await session.exportFinalArtifacts() else {
                if self.state === session { self.stopAndClose() }
                return
            }
            guard self.state === session, !session.isClosed else { return }
            AppState.shared.addHistory(image: artifacts.nsImage, summaryText: "滚动长截图")
            self.stopAndClose()
            PinWindowManager.shared.pinImage(artifacts.nsImage)
        }
    }

    private func finishWithSave() {
        guard let session = state, !session.isClosed, !session.isExporting else { return }
        let wasPausedBeforeSave = session.isPaused
        session.isPaused = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let artifacts = await session.exportFinalArtifacts() else {
                if self.state === session { self.stopAndClose() }
                return
            }
            guard self.state === session, !session.isClosed else { return }

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = "CutPro_Long_\(formatter.string(from: Date())).png"
            panel.directoryURL = URL(fileURLWithPath: AppState.shared.saveDirectoryPath)
            panel.level = .floating + 2

            if panel.runModal() == .OK, let url = panel.url {
                guard self.state === session, !session.isClosed else { return }
                try? artifacts.pngData.write(to: url)
                AppState.shared.addHistory(image: artifacts.nsImage, summaryText: "滚动长截图")
                self.stopAndClose()
                AppState.shared.showToast("高清长截图已保存：\(url.lastPathComponent)")
            } else if self.state === session, !session.isClosed, !session.isAtHeightLimit {
                session.isPaused = wasPausedBeforeSave
            }
        }
    }

    private func preferredSideOrigin(for size: CGSize, beside anchor: CGRect, on screen: NSScreen) -> CGPoint {
        let vis = screen.visibleFrame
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
                    .fill((state.isDisconnectedWarning || state.isAtHeightLimit || state.isPaused) ? Color.orange : theme.primaryColor)
                    .frame(width: 7, height: 7)
                Text("滚动长截图")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                if state.pixelHeight > 0 {
                    Text("\(state.pixelWidth)×\(state.pixelHeight)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(state.isAtHeightLimit ? .orange : .white.opacity(0.55))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(Color.white.opacity(0.10))

            // 实时拼接长图分段缩略流预览区（单段体积小，永不触发显卡 16,384px 高度上限崩溃）
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if !state.previewSlices.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(state.previewSlices) { slice in
                                    Image(nsImage: slice.image)
                                        .resizable()
                                        .aspectRatio(slice.aspectRatio, contentMode: .fit)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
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
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 分级滚动状态与极限护栏提示条
            statusBanner(theme: theme)

            Divider().overlay(Color.white.opacity(0.10))

            // 底部单色线性操作条
            HStack(spacing: 5) {
                barBtn(
                    icon: state.isPaused ? "play" : "pause",
                    tip: state.isAtHeightLimit ? "已达单张长图极限" : (state.isPaused ? "继续拼接" : "暂停拼接"),
                    disabled: state.isExporting
                ) {
                    state.togglePauseOrNotifyLimit()
                }
                barBtn(
                    icon: "arrow.uturn.backward",
                    tip: "撤销上一段",
                    disabled: state.isExporting || state.segmentCount <= 1
                ) {
                    state.undoLast()
                }
                barBtn(
                    icon: "arrow.clockwise",
                    tip: "重新开始",
                    disabled: state.isExporting
                ) {
                    state.restartCapture()
                }

                Spacer()

                barBtn(icon: "pin", tip: "贴到桌面", disabled: state.isExporting, action: onPin)
                barBtn(icon: "square.and.arrow.down", tip: "保存 PNG", disabled: state.isExporting, action: onSave)
                barBtn(icon: "xmark", tip: "取消 ESC", disabled: state.isExporting, action: onCancel)

                Button(action: onCopy) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(theme.primaryForegroundColor)
                        .frame(width: 30, height: 26)
                        .background(state.isExporting ? theme.primaryColor.opacity(0.45) : theme.primaryColor)
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .disabled(state.isExporting)
                .help("完成并复制长图")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .frame(width: 276, height: 428)
        .background(DesignTokens.glassDarkBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 13)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(13)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
    }

    @ViewBuilder
    private func statusBanner(theme: BrandTheme) -> some View {
        if state.isExporting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).tint(.white)
                Text("正在合成无损高清长图…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.06))
        } else if state.isAtHeightLimit {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                Text("已达单张长图极限，请先完成保存")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.orange)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.14))
        } else if state.isDisconnectedWarning {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                Text("滚太快断开，请回滚一点")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.orange)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("直接续接") {
                    state.continueFromCurrentPosition()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.orange)
                .cornerRadius(9)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.14))
        } else if state.isPaused {
            HStack(spacing: 6) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                Text("已暂停拼接")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))
        } else if state.isNearHeightLimit {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundColor(.orange.opacity(0.92))
                Text("即将达到长图上限，建议适时完成")
                    .font(.system(size: 11))
                    .foregroundColor(.orange.opacity(0.92))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.08))
        } else {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 11))
                    .foregroundColor(theme.softTextColor)
                Text("在框内向下滚动页面自动拼接")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.68))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))
        }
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
