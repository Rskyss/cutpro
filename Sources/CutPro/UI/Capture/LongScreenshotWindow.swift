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
    /// 预览窗控速滚动：积压明显、正在追赶截图（显示「正在截图…」）
    @Published var isCatchingUp: Bool = false
    /// 预览窗控速滚动：页面已推不动（显示「已到底部」）
    @Published var reachedPageEnd: Bool = false
    /// 预览窗控速滚动：缺少辅助功能权限（显示开启卡片）
    @Published var needsAccessibility: Bool = false
    /// 递增即通知预览区滚回最底部
    @Published var previewScrollToBottomTick: Int = 0
    /// 预览窗挡住了推动位置（选区中心）：提示用户把预览窗拖开
    @Published var panelCoversTarget: Bool = false
    /// 框选区域里的滚动已被接管（在框里滚 = 在预览窗里滚）
    @Published var takeoverActive: Bool = false
    /// 刚进入长截图时的引导提示（约 4 秒后收起）
    @Published var showStartHint: Bool = true
    /// 已到底，但框正下方还有同一块内容没截进来
    @Published var moreContentBelow: Bool = false
    /// 一开始就推不动（推动点落在不能滚动的位置，或应用不响应）：已放弃接管，请用户直接滚动页面
    @Published var autoScrollUnsupported: Bool = false
    /// 由管理器提供：停止接管框选区域里的滚动
    var onDisableTakeover: (() -> Void)?
    /// 由管理器提供：预览窗当前位置（AppKit 全局坐标），用于判断是否挡住推动位置
    var ownPanelFrameProvider: (() -> CGRect?)?
    private(set) var isClosed: Bool = false

    var onBorderStateChanged: ((NSColor) -> Void)?

    private let stitcher = LongImageStitcher()
    private let captureSession = RegionCaptureSession()
    private var sliceCache: [UUID: PreviewSliceUIItem] = [:]
    private var pendingInitialCG: CGImage?
    private var loopTask: Task<Void, Never>?
    private var lastAppliedBorderIsAlert: Bool?
    private var sessionGeneration: UInt64 = 0
    private var pendingRestartSample: Bool = false
    /// 监听全局滚轮/触控板/翻页/拖拽滚动条活动：只有用户真实在操作滚动时才触发拼接，彻底杜绝原地 GIF 动画自动无限生图
    private var scrollActivityMonitor: Any?
    private var lastScrollActivityAt: Date = .distantPast
    private var lastScrollDirectionDown: Bool = true
    /// 预览窗控速滚动：节奏控制与驱动循环
    private var pacer: ScrollPacer
    private var driveTask: Task<Void, Never>?
    private var isDriving: Bool = false
    /// 拼接器确认的滚动区域（选区内像素，左上原点），用于对准推动位置
    private var scrollRectInFrame: CGRect?

    init(screen: NSScreen, localSelectionRect: CGRect, initialImage: NSImage?) {
        self.screen = screen
        self.displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
            CGDirectDisplayID($0.uint32Value)
        }
        self.screenHeight = screen.frame.height
        self.localSelectionRect = localSelectionRect
        self.backingScale = screen.backingScaleFactor
        self.pendingInitialCG = initialImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        self.pacer = Self.makePacer(selection: localSelectionRect, scale: screen.backingScaleFactor)
    }

    private static func makePacer(selection: CGRect, scale: CGFloat) -> ScrollPacer {
        ScrollPacer(viewportHeightPx: Int((selection.height * scale).rounded()), initialGain: Double(scale))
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
                if !self.isPaused && !self.isAtHeightLimit && !self.isExporting && !self.isDriving {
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
        pendingRestartSample = false
        stopDriving()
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
        if isPaused { stopDriving() }
    }

    func undoLast() {
        guard !isClosed, !isExporting else { return }
        sessionGeneration &+= 1
        let targetGen = sessionGeneration
        stopDriving()
        // 撤销只删掉已拼的最后一段，页面并没有退回：下一步不按预计位移限定范围
        pacer.invalidateEstimate()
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
        pendingRestartSample = true
        stopDriving()
        // 立即标记"还没有第一屏"并重置节奏：这段时间里用户再滚，推动循环会先截第一屏，而不是先推
        segmentCount = 0
        pacer = Self.makePacer(selection: localSelectionRect, scale: backingScale)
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
            self.reachedPageEnd = false
            self.panelCoversTarget = false
            self.moreContentBelow = false
            self.autoScrollUnsupported = false
            self.scrollRectInFrame = nil
            self.pacer = Self.makePacer(selection: self.localSelectionRect, scale: self.backingScale)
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
        stopDriving()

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

    // MARK: - 预览窗控速滚动

    /// 滚动区域中心（合成滚动事件坐标系：主屏左上原点）；未识别出固定栏前取选区中心
    private var driveTargetPoint: CGPoint {
        ScrollDriver.eventPoint(fromAppKitGlobal: driveTargetAppKitPoint)
    }

    /// 滚动区域中心（AppKit 全局坐标：左下原点）
    private var driveTargetAppKitPoint: CGPoint {
        var centerInSelection = CGPoint(x: localSelectionRect.width / 2, y: localSelectionRect.height / 2)
        if let rect = scrollRectInFrame, backingScale > 0 {
            // 像素坐标（左上原点）→ 点坐标（左下原点）
            centerInSelection = CGPoint(
                x: rect.midX / backingScale,
                y: localSelectionRect.height - rect.midY / backingScale
            )
        }
        return CGPoint(
            x: screen.frame.origin.x + localSelectionRect.minX + centerInSelection.x,
            y: screen.frame.origin.y + localSelectionRect.minY + centerInSelection.y
        )
    }

    /// 处理落在预览窗上的滚轮。返回 true 表示已接管（不再交给预览区滚动）
    func handlePanelScroll(deltaY: CGFloat, isPrecise: Bool) -> Bool {
        // 往上滚：只在预览里回看，页面不动
        guard deltaY < 0 else { return false }
        guard !isClosed, !isExporting, !isPaused, !isAtHeightLimit else { return false }
        guard ScrollDriver.hasPermission else {
            // 只提示开启，不拦截：用户仍可在预览里上下浏览
            needsAccessibility = true
            return false
        }
        needsAccessibility = false
        // 触控板给的是点数；普通鼠标滚轮给的是"行"，按每行约 40 点折算
        let points = Double(-deltaY) * (isPrecise ? 1 : 40)
        pacer.addUserScroll(px: points * Double(backingScale))
        reachedPageEnd = false
        moreContentBelow = false
        showStartHint = false
        previewScrollToBottomTick &+= 1
        if driveTask == nil && pacer.hasWork {
            driveTask = Task { @MainActor [weak self] in
                await self?.driveLoop()
                self?.driveTask = nil
            }
        }
        return true
    }

    /// 处理被接管的、落在框选区域里的滚动。返回 true 表示吞掉（不再交给页面）
    func handleTakeoverScroll(deltaY: CGFloat, isPrecise: Bool) -> Bool {
        guard !isClosed, !isExporting, !isPaused, !isAtHeightLimit else { return false }
        if deltaY > 0 {
            // 往上滚：平时和预览窗一致，只回看、页面不动；
            // 漏截了时放行，让用户直接在框里往回滚接上断点（往下滚仍由 CutPro 控速推动，避免一甩又断）
            return !isDisconnectedWarning
        }
        return handlePanelScroll(deltaY: deltaY, isPrecise: isPrecise)
    }

    func requestAccessibility() {
        PermissionService.requestAccessibilityPermission()
        PermissionService.openAccessibilitySettings()
    }

    private func stopDriving() {
        pacer.cancelPending()
        isCatchingUp = false
    }

    /// 推一步 → 等页面渲染 → 截一帧 → 拼接 → 按结果校准下一步，直到追平用户滚动的距离
    private func driveLoop() async {
        // 等老采样循环手上这一帧做完，避免两路同时喂帧
        while isSampling && !isClosed {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard !isClosed else { return }
        isDriving = true
        isSampling = true
        defer {
            isDriving = false
            isSampling = false
            isCatchingUp = false
        }
        var triedFirstFrame = false
        while !Task.isCancelled && !isClosed && !isPaused && !isExporting && !isAtHeightLimit && pacer.hasWork {
            let myGen = sessionGeneration
            // 还没有第一屏（刚开始或刚点了重新开始）：先截下当前画面作为开头，再推动，避免开头漏截
            if segmentCount == 0 {
                guard !triedFirstFrame else { pacer.cancelPending(); break }
                triedFirstFrame = true
                guard await captureAndStitchForDrive(generation: myGen, useHint: false) != nil else {
                    pacer.cancelPending()
                    break
                }
                continue
            }
            // 预览窗挡住了推动位置时，推出去的滚动会落到预览窗上：停下并提示拖开
            if let panelFrame = ownPanelFrameProvider?(), panelFrame.contains(driveTargetAppKitPoint) {
                panelCoversTarget = true
                pacer.cancelPending()
                break
            }
            panelCoversTarget = false
            // 每步重新取：第一次滚动后若识别出固定栏，改为对准滚动区域中心
            let target = driveTargetPoint
            let command = pacer.nextCommand()
            guard ScrollDriver.scroll(pixels: command, at: target) else {
                needsAccessibility = !ScrollDriver.hasPermission
                pacer.cancelPending()
                break
            }
            isCatchingUp = pacer.isCatchingUp
            try? await Task.sleep(nanoseconds: 60_000_000)

            guard var feedback = await captureAndStitchForDrive(generation: myGen) else {
                pacer.cancelPending()
                break
            }
            if feedback == .missed {
                // 对不上时先别回推：原地再截两张，排除自己在变的块（动图、动画表情、视频）后再比一次
                guard let retried = await retryExcludingMotion(generation: myGen) else {
                    pacer.cancelPending()
                    break
                }
                feedback = retried
            }
            if case .rollback(let back) = pacer.record(feedback) {
                // 这一步走多了没对上：把页面推回去重截，用户无感
                ScrollDriver.scroll(pixels: -back, at: target)
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard let retry = await captureAndStitchForDrive(generation: myGen) else {
                    pacer.cancelPending()
                    break
                }
                pacer.recordRetry(retry)
                if retry == .missed {
                    // 推回去重截仍对不上：不再继续推，交给提示，避免越推越偏
                    pacer.abandon()
                    break
                }
            }
            isCatchingUp = pacer.isCatchingUp
        }

        // 一开始就推不动（除第一屏外一段都没接上就判到底，页面从头到尾没动过）：放弃接管，退回直接滚动页面。
        // "放弃"（页面动了但没对上，如第一屏就有大动图）不算，走漏截提示与放行，接上后接管自动恢复
        if takeoverActive && segmentCount <= 1 && pacer.reachedEnd {
            takeoverActive = false
            autoScrollUnsupported = true
            onDisableTakeover?()
            pacer.cancelPending()
            return
        }
        if pacer.reachedEnd && !reachedPageEnd {
            Task { @MainActor [weak self] in await self?.probeContentBelowSelection() }
        }
        reachedPageEnd = pacer.reachedEnd
        if pacer.gaveUp {
            // 推动多次仍对不上（页面有特殊动画等）：交还老方式的回滚提示
            isDisconnectedWarning = true
            syncBorderColorIfNeeded()
        }
    }

    /// 到底时截一条"框内最底部 40 点 + 框外紧挨着最多 100 点"的窄条，判断框下面是否还有同一块内容
    private func probeContentBelowSelection() async {
        guard let displayID, !isClosed else { return }
        let insidePt: CGFloat = min(40, localSelectionRect.height / 2)
        let belowPt = min(100, localSelectionRect.minY)
        guard belowPt >= 12 else { moreContentBelow = false; return }
        let strip = CGRect(
            x: localSelectionRect.minX,
            y: localSelectionRect.minY - belowPt,
            width: localSelectionRect.width,
            height: belowPt + insidePt
        )
        guard let image = try? await captureSession.captureRegion(
            displayID: displayID,
            screenHeight: screenHeight,
            backingScale: backingScale,
            localSelectionBottomLeft: strip
        ), !isClosed else { return }
        let insideRows = Int((insidePt * backingScale).rounded())
        moreContentBelow = reachedPageEnd && BelowContentProbe.hasMoreContent(strip: image, insideRows: insideRows)
    }

    /// 原地再截三张（间隔约 0.1 秒），只用这几张互相比较找出动图块（推动后马上截的那张页面可能还没画完，不用），
    /// 排除后用最新一张重新比较
    private func retryExcludingMotion(generation: UInt64) async -> ScrollPacer.Feedback? {
        guard let displayID, !isClosed, !isExporting else { return nil }
        var samples: [CGImage] = []
        for _ in 0..<3 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let next = try? await captureSession.captureRegion(
                displayID: displayID,
                screenHeight: screenHeight,
                backingScale: backingScale,
                localSelectionBottomLeft: localSelectionRect
            ) else { return nil }
            samples.append(next)
        }
        guard !isClosed, !isExporting, sessionGeneration == generation, let latest = samples.last else { return nil }
        return await stitchForDrive(frame: latest, generation: generation, useHint: true, motionSamples: Array(samples.dropLast()))
    }

    /// 返回 nil 表示应停止驱动（会话已关闭 / 撤销或重来 / 达到极限 / 抓屏失败）
    private func captureAndStitchForDrive(generation: UInt64, useHint: Bool = true) async -> ScrollPacer.Feedback? {
        guard let displayID, !isClosed, !isExporting else { return nil }
        var captured: CGImage?
        // 偶发一帧抓屏失败时重试一次，不轻易中断推动
        for attempt in 0..<2 where captured == nil {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 40_000_000) }
            captured = try? await captureSession.captureRegion(
                displayID: displayID,
                screenHeight: screenHeight,
                backingScale: backingScale,
                localSelectionBottomLeft: localSelectionRect
            )
        }
        guard let frame = captured else { return nil }

        return await stitchForDrive(frame: frame, generation: generation, useHint: useHint, motionSamples: [])
    }

    private func stitchForDrive(frame: CGImage, generation: UInt64, useHint: Bool, motionSamples: [CGImage]) async -> ScrollPacer.Feedback? {
        guard !isClosed, !isExporting, sessionGeneration == generation else { return nil }
        let hint = useHint ? pacer.pendingShiftEstimate.map {
            StitchShiftHint(expectedPx: $0.expectedPx, tolerancePx: $0.tolerancePx, allowBehind: $0.allowBehind)
        } : nil
        let outcome = await stitcher.appendFrame(frame, hint: hint, motionSamples: motionSamples)
        guard !isClosed, sessionGeneration == generation else { return nil }

        switch outcome {
        case .appended(_, _, _, let reachedLimit, let shiftPx):
            autoScrollUnsupported = false
            let snapshot = await stitcher.snapshotState()
            guard !isClosed, sessionGeneration == generation else { return nil }
            applySnapshot(snapshot, reachedLimitOverride: reachedLimit)
            // 识别出固定栏后，按实际滚动区域的高度调整每步的安全上限
            pacer.updateViewport(heightPx: Int(snapshot.scrollRectInFrame.height))
            scrollRectInFrame = snapshot.scrollRectInFrame
            return reachedLimit ? nil : .moved(px: shiftPx)
        case .behind(let px):
            return .behind(px: px)
        case .stationary:
            return .stationary
        case .missedOverlap:
            return .missed
        case .reachedMaxHeight:
            let snapshot = await stitcher.snapshotState()
            guard !isClosed, sessionGeneration == generation else { return nil }
            applySnapshot(snapshot, reachedLimitOverride: true)
            return nil
        }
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
                    if abs(event.scrollingDeltaY) > 0.2 && !ScrollDriver.isSynthetic(event) {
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
            pendingRestartSample = false

            do {
                let frameCG = try await captureSession.captureRegion(
                    displayID: displayID,
                    screenHeight: screenHeight,
                    backingScale: backingScale,
                    localSelectionBottomLeft: localSelectionRect
                )
                guard !Task.isCancelled, !isClosed, !isExporting else { break }
                if sessionGeneration != myGen {
                    if pendingRestartSample {
                        continue
                    }
                    break
                }

                let outcome = await stitcher.appendFrame(frameCG)
                guard !Task.isCancelled, !isClosed else { break }
                if sessionGeneration != myGen {
                    if pendingRestartSample {
                        continue
                    }
                    break
                }

                switch outcome {
                case .appended(_, _, _, let reachedLimit, _):
                    let snapshot = await stitcher.snapshotState()
                    guard !isClosed, sessionGeneration == myGen else { break }
                    applySnapshot(snapshot, reachedLimitOverride: reachedLimit)
                case .behind, .stationary:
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

            if !pendingRestartSample {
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
    /// 预览窗滚轮接管：向下滚由 CutPro 控速推动页面截图，向上滚只回看预览
    private var panelScrollMonitor: Any?
    /// 框选区域里的滚动接管（需辅助功能权限）
    private var scrollTakeover: ScrollTakeover?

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

        sessionState.ownPanelFrameProvider = { [weak self] in self?.previewPanel?.frame }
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
        installPanelScrollMonitor()
        installScrollTakeover(selectionAppKitFrame: appKitFrame, state: sessionState)
        sessionState.startLoop()
        Task { @MainActor [weak sessionState] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            sessionState?.showStartHint = false
        }
    }

    private func installPanelScrollMonitor() {
        panelScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            if ScrollDriver.isSynthetic(event) { return event }
            let deltaY = event.scrollingDeltaY
            let isPrecise = event.hasPreciseScrollingDeltas
            let windowNumber = event.windowNumber
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, let panel = self.previewPanel, panel.windowNumber == windowNumber,
                      let state = self.state else {
                    return false
                }
                return state.handlePanelScroll(deltaY: deltaY, isPrecise: isPrecise)
            }
            return consumed ? nil : event
        }
    }

    private func installScrollTakeover(selectionAppKitFrame: CGRect, state: LongScreenshotState) {
        let topLeft = ScrollDriver.eventPoint(fromAppKitGlobal: CGPoint(x: selectionAppKitFrame.minX, y: selectionAppKitFrame.maxY))
        let region = CGRect(origin: topLeft, size: selectionAppKitFrame.size)
        let center = ScrollDriver.eventPoint(fromAppKitGlobal: CGPoint(x: selectionAppKitFrame.midX, y: selectionAppKitFrame.midY))
        scrollTakeover = ScrollTakeover(
            region: region,
            targetPID: Self.ownerPIDOfWindow(at: center),
            excludedRect: { [weak self] in
                MainActor.assumeIsolated {
                    guard let frame = self?.previewPanel?.frame else { return nil }
                    let topLeft = ScrollDriver.eventPoint(fromAppKitGlobal: CGPoint(x: frame.minX, y: frame.maxY))
                    return CGRect(origin: topLeft, size: frame.size)
                }
            },
            handler: { [weak state] deltaY, isPrecise in
                MainActor.assumeIsolated {
                    state?.handleTakeoverScroll(deltaY: deltaY, isPrecise: isPrecise) ?? false
                }
            }
        )
        scrollTakeover?.onGiveUp = { [weak state] in
            MainActor.assumeIsolated { state?.takeoverActive = false }
        }
        state.onDisableTakeover = { [weak self] in
            self?.scrollTakeover?.stop()
            self?.scrollTakeover = nil
        }
        state.takeoverActive = scrollTakeover != nil
        // 没有权限时无法接管：一开始就显示开启卡片（老方式直接在框里滚仍可用）
        state.needsAccessibility = !ScrollDriver.hasPermission
    }

    /// 事件坐标处最上层的普通窗口（排除 CutPro 自己）所属进程
    private static func ownerPIDOfWindow(at point: CGPoint) -> pid_t? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0).contains(point)
            else { continue }
            return pid
        }
        return nil
    }

    func stopAndClose() {
        scrollTakeover?.stop()
        scrollTakeover = nil
        if let monitor = panelScrollMonitor {
            NSEvent.removeMonitor(monitor)
            panelScrollMonitor = nil
        }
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
                .onChange(of: state.previewScrollToBottomTick) { _, _ in
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if state.needsAccessibility {
                    accessibilityCard(theme: theme)
                }
            }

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
        } else if state.panelCoversTarget {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle.slash")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                Text("预览窗挡住了截图区域，请把它拖开")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.orange)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.14))
        } else if state.isDisconnectedWarning {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.uturn.up.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("漏截了，在框里往回滚一点会自动接上")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                    Text("接上后可继续在这里或框里往下滚")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.14))
        } else if state.autoScrollUnsupported {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "hand.draw")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("框里推不动：可能已在底部，或这里无法自动滚动")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                    Text("可直接在框里慢慢滚动页面")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.12))
        } else if state.isCatchingUp {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).tint(.white)
                Text("正在截图…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.06))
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
        } else if state.reachedPageEnd && state.moreContentBelow {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text("已到底，框下面还有内容没截进来")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                    Text("重新框选到底部即可截全")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.62))
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.12))
        } else if state.reachedPageEnd {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 11))
                    .foregroundColor(theme.softTextColor)
                Text("已到底部，可点 ✓ 完成")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))
        } else {
            HStack(spacing: 6) {
                Image(systemName: state.showStartHint ? "hand.point.down.fill" : "arrow.down.circle")
                    .font(.system(size: 11))
                    .foregroundColor(state.showStartHint ? theme.primaryForegroundColor : theme.softTextColor)
                Text(state.takeoverActive ? "在这里或框里往下滚，自动截取长图" : "在这里向下滚动，自动截取长图")
                    .font(.system(size: 11, weight: state.showStartHint ? .semibold : .regular))
                    .foregroundColor(state.showStartHint ? theme.primaryForegroundColor : .white.opacity(0.68))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(state.showStartHint ? theme.primaryColor : Color.white.opacity(0.04))
            .animation(.easeInOut(duration: 0.35), value: state.showStartHint)
        }
    }

    /// 缺少辅助功能权限时浮在预览区中间的开启卡片（老方式直接滚网页仍可用）
    private func accessibilityCard(theme: BrandTheme) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "hand.point.up.left")
                .font(.system(size: 20, weight: .light))
                .foregroundColor(theme.softTextColor)
            Text("开启辅助功能后，\n在这里滚动即可自动截图")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)
            Text("开启前可在右侧框里慢慢滚动")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.55))
            Button {
                state.requestAccessibility()
            } label: {
                Text("去开启")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(theme.primaryForegroundColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
                    .background(theme.primaryColor)
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.black.opacity(0.78))
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .padding(14)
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
