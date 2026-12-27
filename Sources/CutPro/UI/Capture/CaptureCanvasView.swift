import AppKit
import SwiftUI

/// 全屏截图核心交互画布（支持智能窗口识别、像素放大镜、8 锚点选区、8 种可二次编辑标注）
@MainActor
final class CaptureCanvasView: NSView, NSTextFieldDelegate {
    private enum InteractionMode {
        case idle
        case draggingNewSelection(anchor: CGPoint)
        case pendingRedragSelection(anchor: CGPoint)
        case movingSelection(startMouse: CGPoint, initialRect: CGRect)
        case resizingSelection(handle: ResizeHandle, startMouse: CGPoint, initialRect: CGRect)
        case drawingAnnotation(tool: AnnotationTool, start: CGPoint)
        case movingAnnotation(index: Int, lastMouse: CGPoint)
        case transformingAnnotation(
            index: Int,
            handle: AnnotationHandle,
            initialStart: CGPoint,
            initialEnd: CGPoint,
            initialPath: [CGPoint],
            initialRect: CGRect,
            initialScale: CGFloat,
            startMouse: CGPoint
        )
    }

    private enum ResizeHandle: CaseIterable {
        case topLeft, topCenter, topRight
        case middleLeft, middleRight
        case bottomLeft, bottomCenter, bottomRight
    }

    private let snapshot: CapturedDisplaySnapshot
    private let intent: CaptureStartIntent
    private var mode: InteractionMode = .idle

    /// 鼠标实时位置（本视图局部坐标，左下角原点）
    private var currentMouse: CGPoint = .zero
    private var isMouseInside = false
    /// 智能高亮推荐框（仅未锁定选区时更新）
    private var smartCandidate: WindowCandidate?

    /// 正式确立的选区框（局部坐标）
    private var selectionRect: CGRect?
    private var selectionOriginAppKit: CGRect {
        guard let rect = selectionRect else { return .zero }
        return CGRect(
            x: snapshot.screen.frame.origin.x + rect.origin.x,
            y: snapshot.screen.frame.origin.y + rect.origin.y,
            width: rect.width,
            height: rect.height
        )
    }

    /// 标注数据与编辑状态
    private var annotations: [AnnotationItem] = []
    private var draftAnnotation: AnnotationItem?
    private var selectedAnnotationIndex: Int?
    private var nextStepNumber = 1

    /// 工具栏与原位文本编辑器
    private var toolbarState: CaptureToolbarState!
    private var toolbarHostView: NSHostingView<CaptureToolbarView>?
    /// 用户手动拖走工具栏后记住主条左上角位置（切换标注工具时保持不动，直到重新移动/缩放选区）
    private var customToolbarTopLeft: CGPoint?
    private var toolbarDragStartTopLeft: CGPoint = .zero
    private var activeTextContainer: NSView?
    private var activeTextField: NSTextField?
    private var activeTextPoint: CGPoint = .zero
    private var activeTextFontSize: CGFloat = 16
    private var activeTextColor: NSColor = .red
    private var editingExistingAnnotationIndex: Int?

    /// 高速像素读取缓存
    private let bitmapRep: NSBitmapImageRep?
    private var currentHexColor: String = "#6366F1"
    private var currentPixelNSColor: NSColor = AppState.shared.theme.primaryNSColor

    /// 原位截图翻译状态与独立交互图层
    private var isTranslateActive = false
    private var isTranslating = false
    private var isComparingOriginal = false
    private var translateLanguage: TranslationTargetLanguage = AppState.shared.translationTargetLanguage
    private var translateFields: [InlineTranslatedField] = []
    private var translateSelection = InlineTranslationSelectionModel()
    private var cachedTranslateOCRBlocks: [MergedOCRBlock]?
    private var cachedTranslateSourceImage: NSImage?
    private var activeTranslateTask: Task<Void, Never>?
    private var translateRequestToken: UInt64 = 0
    private var translationOverlayView: InlineTranslationOverlayView?
    private var annotationOverlayView: CaptureAnnotationOverlayView?

    var onSessionActivated: (() -> Void)?
    var onCloseRequested: ((Bool) -> Void)?

    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            if newValue {
                annotationOverlayView?.needsDisplay = true
            }
        }
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
        annotationOverlayView?.setNeedsDisplay(invalidRect)
    }

    private var languageObserver: NSObjectProtocol?

    init(frame: NSRect, snapshot: CapturedDisplaySnapshot, intent: CaptureStartIntent = .standard) {
        self.snapshot = snapshot
        self.intent = intent
        self.bitmapRep = NSBitmapImageRep(cgImage: snapshot.cgImage)
        super.init(frame: frame)
        self.wantsLayer = true
        setupAnnotationOverlayView()
        setupToolbarState()
        languageObserver = NotificationCenter.default.addObserver(
            forName: .cutProLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.showOrUpdateToolbar()
                self.needsDisplay = true
            }
        }
    }

    deinit {
        activeTranslateTask?.cancel()
        if let observer = languageObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    /// 接入系统标准 Edit 菜单路由：未在编辑文字时，⌘Z 撤销上一步标注，⌘C 直接复制当前截图选区
    @objc func undo(_ sender: Any?) {
        guard activeTextField == nil else { return }
        undoLastAnnotation()
    }

    @objc func copy(_ sender: Any?) {
        guard activeTextField == nil, selectionRect != nil else { return }
        if isTranslateActive && !isComparingOriginal && translateSelection.hasActiveSelection {
            copySelectedOrAllTranslatedText()
            return
        }
        finishWithCopy()
    }

    /// 当前屏幕顶部菜单栏/刘海安全边距，防止提示条被刘海遮挡
    private var topSafeInset: CGFloat {
        let menuBarHeight = max(0, snapshot.screen.frame.maxY - snapshot.screen.visibleFrame.maxY)
        return max(42, menuBarHeight + 12)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if selectionRect == nil {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            activeTranslateTask?.cancel()
            activeTranslateTask = nil
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    /// 窗口真正呈现到前台后立刻同步鼠标位置、锁定十字准星并强制首帧绘制
    func didBecomePresented(isMouseScreen: Bool) {
        let globalMouse = NSEvent.mouseLocation
        if snapshot.screen.frame.contains(globalMouse) {
            let local = CGPoint(
                x: globalMouse.x - snapshot.screen.frame.origin.x,
                y: globalMouse.y - snapshot.screen.frame.origin.y
            )
            currentMouse = local
            isMouseInside = true
            updateSampledPixelColor(at: local)
            if selectionRect == nil {
                updateSmartCandidate(atLocalPoint: local)
            }
        } else {
            isMouseInside = false
        }
        if isMouseScreen {
            window?.makeFirstResponder(self)
            NSCursor.crosshair.set()
            // 下一事件循环再次确认十字准星，避免被系统窗口激活事件冲回默认箭头
            DispatchQueue.main.async { [weak self] in
                guard let self, self.selectionRect == nil else { return }
                NSCursor.crosshair.set()
            }
        }
        needsDisplay = true
        displayIfNeeded()
    }

    func setInitialCenteredSelection(size: CGSize) {
        let clampedW = min(size.width, bounds.width - 120)
        let clampedH = min(size.height, bounds.height - 160)
        let rect = CGRect(
            x: (bounds.width - clampedW) / 2,
            y: (bounds.height - clampedH) / 2 + 20,
            width: clampedW,
            height: clampedH
        ).integral
        self.selectionRect = rect
        onSessionActivated?()
        showOrUpdateToolbar()
        needsDisplay = true
    }

    func clearSelectionWithoutClosing() {
        discardActiveTextEditor()
        resetInlineTranslation(keepActive: false)
        selectionRect = nil
        customToolbarTopLeft = nil
        annotations.removeAll()
        draftAnnotation = nil
        selectedAnnotationIndex = nil
        toolbarHostView?.removeFromSuperview()
        toolbarHostView = nil
        mode = .idle
        needsDisplay = true
    }

    // MARK: - 工具栏初始化与定位

    private func setupToolbarState() {
        toolbarState = CaptureToolbarState(
            onSelectTool: { [weak self] tool in
                guard let self else { return }
                self.commitActiveTextEditor()
                self.toolbarState.isShowingLanguagePicker = false
                if tool != .select {
                    self.selectedAnnotationIndex = nil
                    self.toolbarState.hasSelectedAnnotation = false
                }
                self.restoreCanvasFirstResponderIfNeeded()
                self.showOrUpdateToolbar()
                self.syncInlineTranslationOverlay()
                // 等 SwiftUI 二级参数条完成下一帧布局后再次精准同步容器尺寸，彻底杜绝点击穿透
                DispatchQueue.main.async { [weak self] in
                    self?.showOrUpdateToolbar()
                }
                self.needsDisplay = true
            },
            onStrokeWeightChanged: { [weak self] weight in
                guard let self else { return }
                if let editIdx = self.editingExistingAnnotationIndex, self.annotations.indices.contains(editIdx) {
                    self.annotations[editIdx].lineWidth = CGFloat(weight.rawValue)
                    self.activeTextFontSize = self.annotations[editIdx].effectiveTextFontSize
                    self.applyStyleToActiveTextEditor()
                } else if self.activeTextField != nil {
                    self.activeTextFontSize = max(14, CGFloat(weight.rawValue) * 4.2)
                    self.applyStyleToActiveTextEditor()
                } else if let idx = self.selectedAnnotationIndex, self.annotations.indices.contains(idx) {
                    self.annotations[idx].lineWidth = CGFloat(weight.rawValue)
                }
                self.needsDisplay = true
            },
            onColorChanged: { [weak self] color in
                guard let self else { return }
                if let editIdx = self.editingExistingAnnotationIndex, self.annotations.indices.contains(editIdx) {
                    self.annotations[editIdx].color = color
                    self.activeTextColor = color
                    self.applyStyleToActiveTextEditor()
                } else if self.activeTextField != nil {
                    self.activeTextColor = color
                    self.applyStyleToActiveTextEditor()
                } else if let idx = self.selectedAnnotationIndex, self.annotations.indices.contains(idx) {
                    self.annotations[idx].color = color
                }
                self.needsDisplay = true
            },
            onDelete: { [weak self] in
                self?.deleteSelectedOrLastAnnotation()
            },
            onLongScreenshot: { [weak self] in
                self?.finishWithLongScreenshot()
            },
            onScreenRecord: { [weak self] in
                self?.finishWithScreenRecord()
            },
            onOCR: { [weak self] in
                self?.performOCRCopy()
            },
            onTranslate: { [weak self] in
                self?.toggleInlineTranslate()
            },
            onAskAI: { [weak self] in
                self?.finishWithAskAI()
            },
            onPin: { [weak self] in
                self?.finishWithPin()
            },
            onSave: { [weak self] in
                self?.finishWithSave()
            },
            onCancel: { [weak self] in
                self?.resetInlineTranslation(keepActive: false)
                self?.onCloseRequested?(true)
            },
            onCopy: { [weak self] in
                self?.finishWithCopy()
            }
        )
        toolbarState.onTranslateLanguageChanged = { [weak self] lang in
            self?.changeInlineTranslateLanguage(lang)
        }
        toolbarState.onToggleCompareOriginal = { [weak self] in
            self?.toggleCompareOriginal()
        }
        toolbarState.onCopyTranslatedText = { [weak self] in
            self?.copySelectedOrAllTranslatedText()
        }
        toolbarState.onLayoutNeeded = { [weak self] in
            self?.showOrUpdateToolbar()
        }
        toolbarState.onDragBegan = { [weak self] in
            guard let self, let host = self.toolbarHostView else { return }
            // 以主工具栏实际顶部（扣除上方 30pt 悬停提示空间）为锚点，展开/收起二级条时位置绝对稳如泰山
            self.toolbarDragStartTopLeft = CGPoint(x: host.frame.minX, y: host.frame.maxY - 30)
        }
        toolbarState.onDragMoved = { [weak self] delta in
            guard let self else { return }
            let newTopLeft = CGPoint(
                x: self.toolbarDragStartTopLeft.x + delta.width,
                y: self.toolbarDragStartTopLeft.y + delta.height
            )
            self.customToolbarTopLeft = newTopLeft
            self.showOrUpdateToolbar()
        }
    }

    private func showOrUpdateToolbar() {
        guard let sel = selectionRect else {
            toolbarHostView?.isHidden = true
            return
        }

        if toolbarHostView == nil {
            let view = CaptureToolbarView(state: toolbarState)
            let host = NSHostingView(rootView: view)
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            addSubview(host)
            self.toolbarHostView = host
        }
        guard let host = toolbarHostView else { return }
        host.isHidden = false
        host.layoutSubtreeIfNeeded()

        let hasSecondaryBar = toolbarState.hasSecondaryBar
        let fitting = host.fittingSize
        let width = max(fitting.width, 596)
        let minHeight: CGFloat = hasSecondaryBar ? 160 : 118
        let height = max(fitting.height, minHeight)
        let visibleBandHeight: CGFloat = hasSecondaryBar ? 92 : 46

        let x: CGFloat
        let y: CGFloat
        if let customTopLeft = customToolbarTopLeft {
            // 优先保持用户手动拖放的位置，仅做屏幕安全边界限制避免拖丢出屏幕外
            let clampedX = max(8, min(customTopLeft.x, bounds.width - width - 8))
            let minTopY = visibleBandHeight + 8
            let maxTopY = bounds.height - topSafeInset
            let clampedTopY = max(minTopY, min(customTopLeft.y, maxTopY))
            x = clampedX
            y = clampedTopY - (height - 30)
        } else {
            var autoX = sel.maxX - width + 8
            autoX = max(12, min(autoX, bounds.width - width - 12))

            // 默认贴在选区正下方（保留 30pt 顶部空间用于 Tips 气泡与主体贴合）
            let desiredBelowTopY = sel.origin.y - 8
            var autoY = desiredBelowTopY - (height - 30)
            if desiredBelowTopY - visibleBandHeight < 8 {
                // 底部空间不够时，尝试放到选区上方；若上方也不够则贴在选区内右下角
                let aboveTopY = sel.maxY + 8 + visibleBandHeight
                if aboveTopY <= bounds.height - 12 {
                    autoY = aboveTopY - (height - 30)
                } else {
                    autoY = max(10, sel.origin.y + 8) - (height - 30 - visibleBandHeight)
                }
            }
            x = autoX
            y = autoY
        }
        host.frame = CGRect(x: x, y: y, width: width, height: height)
        ensureSubviewZOrder()
    }

    // MARK: - 独立前景渲染层与子视图层级管理

    private func setupAnnotationOverlayView() {
        let overlay = CaptureAnnotationOverlayView(frame: bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.drawForegroundHandler = { [weak self] _ in
            self?.drawForegroundChromeInCurrentContext()
        }
        addSubview(overlay)
        self.annotationOverlayView = overlay
    }

    /// 前景渲染层：先画矢量标注（位于原位译文之上），再画选区边框、8 锚点、左上角尺寸/状态胶囊与像素放大镜，
    /// 确保选区边界控点、靠顶回落胶囊和放大镜永远清晰置顶，不被译文或标注遮挡
    private func drawForegroundChromeInCurrentContext() {
        let brandColor = AppState.shared.theme.primaryNSColor

        if let sel = selectionRect {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: sel).addClip()
            NSGraphicsContext.current?.cgContext.translateBy(x: sel.origin.x, y: sel.origin.y)

            for (idx, item) in annotations.enumerated() {
                // 正在原位编辑的文字标注交由输入框渲染，避免底层出现重影
                if idx == editingExistingAnnotationIndex {
                    continue
                }
                AnnotationRenderer.draw(
                    item: item,
                    in: CGRect(origin: .zero, size: sel.size),
                    sourceCGImage: snapshot.cgImage,
                    selectionInScreenPoints: sel,
                    screenSizePoints: bounds.size,
                    isSelected: idx == selectedAnnotationIndex
                )
            }
            if let draft = draftAnnotation {
                AnnotationRenderer.draw(
                    item: draft,
                    in: CGRect(origin: .zero, size: sel.size),
                    sourceCGImage: snapshot.cgImage,
                    selectionInScreenPoints: sel,
                    screenSizePoints: bounds.size,
                    isSelected: false
                )
            }
            NSGraphicsContext.restoreGraphicsState()

            let border = NSBezierPath(rect: sel)
            border.lineWidth = 2.0
            brandColor.setStroke()
            border.stroke()

            drawResizeHandles(around: sel, brandColor: brandColor)
            drawSelectionHeaderCapsule(above: sel, brandColor: brandColor)
        }

        // 未锁定选区或拖拽/缩放选区时，在所有图层之上绘制像素放大镜
        let shouldShowMagnifier = (isMouseInside && selectionRect == nil) || isDraggingSelectionMode()
        if shouldShowMagnifier {
            drawPixelMagnifier(near: currentMouse, brandColor: brandColor)
        }
    }

    /// 使用 AppKit 原生 sortSubviews 维持固定层级（绝不对已挂载子视图反复 addSubview，防止破坏文本焦点/划选与触发视图抖动）
    /// 从底到顶：原位译文层 -> 前景标注/锚点/胶囊层 -> 文字输入框 -> 主工具栏
    private func ensureSubviewZOrder() {
        let priorityList: [NSView] = [
            translationOverlayView,
            annotationOverlayView,
            activeTextContainer,
            toolbarHostView
        ].compactMap { $0 }.filter { $0.superview === self }

        guard priorityList.count >= 2 else { return }

        // 先检查是否已满足单调递增顺序，满足则零操作直接返回
        var lastIdx = -1
        var alreadyOrdered = true
        for view in priorityList {
            if let idx = subviews.firstIndex(where: { $0 === view }) {
                if idx < lastIdx {
                    alreadyOrdered = false
                    break
                }
                lastIdx = idx
            }
        }
        guard !alreadyOrdered else { return }

        final class RankMapBox {
            let map: [ObjectIdentifier: Int]
            init(_ map: [ObjectIdentifier: Int]) { self.map = map }
        }

        var rankMap: [ObjectIdentifier: Int] = [:]
        for (idx, view) in priorityList.enumerated() {
            rankMap[ObjectIdentifier(view)] = idx + 1
        }
        let box = RankMapBox(rankMap)
        let rawCtx = Unmanaged.passUnretained(box).toOpaque()
        sortSubviews({ lhs, rhs, ctx in
            guard let ptr = ctx else { return .orderedSame }
            let holder = Unmanaged<RankMapBox>.fromOpaque(ptr).takeUnretainedValue()
            let lRank = holder.map[ObjectIdentifier(lhs)] ?? 0
            let rRank = holder.map[ObjectIdentifier(rhs)] ?? 0
            if lRank < rRank { return .orderedAscending }
            if lRank > rRank { return .orderedDescending }
            return .orderedSame
        }, context: rawCtx)
        withExtendedLifetime(box) {}
    }

    /// 隐藏或移除原位译文文本视图后主动收回画布 firstResponder，确保 ESC / 回车 / ⌘C / ⌘Z / 方向键等快捷键始终有效
    private func restoreCanvasFirstResponderIfNeeded() {
        guard activeTextField == nil, let window else { return }
        if window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
    }

    // MARK: - 绘制主循环

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // 1. 绘制冻结的屏幕高清底图
        snapshot.image.draw(in: bounds)

        // 2. 绘制暗色遮罩：
        //    - 已正式确立选区：选区外 0.50 压暗，选区内 100% 原图纯亮
        //    - 仅智能预选悬停阶段：选区外 0.50 压暗，推荐窗口内仍保留 0.14 柔和暗幕，确保一进入截图立刻肉眼可见已变暗
        if let sel = selectionRect {
            drawMaskExcluding(sel, alpha: 0.50)
        } else if let cand = smartCandidate {
            drawMaskExcluding(cand.localFrame, alpha: 0.50)
            NSColor.black.withAlphaComponent(0.14).setFill()
            cand.localFrame.fill()
        } else {
            NSColor.black.withAlphaComponent(0.46).setFill()
            bounds.fill()
        }

        // 3. 已确立选区后的矢量标注、选区紫框、8 锚点、尺寸/翻译状态胶囊与像素放大镜
        //    均由上层 CaptureAnnotationOverlayView 统一绘制，确保永远位于原位译文层之上不被遮挡

        // 4. 尚未锁定选区时，绘制智能高亮候选窗口与顶部操作引导条
        let brandColor = AppState.shared.theme.primaryNSColor
        if selectionRect == nil, let cand = smartCandidate {
            // 若高亮窗口紧贴屏幕外沿，自动向内缩进 3pt，确保极光靛紫高亮框在任何屏幕/全屏应用下都清晰可见
            var visualFrame = cand.localFrame
            if visualFrame.minX < 3 { visualFrame.origin.x = 3; visualFrame.size.width = max(12, visualFrame.width - 3) }
            if visualFrame.minY < 3 { visualFrame.origin.y = 3; visualFrame.size.height = max(12, visualFrame.height - 3) }
            if visualFrame.maxX > bounds.width - 3 { visualFrame.size.width = max(12, bounds.width - 3 - visualFrame.origin.x) }
            if visualFrame.maxY > bounds.height - 3 { visualFrame.size.height = max(12, bounds.height - 3 - visualFrame.origin.y) }

            let innerWhite = NSBezierPath(rect: visualFrame.insetBy(dx: 1.5, dy: 1.5))
            innerWhite.lineWidth = 1.0
            NSColor.white.withAlphaComponent(0.70).setStroke()
            innerWhite.stroke()

            let border = NSBezierPath(rect: visualFrame)
            border.lineWidth = 3.0
            brandColor.setStroke()
            border.stroke()
            drawCandidateBadge(above: cand, visualFrame: visualFrame, brandColor: brandColor)
        }

        // 5. 尚未确定选区时，在鼠标所在屏幕安全区顶部展示醒目极简引导条
        if selectionRect == nil && isMouseInside {
            drawTopHintBanner(brandColor: brandColor)
        }
    }

    private static let topHintBannerAttrs = SafeTypography.attributes(
        font: SafeTypography.systemFont(ofSize: 12, weight: .medium),
        foregroundColor: NSColor.white.withAlphaComponent(0.92)
    )
    private static let selectionHeaderAttrs = SafeTypography.attributes(
        font: SafeTypography.monospacedDigitFont(ofSize: 11.5, weight: .medium),
        foregroundColor: NSColor.white
    )
    private static let translatingPillAttrs = SafeTypography.attributes(
        font: SafeTypography.systemFont(ofSize: 11.5, weight: .medium),
        foregroundColor: NSColor.white
    )
    private static let candidateBadgeAttrs = SafeTypography.attributes(
        font: SafeTypography.systemFont(ofSize: 11.5, weight: .medium),
        foregroundColor: NSColor.white
    )
    private static let magnifierInfoAttrs = SafeTypography.attributes(
        font: SafeTypography.monospacedFont(ofSize: 10.5, weight: .medium),
        foregroundColor: NSColor.white.withAlphaComponent(0.88)
    )

    private func drawTopHintBanner(brandColor: NSColor) {
        let bannerTitle: String
        switch intent {
        case .standard:
            bannerTitle = tr("拖拽框选或单击窗口  ·  C 取色  ·  ESC 退出", "Drag to select or click a window  ·  C Copy Color  ·  ESC Cancel")
        case .longScreenshot:
            bannerTitle = tr("单击窗口自动框选整个窗口（推荐）  ·  或拖拽框选  ·  ESC 退出", "Click a window to capture full view (recommended)  ·  or drag  ·  ESC Cancel")
        case .screenRecord:
            bannerTitle = tr("拖拽框选或单击需要录屏 / GIF 的区域  ·  ESC 退出", "Drag or click an area to record Video / GIF  ·  ESC Cancel")
        }
        let text = bannerTitle as NSString
        let attrs = Self.topHintBannerAttrs
        let size = text.size(withAttributes: attrs)
        let width = size.width + 38
        let height: CGFloat = 30
        let box = CGRect(
            x: (bounds.width - width) / 2,
            y: bounds.height - topSafeInset - height - 8,
            width: width,
            height: height
        )

        NSColor(srgbRed: 0x16/255, green: 0x16/255, blue: 0x1B/255, alpha: 0.90).setFill()
        NSBezierPath(roundedRect: box, xRadius: 15, yRadius: 15).fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 15, yRadius: 15)
        border.lineWidth = 1.0
        border.stroke()

        // 左侧品牌色状态指示圆点
        let dot = CGRect(x: box.origin.x + 13, y: box.origin.y + (height - 7) / 2, width: 7, height: 7)
        brandColor.setFill()
        NSBezierPath(ovalIn: dot).fill()

        text.draw(at: CGPoint(x: box.origin.x + 26, y: box.origin.y + (height - size.height) / 2), withAttributes: attrs)
    }

    private func isDraggingSelectionMode() -> Bool {
        switch mode {
        case .draggingNewSelection, .resizingSelection:
            return true
        default:
            return false
        }
    }

    private func drawMaskExcluding(_ hole: CGRect, alpha: CGFloat = 0.48) {
        let maskPath = NSBezierPath(rect: bounds)
        maskPath.appendRect(hole)
        maskPath.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(alpha).setFill()
        maskPath.fill()
    }

    private func drawResizeHandles(around sel: CGRect, brandColor: NSColor) {
        let points = handlePoints(for: sel).values
        for pt in points {
            let r = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: r).fill()
            brandColor.setStroke()
            let ring = NSBezierPath(ovalIn: r)
            ring.lineWidth = 1.8
            ring.stroke()
        }
    }

    private func drawSelectionHeaderCapsule(above sel: CGRect, brandColor: NSColor) {
        // 方案 A：开启原位翻译时隐藏「尺寸 · 色值」胶囊与「对比原文」标，仅在加载中轻提示「正在翻译…」
        if isTranslateActive {
            if isTranslating {
                drawInlineTranslatingPill(above: sel, brandColor: brandColor)
            }
            return
        }

        let scale = snapshot.screen.backingScaleFactor
        let pxW = Int((sel.width * scale).rounded())
        let pxH = Int((sel.height * scale).rounded())
        let text = "\(pxW) × \(pxH)  ·  \(currentHexColor)" as NSString

        let attrs = Self.selectionHeaderAttrs
        let textSize = text.size(withAttributes: attrs)
        let width = textSize.width + 38
        let height: CGFloat = 26

        var y = sel.maxY + 8
        if y + height > bounds.height - 6 {
            y = sel.maxY - height - 8
        }
        let x = min(max(8, sel.origin.x), bounds.width - width - 8)
        let box = CGRect(x: x, y: y, width: width, height: height)

        NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
        border.lineWidth = 1
        border.stroke()

        // 实时颜色预览小方块
        let swatch = CGRect(x: box.origin.x + 9, y: box.origin.y + 7, width: 12, height: 12)
        currentPixelNSColor.setFill()
        NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3).fill()
        NSColor.white.withAlphaComponent(0.55).setStroke()
        NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3).stroke()

        text.draw(at: CGPoint(x: box.origin.x + 28, y: box.origin.y + (height - textSize.height) / 2), withAttributes: attrs)
    }

    private func drawInlineTranslatingPill(above sel: CGRect, brandColor: NSColor) {
        let nsLabel = tr("正在翻译…", "Translating…") as NSString
        let attrs = Self.translatingPillAttrs
        let textSize = nsLabel.size(withAttributes: attrs)
        let pillW = textSize.width + 28
        let pillH: CGFloat = 26

        var y = sel.maxY + 8
        if y + pillH > bounds.height - 6 {
            y = sel.maxY - pillH - 8
        }
        let x = min(max(8, sel.origin.x), bounds.width - pillW - 8)
        let pillBox = CGRect(x: x, y: y, width: pillW, height: pillH)

        NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.90).setFill()
        NSBezierPath(roundedRect: pillBox, xRadius: 7, yRadius: 7).fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        let border = NSBezierPath(roundedRect: pillBox, xRadius: 7, yRadius: 7)
        border.lineWidth = 1
        border.stroke()

        let dot = CGRect(x: pillBox.origin.x + 9, y: pillBox.origin.y + (pillH - 6) / 2, width: 6, height: 6)
        brandColor.setFill()
        NSBezierPath(ovalIn: dot).fill()

        nsLabel.draw(at: CGPoint(x: pillBox.origin.x + 20, y: pillBox.origin.y + (pillH - textSize.height) / 2), withAttributes: attrs)
    }

    private func drawCandidateBadge(above cand: WindowCandidate, visualFrame: CGRect, brandColor: NSColor) {
        let label = cand.title.isEmpty ? cand.ownerName : "\(cand.ownerName) · \(cand.title)"
        let clippedLabel = label.count > 28 ? String(label.prefix(28)) + "…" : label
        let nsStr = clippedLabel as NSString
        let attrs = Self.candidateBadgeAttrs
        let size = nsStr.size(withAttributes: attrs)
        let boxWidth = size.width + 22
        let boxHeight: CGFloat = 26

        // 避开顶部刘海、菜单栏以及顶部操作引导条
        let safeMaxY = bounds.height - topSafeInset - 50
        var y = visualFrame.maxY + 8
        if y + boxHeight > safeMaxY {
            y = min(visualFrame.maxY - boxHeight - 10, safeMaxY - boxHeight)
        }
        y = max(12, y)
        let x = min(max(12, visualFrame.origin.x + 10), bounds.width - boxWidth - 12)
        let box = CGRect(x: x, y: y, width: boxWidth, height: boxHeight)

        NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        brandColor.withAlphaComponent(0.85).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
        border.lineWidth = 1.2
        border.stroke()

        nsStr.draw(at: CGPoint(x: box.origin.x + 11, y: box.origin.y + (boxHeight - size.height) / 2), withAttributes: attrs)
    }

    private func drawPixelMagnifier(near point: CGPoint, brandColor: NSColor) {
        let magW: CGFloat = 148
        let magH: CGFloat = 132
        let previewH: CGFloat = 86

        var originX = point.x + 20
        var originY = point.y - magH - 18
        if originX + magW > bounds.width - 10 { originX = point.x - magW - 20 }
        if originY < 10 { originY = point.y + 20 }

        let panelRect = CGRect(x: originX, y: originY, width: magW, height: magH)
        NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: panelRect, xRadius: 11, yRadius: 11).fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        let outerBorder = NSBezierPath(roundedRect: panelRect, xRadius: 11, yRadius: 11)
        outerBorder.lineWidth = 1
        outerBorder.stroke()

        // 绘制放大区域
        let previewRect = CGRect(x: originX + 7, y: originY + magH - previewH - 7, width: magW - 14, height: previewH)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: previewRect, xRadius: 7, yRadius: 7).addClip()

        let sampleHalfW: CGFloat = 10
        let sampleHalfH: CGFloat = 6.5
        let scaleX = CGFloat(snapshot.cgImage.width) / max(bounds.width, 1)
        let scaleY = CGFloat(snapshot.cgImage.height) / max(bounds.height, 1)

        let cgCenterX = point.x * scaleX
        let cgCenterY = (bounds.height - point.y) * scaleY
        let cropRect = CGRect(
            x: cgCenterX - sampleHalfW * scaleX,
            y: cgCenterY - sampleHalfH * scaleY,
            width: sampleHalfW * 2 * scaleX,
            height: sampleHalfH * 2 * scaleY
        )

        if let sub = snapshot.cgImage.cropping(to: cropRect.integral) {
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: sub, size: previewRect.size).draw(in: previewRect)
        }

        // 放大镜十字星
        brandColor.withAlphaComponent(0.85).setStroke()
        let hLine = NSBezierPath()
        hLine.move(to: CGPoint(x: previewRect.minX, y: previewRect.midY))
        hLine.line(to: CGPoint(x: previewRect.maxX, y: previewRect.midY))
        hLine.lineWidth = 1
        hLine.stroke()

        let vLine = NSBezierPath()
        vLine.move(to: CGPoint(x: previewRect.midX, y: previewRect.minY))
        vLine.line(to: CGPoint(x: previewRect.midX, y: previewRect.maxY))
        vLine.lineWidth = 1
        vLine.stroke()

        let centerBox = CGRect(x: previewRect.midX - 5, y: previewRect.midY - 5, width: 10, height: 10)
        brandColor.setStroke()
        let cb = NSBezierPath(rect: centerBox)
        cb.lineWidth = 1.6
        cb.stroke()
        NSGraphicsContext.restoreGraphicsState()

        // 坐标与色值文字（使用静态预缓存安全等宽属性，杜绝高频鼠标移动触发系统字体空指针崩溃）
        let px = Int(point.x)
        let py = Int(bounds.height - point.y)
        let info1 = "\(px), \(py)" as NSString
        let info2 = currentHexColor as NSString

        let infoAttrs = Self.magnifierInfoAttrs
        info1.draw(at: CGPoint(x: originX + 9, y: originY + 21), withAttributes: infoAttrs)

        let swatchRect = CGRect(x: originX + 9, y: originY + 7, width: 10, height: 10)
        currentPixelNSColor.setFill()
        NSBezierPath(roundedRect: swatchRect, xRadius: 2.5, yRadius: 2.5).fill()
        info2.draw(at: CGPoint(x: originX + 24, y: originY + 6), withAttributes: infoAttrs)
    }

    // MARK: - 鼠标事件

    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        currentMouse = loc
        isMouseInside = true
        updateSampledPixelColor(at: loc)

        if selectionRect == nil {
            updateSmartCandidate(atLocalPoint: loc)
            NSCursor.crosshair.set()
        } else {
            updateHoverCursor(at: loc)
        }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        // 工具栏防误触保护区：仅拦截主工具栏及展开的二级参数条，不拦截下方预留的透明 Tips 空间
        if let host = toolbarHostView, !host.isHidden {
            let hasSecondaryBar = toolbarState.hasSecondaryBar
            let activeBandHeight: CGFloat = hasSecondaryBar ? 92 : 46
            let interactiveRect = CGRect(
                x: host.frame.minX - 6,
                y: host.frame.maxY - 30 - activeBandHeight - 4,
                width: host.frame.width + 12,
                height: activeBandHeight + 12
            )
            if interactiveRect.contains(loc) {
                return
            }
        }

        // 若正在原位编辑文字，点击落在编辑框内时交由输入框自由定位光标
        if let container = activeTextContainer, container.frame.contains(loc) {
            return
        }

        onSessionActivated?()
        let hadActiveTextEditor = (activeTextField != nil)
        if hadActiveTextEditor {
            commitActiveTextEditor()
            // 点击空白处仅提交结束当前文字编辑，避免立刻误触弹出新文本框
            if let sel = selectionRect, sel.contains(loc),
               hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel) == nil,
               hitTestResizeHandle(at: loc, in: sel) == nil {
                return
            }
        }

        currentMouse = loc
        updateSampledPixelColor(at: loc)

        // 若未确立选区：准备自由拖拽框选（或单击智能吸附框）
        guard let sel = selectionRect else {
            mode = .draggingNewSelection(anchor: loc)
            return
        }

        // 双击选区内部且未选标注工具 -> 直接快速复制完成
        if event.clickCount == 2 && toolbarState.activeTool == nil && sel.contains(loc) {
            if let hitIdx = hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel),
               annotations[hitIdx].tool == .text {
                beginEditingTextAnnotation(atIndex: hitIdx)
                return
            }
            finishWithCopy()
            return
        }

        // 0. 最优先检测当前已选中标注的控制手柄（支持放大/缩小/拉长/旋转箭头和任意标注）
        if let selIdx = selectedAnnotationIndex, annotations.indices.contains(selIdx) {
            let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
            let item = annotations[selIdx]
            if let annHandle = item.hitTestHandle(localInSel) {
                let initRect = (item.tool == .pen || item.tool == .mosaic) ? item.strokeBounds : item.shapeRect
                mode = .transformingAnnotation(
                    index: selIdx,
                    handle: annHandle,
                    initialStart: item.startPoint,
                    initialEnd: item.endPoint,
                    initialPath: item.pathPoints,
                    initialRect: initRect,
                    initialScale: item.scaleFactor,
                    startMouse: localInSel
                )
                return
            }
        }

        // 1. 优先命中 8 个选区缩放锚点
        if let handle = hitTestResizeHandle(at: loc, in: sel) {
            mode = .resizingSelection(handle: handle, startMouse: loc, initialRect: sel)
            return
        }

        // 2. 如果激活了标注工具，且点击在选区内部 -> 进入标注绘制 / 编辑模式
        if let activeTool = toolbarState.activeTool, sel.contains(loc) {
            let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)

            // 马赛克在激活涂抹时支持在同一区域连续叠涂，不被上一笔拦截；画笔等其他工具点中真实笔迹即可选中并拖动
            let allowsSelectingExisting = (activeTool != .mosaic)

            if allowsSelectingExisting, let hitIdx = hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel) {
                selectedAnnotationIndex = hitIdx
                toolbarState.hasSelectedAnnotation = true
                if event.clickCount == 2 && annotations[hitIdx].tool == .text {
                    beginEditingTextAnnotation(atIndex: hitIdx)
                    return
                }
                mode = .movingAnnotation(index: hitIdx, lastMouse: localInSel)
                needsDisplay = true
                return
            }

            selectedAnnotationIndex = nil
            toolbarState.hasSelectedAnnotation = false

            if activeTool == .select {
                needsDisplay = true
                return
            }
            if activeTool == .step {
                let item = AnnotationItem(
                    tool: .step,
                    startPoint: localInSel,
                    endPoint: localInSel,
                    color: toolbarState.activeColor,
                    lineWidth: CGFloat(toolbarState.strokeWeight.rawValue),
                    stepNumber: nextStepNumber
                )
                nextStepNumber += 1
                annotations.append(item)
                selectedAnnotationIndex = annotations.count - 1
                toolbarState.hasSelectedAnnotation = true
                toolbarState.annotationCount = annotations.count
                needsDisplay = true
                return
            }
            if activeTool == .text {
                startNewTextEditor(atSelectionLocalPoint: localInSel)
                return
            }

            // 其余形状/画笔/马赛克进入拖动绘制
            draftAnnotation = AnnotationItem(
                tool: activeTool,
                startPoint: localInSel,
                endPoint: localInSel,
                pathPoints: [localInSel],
                color: toolbarState.activeColor,
                lineWidth: CGFloat(toolbarState.strokeWeight.rawValue)
            )
            mode = .drawingAnnotation(tool: activeTool, start: localInSel)
            needsDisplay = true
            return
        }

        // 3. 未激活标注工具时，在选区内部点按：支持直接二次调整已有标注，否则平移整个选区
        if sel.contains(loc) {
            if let hitIdx = hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel) {
                selectedAnnotationIndex = hitIdx
                toolbarState.hasSelectedAnnotation = true
                let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
                if event.clickCount == 2 && annotations[hitIdx].tool == .text {
                    beginEditingTextAnnotation(atIndex: hitIdx)
                    return
                }
                mode = .movingAnnotation(index: hitIdx, lastMouse: localInSel)
                needsDisplay = true
                return
            }
            selectedAnnotationIndex = nil
            toolbarState.hasSelectedAnnotation = false
            if isTranslateActive && !isComparingOriginal && translateSelection.hasActiveSelection {
                clearInlineFieldSelection()
            }
            mode = .movingSelection(startMouse: loc, initialRect: sel)
            return
        }

        // 4. 在选区外点击：先进入待拖拽态，只有真正拖动超过阈值才清空旧选区重新框选，防止误点清空已有标注
        selectedAnnotationIndex = nil
        toolbarState.hasSelectedAnnotation = false
        mode = .pendingRedragSelection(anchor: loc)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        currentMouse = loc
        updateSampledPixelColor(at: loc)

        switch mode {
        case .idle:
            break

        case .pendingRedragSelection(let anchor):
            if hypot(loc.x - anchor.x, loc.y - anchor.y) >= 8 {
                resetInlineTranslation(keepActive: false)
                annotations.removeAll()
                toolbarState.annotationCount = 0
                nextStepNumber = 1
                selectionRect = nil
                customToolbarTopLeft = nil
                toolbarHostView?.isHidden = true
                mode = .draggingNewSelection(anchor: anchor)
            }

        case .draggingNewSelection(let anchor):
            let dragRect = CGRect(
                x: min(anchor.x, loc.x),
                y: min(anchor.y, loc.y),
                width: abs(loc.x - anchor.x),
                height: abs(loc.y - anchor.y)
            ).intersection(bounds)
            if dragRect.width >= 6 || dragRect.height >= 6 {
                selectionRect = dragRect.integral
                toolbarHostView?.isHidden = true
            }

        case .movingSelection(let startMouse, let initialRect):
            let dx = loc.x - startMouse.x
            let dy = loc.y - startMouse.y
            if isTranslateActive && hypot(dx, dy) >= 4 {
                resetInlineTranslation(keepActive: false)
            }
            var newRect = initialRect.offsetBy(dx: dx, dy: dy)
            newRect.origin.x = max(0, min(newRect.origin.x, bounds.width - newRect.width))
            newRect.origin.y = max(0, min(newRect.origin.y, bounds.height - newRect.height))
            selectionRect = newRect.integral
            customToolbarTopLeft = nil
            toolbarHostView?.isHidden = true

        case .resizingSelection(let handle, let startMouse, let initialRect):
            if isTranslateActive {
                resetInlineTranslation(keepActive: false)
            }
            let dx = loc.x - startMouse.x
            let dy = loc.y - startMouse.y
            selectionRect = applyResize(handle: handle, delta: CGSize(width: dx, height: dy), to: initialRect).integral
            customToolbarTopLeft = nil
            toolbarHostView?.isHidden = true

        case .drawingAnnotation(let tool, _):
            guard let sel = selectionRect, let draft = draftAnnotation else { break }
            let localInSel = CGPoint(
                x: max(0, min(loc.x - sel.origin.x, sel.width)),
                y: max(0, min(loc.y - sel.origin.y, sel.height))
            )
            if tool == .pen || tool == .mosaic {
                draft.pathPoints.append(localInSel)
            } else {
                draft.endPoint = localInSel
            }

        case .movingAnnotation(let index, let lastMouse):
            guard let sel = selectionRect, annotations.indices.contains(index) else { break }
            let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
            let delta = CGSize(width: localInSel.x - lastMouse.x, height: localInSel.y - lastMouse.y)
            annotations[index].translate(by: delta)
            mode = .movingAnnotation(index: index, lastMouse: localInSel)

        case .transformingAnnotation(let index, let handle, let initialStart, let initialEnd, let initialPath, let initialRect, let initialScale, let startMouse):
            guard let sel = selectionRect, annotations.indices.contains(index) else { break }
            let clampedLocal = CGPoint(
                x: max(0, min(loc.x - sel.origin.x, sel.width)),
                y: max(0, min(loc.y - sel.origin.y, sel.height))
            )
            applyAnnotationTransform(
                index: index,
                handle: handle,
                currentLocal: clampedLocal,
                initialStart: initialStart,
                initialEnd: initialEnd,
                initialPath: initialPath,
                initialRect: initialRect,
                initialScale: initialScale,
                startMouse: startMouse,
                inSelectionSize: sel.size
            )
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch mode {
        case .draggingNewSelection(let anchor):
            let loc = convert(event.locationInWindow, from: nil)
            let dist = hypot(loc.x - anchor.x, loc.y - anchor.y)
            if dist < 5, let cand = smartCandidate {
                selectionRect = cand.localFrame.integral
            } else if let sel = selectionRect, sel.width < 12 || sel.height < 12 {
                selectionRect = nil
                toolbarHostView?.isHidden = true
            }
            if selectionRect != nil {
                switch intent {
                case .standard:
                    showOrUpdateToolbar()
                case .longScreenshot:
                    finishWithLongScreenshot()
                    return
                case .screenRecord:
                    finishWithScreenRecord()
                    return
                }
            }

        case .movingSelection, .resizingSelection:
            if selectionRect != nil {
                showOrUpdateToolbar()
            }

        case .drawingAnnotation(let tool, _):
            if let draft = draftAnnotation {
                let valid: Bool
                if tool == .mosaic {
                    valid = !draft.pathPoints.isEmpty
                } else if tool == .pen {
                    valid = draft.pathPoints.count >= 2
                } else {
                    valid = hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 6
                }
                if valid {
                    annotations.append(draft)
                    // 箭头/矩形/圆形画完即保持选中态方便直接拖手柄微调；画笔/马赛克保持连续顺滑涂抹
                    if tool != .mosaic && tool != .pen {
                        selectedAnnotationIndex = annotations.count - 1
                        toolbarState.hasSelectedAnnotation = true
                    } else {
                        selectedAnnotationIndex = nil
                        toolbarState.hasSelectedAnnotation = false
                    }
                    toolbarState.annotationCount = annotations.count
                }
            }
            draftAnnotation = nil

        default:
            break
        }
        mode = .idle
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        if selectionRect != nil {
            clearSelectionWithoutClosing()
        } else {
            onCloseRequested?(true)
        }
    }

    // MARK: - 键盘快捷键（微调、快切工具、撤销、复制、退出）

    override func keyDown(with event: NSEvent) {
        if activeTextField != nil {
            super.keyDown(with: event)
            return
        }

        // Escape -> 退出截图
        if event.keyCode == 53 {
            resetInlineTranslation(keepActive: false)
            onCloseRequested?(true)
            return
        }
        // Return / Enter -> 复制并结束
        if (event.keyCode == 36 || event.keyCode == 76), selectionRect != nil {
            finishWithCopy()
            return
        }
        // Delete / Backspace -> 删除选中的标注
        if (event.keyCode == 51 || event.keyCode == 117), let idx = selectedAnnotationIndex, annotations.indices.contains(idx) {
            let removed = annotations.remove(at: idx)
            if removed.tool == .step {
                nextStepNumber = max(1, (annotations.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0) + 1)
            }
            selectedAnnotationIndex = nil
            toolbarState.hasSelectedAnnotation = false
            toolbarState.annotationCount = annotations.count
            needsDisplay = true
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // ⌘Z 撤销
        if flags.contains(.command) && chars == "z" {
            undoLastAnnotation()
            return
        }
        // ⌘S 保存
        if flags.contains(.command) && chars == "s" && selectionRect != nil {
            finishWithSave()
            return
        }

        // 方向键 1px 精确微调选区
        if var sel = selectionRect {
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            var moved = true
            switch event.keyCode {
            case 123: // 左
                if flags.contains(.option) { sel.size.width = max(16, sel.size.width - step) }
                else { sel.origin.x = max(0, sel.origin.x - step) }
            case 124: // 右
                if flags.contains(.option) { sel.size.width = min(bounds.width - sel.origin.x, sel.size.width + step) }
                else { sel.origin.x = min(bounds.width - sel.width, sel.origin.x + step) }
            case 125: // 下
                if flags.contains(.option) { sel.size.height = max(16, sel.size.height - step) }
                else { sel.origin.y = max(0, sel.origin.y - step) }
            case 126: // 上
                if flags.contains(.option) { sel.size.height = min(bounds.height - sel.origin.y, sel.size.height + step) }
                else { sel.origin.y = min(bounds.height - sel.height, sel.origin.y + step) }
            default:
                moved = false
            }
            if moved {
                if isTranslateActive {
                    resetInlineTranslation(keepActive: false)
                }
                selectionRect = sel
                showOrUpdateToolbar()
                needsDisplay = true
                return
            }
        }

        // 单键快切工具与取色
        if flags.isEmpty {
            switch chars {
            case "c":
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(currentHexColor, forType: .string)
                AppState.shared.showToast(tr("已复制色值 \(currentHexColor)", "Copied color \(currentHexColor)"))
            case "r": selectShortcutTool(.rect)
            case "o": selectShortcutTool(.circle)
            case "a": selectShortcutTool(.arrow)
            case "p": selectShortcutTool(.pen)
            case "m": selectShortcutTool(.mosaic)
            case "t": selectShortcutTool(.text)
            case "n": selectShortcutTool(.step)
            default:
                super.keyDown(with: event)
            }
        }
    }

    private func selectShortcutTool(_ tool: AnnotationTool) {
        guard selectionRect != nil else { return }
        toolbarState.activeTool = tool
        toolbarState.isShowingLanguagePicker = false
        selectedAnnotationIndex = nil
        restoreCanvasFirstResponderIfNeeded()
        showOrUpdateToolbar()
        syncInlineTranslationOverlay()
        needsDisplay = true
    }

    // MARK: - 原位文本批注输入（多大就是多大、无重影、闪烁光标、实时动态伸缩）

    private func startNewTextEditor(atSelectionLocalPoint point: CGPoint) {
        commitActiveTextEditor()
        editingExistingAnnotationIndex = nil
        activeTextPoint = point
        activeTextFontSize = max(14, CGFloat(toolbarState.strokeWeight.rawValue) * 4.2)
        activeTextColor = toolbarState.activeColor
        spawnTextField(atSelectionLocalPoint: point, initialText: "")
    }

    private func beginEditingTextAnnotation(atIndex index: Int) {
        guard annotations.indices.contains(index) else { return }
        commitActiveTextEditor()
        let item = annotations[index]
        editingExistingAnnotationIndex = index
        selectedAnnotationIndex = index
        toolbarState.hasSelectedAnnotation = true
        activeTextPoint = item.startPoint
        activeTextFontSize = item.effectiveTextFontSize
        activeTextColor = item.color
        spawnTextField(atSelectionLocalPoint: item.startPoint, initialText: item.text)
        needsDisplay = true
    }

    private func spawnTextField(atSelectionLocalPoint selPoint: CGPoint, initialText: String) {
        guard selectionRect != nil else { return }
        discardActiveTextEditor()

        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.cornerRadius = 5
        container.layer?.borderWidth = 1.2

        let field = NSTextField(string: initialText)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self

        container.addSubview(field)
        addSubview(container)
        self.activeTextContainer = container
        self.activeTextField = field
        ensureSubviewZOrder()

        applyStyleToActiveTextEditor()

        window?.makeFirstResponder(field)
        // 取消系统默认全选，将清晰的闪烁光标直接放到文字末尾
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self, let field, self.activeTextField === field else { return }
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = self.activeTextColor
                let endPos = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: endPos, length: 0)
            }
        }
    }

    /// 同步原位编辑框的字体、字号、文字颜色、衬底色、光标色与自适应宽高
    private func applyStyleToActiveTextEditor() {
        guard let sel = selectionRect,
              let container = activeTextContainer,
              let field = activeTextField else { return }

        let font = SafeTypography.systemFont(ofSize: activeTextFontSize, weight: .semibold)
        field.font = font
        field.textColor = activeTextColor

        let placeholderColor = activeTextColor.withAlphaComponent(0.45)
        field.placeholderAttributedString = NSAttributedString(
            string: tr("输入文字", "Type text"),
            attributes: SafeTypography.attributes(font: font, foregroundColor: placeholderColor)
        )

        let bgColor: NSColor = activeTextColor == .white
            ? NSColor.black.withAlphaComponent(0.55)
            : NSColor.white.withAlphaComponent(0.86)
        container.layer?.backgroundColor = bgColor.cgColor
        container.layer?.borderColor = AppState.shared.theme.primaryNSColor.withAlphaComponent(0.92).cgColor

        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = activeTextColor
            editor.font = font
            editor.textColor = activeTextColor
        }

        layoutActiveTextEditor(in: sel, font: font)
    }

    private func layoutActiveTextEditor(in sel: CGRect, font: NSFont) {
        guard let container = activeTextContainer, let field = activeTextField else { return }
        let currentText = field.stringValue
        let measureStr = (currentText.isEmpty ? tr("输入文字", "Type text") : currentText) as NSString
        let textSize = measureStr.size(withAttributes: SafeTypography.attributes(font: font))

        // 与 AnnotationRenderer 的 bgRect(x - 4, y - 3, w + 8, h + 6) 严丝合缝对齐
        let minContentW: CGFloat = currentText.isEmpty ? max(textSize.width + 12, activeTextFontSize * 3.2) : textSize.width + 14
        let rawOriginX = sel.origin.x + activeTextPoint.x - 4
        let maxAvailW = max(60, sel.maxX - rawOriginX - 4)
        let boxW = min(maxAvailW, ceil(minContentW) + 8)
        let boxH = ceil(textSize.height) + 6

        let clampedX = min(max(sel.origin.x + 2, rawOriginX), max(sel.origin.x + 2, sel.maxX - boxW - 2))
        let clampedY = min(max(sel.origin.y + 2, sel.origin.y + activeTextPoint.y - 3), max(sel.origin.y + 2, sel.maxY - boxH - 2))

        container.frame = CGRect(x: clampedX, y: clampedY, width: boxW, height: boxH)
        // NSTextField 默认左侧内边距约 2pt，x=2 恰好让文字基线起点落在 startPoint.x
        field.frame = CGRect(x: 2, y: 2, width: max(20, boxW - 4), height: max(18, boxH - 4))
    }

    private func discardActiveTextEditor() {
        activeTextField?.removeFromSuperview()
        activeTextContainer?.removeFromSuperview()
        activeTextField = nil
        activeTextContainer = nil
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let sel = selectionRect else { return }
        let font = SafeTypography.systemFont(ofSize: activeTextFontSize, weight: .semibold)
        layoutActiveTextEditor(in: sel, font: font)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // 中文等输入法正在拼字（存在组合下划线）时，交由输入法自行处理回车/Esc
        if textView.hasMarkedText() {
            return false
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextEditor()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            discardActiveTextEditor()
            editingExistingAnnotationIndex = nil
            window?.makeFirstResponder(self)
            needsDisplay = true
            return true
        }
        return false
    }

    private func commitActiveTextEditor() {
        guard let field = activeTextField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        discardActiveTextEditor()
        window?.makeFirstResponder(self)

        if let editIdx = editingExistingAnnotationIndex, annotations.indices.contains(editIdx) {
            if text.isEmpty {
                annotations.remove(at: editIdx)
                selectedAnnotationIndex = nil
                toolbarState.hasSelectedAnnotation = false
                toolbarState.annotationCount = annotations.count
            } else {
                annotations[editIdx].text = text
                selectedAnnotationIndex = editIdx
                toolbarState.hasSelectedAnnotation = true
            }
            editingExistingAnnotationIndex = nil
        } else if !text.isEmpty {
            let item = AnnotationItem(
                tool: .text,
                startPoint: activeTextPoint,
                endPoint: activeTextPoint,
                color: activeTextColor,
                lineWidth: CGFloat(toolbarState.strokeWeight.rawValue),
                text: text
            )
            annotations.append(item)
            selectedAnnotationIndex = annotations.count - 1
            toolbarState.hasSelectedAnnotation = true
            toolbarState.annotationCount = annotations.count
        }
        needsDisplay = true
    }

    // MARK: - 辅助命中检测与智能边界识别

    private func updateSmartCandidate(atLocalPoint local: CGPoint) {
        // 直接使用截屏瞬间采集的真实应用窗口 Z 序列表，0 延迟且彻底避免全屏遮罩拦截辅助功能查询
        self.smartCandidate = snapshot.windowFrames.first(where: { $0.localFrame.contains(local) })
    }

    private func updateSampledPixelColor(at local: CGPoint) {
        guard let rep = bitmapRep else { return }
        let scaleX = CGFloat(rep.pixelsWide) / max(bounds.width, 1)
        let scaleY = CGFloat(rep.pixelsHigh) / max(bounds.height, 1)
        let px = max(0, min(rep.pixelsWide - 1, Int(local.x * scaleX)))
        let py = max(0, min(rep.pixelsHigh - 1, Int((bounds.height - local.y) * scaleY)))

        if let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
            currentPixelNSColor = color
            let r = Int((color.redComponent * 255).rounded())
            let g = Int((color.greenComponent * 255).rounded())
            let b = Int((color.blueComponent * 255).rounded())
            currentHexColor = String(format: "#%02X%02X%02X", r, g, b)
        }
    }

    private func handlePoints(for sel: CGRect) -> [ResizeHandle: CGPoint] {
        [
            .topLeft:      CGPoint(x: sel.minX, y: sel.maxY),
            .topCenter:    CGPoint(x: sel.midX, y: sel.maxY),
            .topRight:     CGPoint(x: sel.maxX, y: sel.maxY),
            .middleLeft:   CGPoint(x: sel.minX, y: sel.midY),
            .middleRight:  CGPoint(x: sel.maxX, y: sel.midY),
            .bottomLeft:   CGPoint(x: sel.minX, y: sel.minY),
            .bottomCenter: CGPoint(x: sel.midX, y: sel.minY),
            .bottomRight:  CGPoint(x: sel.maxX, y: sel.minY)
        ]
    }

    private func hitTestResizeHandle(at point: CGPoint, in sel: CGRect) -> ResizeHandle? {
        for (handle, hPoint) in handlePoints(for: sel) {
            if hypot(point.x - hPoint.x, point.y - hPoint.y) <= 9 {
                return handle
            }
        }
        return nil
    }

    private func applyResize(handle: ResizeHandle, delta: CGSize, to initial: CGRect) -> CGRect {
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch handle {
        case .topLeft:      minX += delta.width; maxY += delta.height
        case .topCenter:    maxY += delta.height
        case .topRight:     maxX += delta.width; maxY += delta.height
        case .middleLeft:   minX += delta.width
        case .middleRight:  maxX += delta.width
        case .bottomLeft:   minX += delta.width; minY += delta.height
        case .bottomCenter: minY += delta.height
        case .bottomRight:  maxX += delta.width; minY += delta.height
        }

        let normMinX = max(0, min(minX, maxX - 16))
        let normMaxX = min(bounds.width, max(maxX, normMinX + 16))
        let normMinY = max(0, min(minY, maxY - 16))
        let normMaxY = min(bounds.height, max(maxY, normMinY + 16))
        return CGRect(x: normMinX, y: normMinY, width: normMaxX - normMinX, height: normMaxY - normMinY)
    }

    private func hitTestAnnotation(atGlobalLocalPoint loc: CGPoint, selection sel: CGRect) -> Int? {
        let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
        for idx in annotations.indices.reversed() {
            if annotations[idx].hitTest(localInSel) {
                return idx
            }
        }
        return nil
    }

    private func updateHoverCursor(at loc: CGPoint) {
        if let container = activeTextContainer, container.frame.contains(loc) {
            NSCursor.iBeam.set()
            return
        }
        guard let sel = selectionRect else {
            NSCursor.crosshair.set()
            return
        }
        // 悬停在当前选中标注的缩放/端点手柄上时，切出直观光标反馈
        if let selIdx = selectedAnnotationIndex, annotations.indices.contains(selIdx) {
            let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
            if let annHandle = annotations[selIdx].hitTestHandle(localInSel) {
                switch annHandle {
                case .middleLeft, .middleRight:
                    NSCursor.resizeLeftRight.set()
                case .topCenter, .bottomCenter:
                    NSCursor.resizeUpDown.set()
                default:
                    NSCursor.crosshair.set()
                }
                return
            }
        }
        if let handle = hitTestResizeHandle(at: loc, in: sel) {
            switch handle {
            case .middleLeft, .middleRight: NSCursor.resizeLeftRight.set()
            case .topCenter, .bottomCenter: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
            return
        }
        if sel.contains(loc) {
            // 与 mouseDown 保持 100% 一致：只有真正允许点选拖动时才显示小手光标
            let allowsSelectingExisting = (toolbarState.activeTool != .mosaic)
            if allowsSelectingExisting, hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel) != nil {
                NSCursor.openHand.set()
            } else if toolbarState.activeTool == nil || toolbarState.activeTool == .select {
                if let overlay = translationOverlayView,
                   overlay.containsInteractiveField(atPointInSuperview: loc) {
                    NSCursor.iBeam.set()
                } else {
                    NSCursor.openHand.set()
                }
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    /// 实时应用选中标注的控制手柄变换（箭头两端自由拉长/旋转、图形 8 控点缩放、笔迹 4 角缩放、文字/序号无级缩放）
    private func applyAnnotationTransform(
        index: Int,
        handle: AnnotationHandle,
        currentLocal: CGPoint,
        initialStart: CGPoint,
        initialEnd: CGPoint,
        initialPath: [CGPoint],
        initialRect: CGRect,
        initialScale: CGFloat,
        startMouse: CGPoint,
        inSelectionSize selSize: CGSize
    ) {
        let item = annotations[index]
        switch item.tool {
        case .arrow:
            if handle == .arrowStart {
                item.startPoint = currentLocal
            } else if handle == .arrowEnd {
                item.endPoint = currentLocal
            }

        case .rect, .circle:
            let newRect = resizedAnnotationRect(handle: handle, delta: CGSize(width: currentLocal.x - startMouse.x, height: currentLocal.y - startMouse.y), from: initialRect, maxSize: selSize)
            item.startPoint = CGPoint(x: newRect.minX, y: newRect.minY)
            item.endPoint = CGPoint(x: newRect.maxX, y: newRect.maxY)

        case .pen, .mosaic:
            guard !initialPath.isEmpty else { return }
            let newRect = resizedAnnotationRect(handle: handle, delta: CGSize(width: currentLocal.x - startMouse.x, height: currentLocal.y - startMouse.y), from: initialRect, maxSize: selSize)
            let oldW = max(initialRect.width, 1)
            let oldH = max(initialRect.height, 1)
            item.pathPoints = initialPath.map { p in
                let nx = (p.x - initialRect.minX) / oldW
                let ny = (p.y - initialRect.minY) / oldH
                return CGPoint(
                    x: newRect.minX + nx * newRect.width,
                    y: newRect.minY + ny * newRect.height
                )
            }

        case .text, .step:
            let dx = currentLocal.x - startMouse.x
            let dy = startMouse.y - currentLocal.y
            let delta = (dx + dy) * 0.5
            let newScale = max(0.55, min(3.5, initialScale + delta / 75.0))
            item.scaleFactor = newScale

        case .select:
            break
        }
    }

    private func resizedAnnotationRect(handle: AnnotationHandle, delta: CGSize, from initial: CGRect, maxSize: CGSize) -> CGRect {
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch handle {
        case .topLeft:      minX += delta.width; maxY += delta.height
        case .topCenter:    maxY += delta.height
        case .topRight:     maxX += delta.width; maxY += delta.height
        case .middleLeft:   minX += delta.width
        case .middleRight:  maxX += delta.width
        case .bottomLeft:   minX += delta.width; minY += delta.height
        case .bottomCenter: minY += delta.height
        case .bottomRight:  maxX += delta.width; minY += delta.height
        default:            break
        }

        // 支持越过对边反向缩放，并限制在选区范围内、最小 10×10
        let left = max(0, min(minX, maxX))
        let right = min(maxSize.width, max(minX, maxX))
        let bottom = max(0, min(minY, maxY))
        let top = min(maxSize.height, max(minY, maxY))

        let finalW = max(10, right - left)
        let finalH = max(10, top - bottom)
        return CGRect(x: min(left, max(0, maxSize.width - finalW)), y: min(bottom, max(0, maxSize.height - finalH)), width: finalW, height: finalH)
    }

    // MARK: - 输出与标注管理动作

    private func deleteSelectedOrLastAnnotation() {
        // 若正在编辑某条文字标注，直接删掉该文字；若正在新建空白文字则直接取消
        if activeTextField != nil {
            if let editIdx = editingExistingAnnotationIndex, annotations.indices.contains(editIdx) {
                discardActiveTextEditor()
                annotations.remove(at: editIdx)
                editingExistingAnnotationIndex = nil
                selectedAnnotationIndex = nil
                toolbarState.hasSelectedAnnotation = false
                toolbarState.annotationCount = annotations.count
                window?.makeFirstResponder(self)
                needsDisplay = true
                return
            } else {
                discardActiveTextEditor()
                window?.makeFirstResponder(self)
                needsDisplay = true
                return
            }
        }

        // 优先删除当前选中的那一条标注
        if let idx = selectedAnnotationIndex, annotations.indices.contains(idx) {
            let removed = annotations.remove(at: idx)
            if removed.tool == .step {
                nextStepNumber = max(1, (annotations.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0) + 1)
            }
            selectedAnnotationIndex = nil
            toolbarState.hasSelectedAnnotation = false
            toolbarState.annotationCount = annotations.count
            needsDisplay = true
            return
        }

        // 未选中任何标注时，逐个删掉最近画的一步
        undoLastAnnotation()
    }

    private func undoLastAnnotation() {
        commitActiveTextEditor()
        if !annotations.isEmpty {
            let removed = annotations.removeLast()
            if removed.tool == .step {
                nextStepNumber = max(1, (annotations.filter { $0.tool == .step }.map(\.stepNumber).max() ?? 0) + 1)
            }
            selectedAnnotationIndex = nil
            toolbarState.hasSelectedAnnotation = false
            toolbarState.annotationCount = annotations.count
            needsDisplay = true
        }
    }

    private func exportRawSelectionImage() -> NSImage? {
        guard let sel = selectionRect else { return nil }
        return AnnotationRenderer.renderCompositeImage(
            sourceCGImage: snapshot.cgImage,
            screenSizePoints: bounds.size,
            selectionLocalRect: sel,
            annotations: [],
            backingScale: snapshot.screen.backingScaleFactor
        )
    }

    private func exportFinalImage() -> NSImage? {
        commitActiveTextEditor()
        guard let sel = selectionRect else { return nil }
        let shouldDrawTranslation = isTranslateActive && !isTranslating && !isComparingOriginal && !translateFields.isEmpty
        let fieldsSnapshot = translateFields

        return AnnotationRenderer.renderCompositeImage(
            sourceCGImage: snapshot.cgImage,
            screenSizePoints: bounds.size,
            selectionLocalRect: sel,
            annotations: annotations,
            backingScale: snapshot.screen.backingScaleFactor,
            overlayDrawer: shouldDrawTranslation ? { size in
                InlineTranslationRenderer.drawFields(
                    fieldsSnapshot,
                    in: size,
                    comparingAllOriginal: false
                )
            } : nil
        )
    }

    private func finishWithCopy() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let image = exportFinalImage() else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            pb.setData(pngData, forType: .png)
            pb.setData(tiff, forType: .tiff)
        } else {
            pb.writeObjects([image])
        }
        AppState.shared.addHistory(image: image)
        onCloseRequested?(false)
        AppState.shared.showToast(tr("已复制到剪贴板，可直接 ⌘V 粘贴", "Copied to clipboard — press ⌘V to paste"))
    }

    private func finishWithPin() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let image = exportFinalImage() else { return }
        let appKitFrame = selectionOriginAppKit
        AppState.shared.addHistory(image: image)
        onCloseRequested?(false)
        PinWindowManager.shared.pinImage(image, atAppKitFrame: appKitFrame)
    }

    private func finishWithLongScreenshot() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let sel = selectionRect else { return }
        // 长截图首帧应使用干净原图（避免与后续滚动未翻译帧错位拼接）
        let initialImage = exportRawSelectionImage()
        let targetScreen = snapshot.screen
        onCloseRequested?(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            LongScreenshotManager.shared.start(
                screen: targetScreen,
                localSelectionRect: sel,
                initialImage: initialImage
            )
        }
    }

    private func finishWithScreenRecord() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let sel = selectionRect else { return }
        let targetScreen = snapshot.screen
        onCloseRequested?(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            ScreenRecorderManager.shared.startSession(
                screen: targetScreen,
                localSelectionRect: sel
            )
        }
    }

    // MARK: - 原位截图翻译（零大窗覆盖 + 字段多选/自由划词）

    private func toggleInlineTranslate() {
        guard selectionRect != nil else { return }
        if isTranslateActive {
            resetInlineTranslation(keepActive: false)
            showOrUpdateToolbar()
            needsDisplay = true
            return
        }

        commitActiveTextEditor()
        toolbarState.activeTool = nil
        selectedAnnotationIndex = nil
        toolbarState.hasSelectedAnnotation = false
        translateLanguage = AppState.shared.translationTargetLanguage
        toolbarState.translateLanguage = translateLanguage

        isTranslateActive = true
        syncToolbarTranslationState()
        showOrUpdateToolbar()
        DispatchQueue.main.async { [weak self] in
            self?.showOrUpdateToolbar()
        }
        startInlineTranslation(reuseOCR: false)
    }

    private func changeInlineTranslateLanguage(_ language: TranslationTargetLanguage) {
        guard isTranslateActive else { return }
        translateLanguage = language
        toolbarState.translateLanguage = language
        startInlineTranslation(reuseOCR: cachedTranslateOCRBlocks != nil && cachedTranslateSourceImage != nil)
    }

    private func toggleCompareOriginal() {
        guard isTranslateActive, !isTranslating, !translateFields.isEmpty else { return }
        isComparingOriginal.toggle()
        if isComparingOriginal {
            translationOverlayView?.clearTextSelections()
            translateSelection.setDraggedText("")
            restoreCanvasFirstResponderIfNeeded()
        }
        syncToolbarTranslationState()
        syncInlineTranslationOverlay()
        needsDisplay = true
    }

    private func clearInlineFieldSelection() {
        translationOverlayView?.clearTextSelections()
        translateSelection.clearAll()
        syncToolbarTranslationState()
        syncInlineTranslationOverlay()
    }

    private func copySelectedOrAllTranslatedText() {
        guard isTranslateActive, !isTranslating, !translateFields.isEmpty else { return }
        let payload = translateSelection.copyPayload(for: translateFields)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { return }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)

        if translateSelection.hasDraggedText {
            AppState.shared.showToast(tr("已复制划选文字到剪贴板", "Copied selected text"))
        } else {
            AppState.shared.showToast(tr("已复制译文到剪贴板", "Copied translation"))
        }
    }

    private func startInlineTranslation(reuseOCR: Bool) {
        activeTranslateTask?.cancel()
        translateRequestToken &+= 1
        let currentToken = translateRequestToken

        isTranslating = true
        isComparingOriginal = false
        translateSelection.clearAll()
        if !reuseOCR {
            translateFields = []
            cachedTranslateOCRBlocks = nil
            cachedTranslateSourceImage = nil
        }

        syncToolbarTranslationState()
        syncInlineTranslationOverlay()
        needsDisplay = true

        guard let sourceImage = (reuseOCR ? cachedTranslateSourceImage : nil) ?? exportRawSelectionImage() else {
            resetInlineTranslation(keepActive: false)
            toolbarState.showBottomTip(tr("无法获取选区画面，请重试", "Could not capture selection — retry"))
            return
        }
        cachedTranslateSourceImage = sourceImage
        let targetLang = translateLanguage

        activeTranslateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mergedBlocks: [MergedOCRBlock]
                if reuseOCR, let cached = self.cachedTranslateOCRBlocks {
                    mergedBlocks = cached
                } else {
                    let ocrResult = await OCRService.recognizeText(in: sourceImage)
                    try Task.checkCancellation()
                    let merged = InlineTranslationBlockMerger.mergeWithMetrics(blocks: ocrResult.blocks)
                    // 同层级单行字高归一化，让整排同级菜单/正文字号齐刷刷保持一致
                    let normalized = InlineTranslationLayoutNormalizer.normalizeLineHeights(merged)
                    self.cachedTranslateOCRBlocks = normalized
                    mergedBlocks = normalized
                }

                try Task.checkCancellation()
                guard self.translateRequestToken == currentToken, self.isTranslateActive else { return }

                let newFields: [InlineTranslatedField]
                if !mergedBlocks.isEmpty {
                    let sourceTexts = mergedBlocks.map(\.text)
                    let translated = try await AIService.translateBlocks(texts: sourceTexts, targetLanguage: targetLang)
                    try Task.checkCancellation()
                    guard self.translateRequestToken == currentToken, self.isTranslateActive else { return }

                    let bitmap = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil).map { NSBitmapImageRep(cgImage: $0) }
                    let allRects = mergedBlocks.map(\.normalizedTopLeftRect)
                    var built: [InlineTranslatedField] = []
                    for (idx, block) in mergedBlocks.enumerated() {
                        let dst = idx < translated.count ? translated[idx] : block.text
                        let style: InlineTranslationRenderer.SampledFieldStyle
                        let maxRightX: CGFloat
                        if let bitmap {
                            style = InlineTranslationRenderer.sampleStyle(
                                for: block.normalizedTopLeftRect,
                                imageSize: sourceImage.size,
                                bitmap: bitmap
                            )
                            maxRightX = InlineTranslationRenderer.safeMaxRightX(
                                for: block.normalizedTopLeftRect,
                                allBlocks: allRects,
                                backgroundColor: style.backgroundColor,
                                imageSize: sourceImage.size,
                                bitmap: bitmap
                            )
                        } else {
                            style = InlineTranslationRenderer.sampleStyle(for: block.normalizedTopLeftRect, in: sourceImage)
                            maxRightX = block.normalizedTopLeftRect.maxX
                        }
                        built.append(InlineTranslatedField(
                            sourceText: block.text,
                            translatedText: dst,
                            normalizedTopLeftRect: block.normalizedTopLeftRect,
                            normalizedLineHeight: block.normalizedLineHeight,
                            normalizedMaxRightX: maxRightX,
                            backgroundColor: style.backgroundColor,
                            textColor: style.textColor
                        ))
                    }
                    newFields = built
                } else {
                    // 视觉识图兜底（艺术字/模糊图或纯图片判空）
                    let direct = try await AIService.translateImageDirectly(image: sourceImage, targetLanguage: targetLang)
                    try Task.checkCancellation()
                    guard self.translateRequestToken == currentToken, self.isTranslateActive else { return }

                    let cleanDst = direct.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleanDst.isEmpty {
                        self.resetInlineTranslation(keepActive: false)
                        self.showOrUpdateToolbar()
                        self.toolbarState.showBottomTip(tr("未在选区内识别到文字", "No text detected in selection"))
                        self.needsDisplay = true
                        return
                    }
                    newFields = [
                        InlineTranslatedField(
                            sourceText: direct.sourceText,
                            translatedText: cleanDst,
                            normalizedTopLeftRect: nil
                        )
                    ]
                }

                self.translateFields = newFields
                self.isTranslating = false
                self.syncToolbarTranslationState()
                self.syncInlineTranslationOverlay()
                self.showOrUpdateToolbar()
                self.needsDisplay = true
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                guard self.translateRequestToken == currentToken else { return }
                self.resetInlineTranslation(keepActive: false)
                self.showOrUpdateToolbar()
                self.toolbarState.showBottomTip(error.localizedDescription)
                self.needsDisplay = true
            }
        }
    }

    private func resetInlineTranslation(keepActive: Bool) {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        translateRequestToken &+= 1
        isTranslateActive = keepActive
        isTranslating = false
        isComparingOriginal = false
        translateFields = []
        translateSelection.clearAll()
        cachedTranslateOCRBlocks = nil
        cachedTranslateSourceImage = nil
        toolbarState.isShowingLanguagePicker = false
        translationOverlayView?.clearTextSelections()
        translationOverlayView?.isHidden = true
        restoreCanvasFirstResponderIfNeeded()
        syncToolbarTranslationState()
    }

    private func syncToolbarTranslationState() {
        toolbarState.isTranslateActive = isTranslateActive
        toolbarState.isTranslating = isTranslating
        toolbarState.isComparingOriginal = isComparingOriginal
        toolbarState.translateLanguage = translateLanguage
        toolbarState.totalTranslateFieldCount = translateFields.count
        toolbarState.hasTranslatedTextSelection = translateSelection.hasDraggedText
    }

    private func syncInlineTranslationOverlay() {
        guard isTranslateActive, let sel = selectionRect else {
            translationOverlayView?.isHidden = true
            return
        }

        if translationOverlayView == nil {
            let overlay = InlineTranslationOverlayView(frame: sel)
            overlay.onDraggedSelectionChanged = { [weak self] _, text in
                guard let self else { return }
                self.translateSelection.setDraggedText(text)
                self.syncToolbarTranslationState()
            }
            overlay.onCopyShortcut = { [weak self] in
                self?.copy(nil)
            }
            overlay.shouldPassthroughPointInSuperview = { [weak self] pt in
                self?.shouldPassthroughTranslationOverlay(atCanvasPoint: pt) ?? false
            }
            overlay.onBeforeRemovingResponderViews = { [weak self] in
                self?.restoreCanvasFirstResponderIfNeeded()
            }
            addSubview(overlay)
            self.translationOverlayView = overlay
        }

        guard let overlay = translationOverlayView else { return }
        overlay.isHidden = false
        if overlay.frame != sel {
            overlay.frame = sel
        }

        let isAnnotating = (toolbarState.activeTool != nil && toolbarState.activeTool != .select)
        overlay.update(
            fields: translateFields,
            isLoading: isTranslating,
            isComparingAllOriginal: isComparingOriginal,
            isPassthroughForAnnotation: isAnnotating
        )

        ensureSubviewZOrder()
    }

    /// 当鼠标点击命中选区 8 个缩放锚点、当前选中标注的控制手柄、或压在译文之上的任意已有标注时，
    /// 让原位译文层透传事件给截图画布，彻底保障锚点缩放与已有标注的二次拖动/双击编辑不受遮挡
    private func shouldPassthroughTranslationOverlay(atCanvasPoint loc: CGPoint) -> Bool {
        guard let sel = selectionRect else { return true }
        if hitTestResizeHandle(at: loc, in: sel) != nil {
            return true
        }
        if let selIdx = selectedAnnotationIndex, annotations.indices.contains(selIdx) {
            let localInSel = CGPoint(x: loc.x - sel.origin.x, y: loc.y - sel.origin.y)
            if annotations[selIdx].hitTestHandle(localInSel) != nil {
                return true
            }
        }
        if hitTestAnnotation(atGlobalLocalPoint: loc, selection: sel) != nil {
            return true
        }
        return false
    }

    private func finishWithAskAI() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let image = exportFinalImage() else { return }
        let appKitFrame = selectionOriginAppKit
        AppState.shared.addHistory(image: image, summaryText: tr("截图问 AI", "Ask AI"))
        onCloseRequested?(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            SettingsWindowManager.shared.sendToBackIfVisible()
            AskAIWindowManager.shared.show(for: image, nearAppKitFrame: appKitFrame)
        }
    }

    private func finishWithSave() {
        guard let image = exportFinalImage() else { return }
        AppState.shared.addHistory(image: image)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let defaultName = "CutPro_\(formatter.string(from: Date())).png"

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = URL(fileURLWithPath: AppState.shared.saveDirectoryPath)
        panel.level = .screenSaver + 1

        if panel.runModal() == .OK, let url = panel.url,
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            activeTranslateTask?.cancel()
            activeTranslateTask = nil
            try? pngData.write(to: url)
            onCloseRequested?(false)
            AppState.shared.showToast(tr("已保存到 \(url.lastPathComponent)", "Saved to \(url.lastPathComponent)"))
        }
    }

    private func performOCRCopy() {
        activeTranslateTask?.cancel()
        activeTranslateTask = nil
        guard let image = exportFinalImage() else { return }
        let appKitFrame = selectionOriginAppKit
        AppState.shared.addHistory(image: image, summaryText: tr("OCR 取字", "OCR Extract"))
        onCloseRequested?(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            SettingsWindowManager.shared.sendToBackIfVisible()
            OCRWindowManager.shared.show(for: image, nearAppKitFrame: appKitFrame)
        }
    }
}
