import AppKit
import QuartzCore

/// 支持「鼠标直接拖选/双击划词 + ⌘A/⌘C 局部复制」的透明只读文本视图
private final class SelectableFieldTextView: NSTextView {
    let fieldID: UUID
    var onDraggedSelectionChanged: ((UUID, String) -> Void)?
    var onCopyShortcut: (() -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        self.fieldID = UUID()
        super.init(frame: frameRect, textContainer: container)
        configureCommonProperties(width: frameRect.width)
    }

    init(frame: NSRect, fieldID: UUID) {
        self.fieldID = fieldID
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: max(8, frame.width), height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        super.init(frame: frame, textContainer: container)
        configureCommonProperties(width: frame.width)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureCommonProperties(width: CGFloat) {
        self.isEditable = false
        self.isSelectable = true
        self.isRichText = false
        self.drawsBackground = false
        self.focusRingType = .none
        self.isVerticallyResizable = false
        self.isHorizontallyResizable = false
        self.minSize = .zero
        self.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        self.textContainerInset = .zero
        self.textContainer?.lineFragmentPadding = 0
        self.textContainer?.lineBreakMode = .byWordWrapping
        self.textContainer?.widthTracksTextView = true
        self.textContainer?.heightTracksTextView = false
        self.textContainer?.containerSize = NSSize(width: max(8, width), height: .greatestFiniteMagnitude)
        self.selectedTextAttributes = [
            .backgroundColor: AppState.shared.theme.primaryNSColor.withAlphaComponent(0.36)
        ]
    }

    override var acceptsFirstResponder: Bool { true }

    /// 确保即使未拖选字符，主菜单「编辑 → 复制 (⌘C)」也不会被 NSTextView 默认校验禁用
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.copy(_:)) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func mouseDown(with event: NSEvent) {
        // 交由系统原生处理拖拽划词与双击选词；纯单击则清空划选，无多余整块选框
        super.mouseDown(with: event)
        let currentSelection = selectedSubstring()
        onDraggedSelectionChanged?(fieldID, currentSelection)
    }

    override func selectAll(_ sender: Any?) {
        super.selectAll(sender)
        onDraggedSelectionChanged?(fieldID, selectedSubstring())
    }

    override func copy(_ sender: Any?) {
        onCopyShortcut?()
    }

    override func keyDown(with event: NSEvent) {
        // 只读译文视图不吞掉截图画布快捷键（ESC、回车、方向键、⌘S/⌘Z、单键切标注工具等）
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.contains(.command) && chars == "c" {
            onCopyShortcut?()
            return
        }
        if flags.contains(.command) && chars == "a" {
            selectAll(nil)
            return
        }
        nextResponder?.keyDown(with: event)
    }

    func clearTextHighlight() {
        if selectedRange().length > 0 {
            setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    private func selectedSubstring() -> String {
        let r = selectedRange()
        guard r.length > 0 else { return "" }
        let ns = string as NSString
        guard r.location + r.length <= ns.length else { return "" }
        return ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 单个原位覆盖译文块（100% 不透明实底抹平原文，按原图单行字号锚定排版，直接支持原生划词复制）
private final class InlineFieldBlockView: NSView {
    let field: InlineTranslatedField
    let textView: SelectableFieldTextView
    private var selectionHeight: CGFloat
    private var lastTypographySize: CGSize = .zero

    init(frame: NSRect, field: InlineTranslatedField, selectionHeight: CGFloat) {
        self.field = field
        self.selectionHeight = selectionHeight
        self.textView = SelectableFieldTextView(
            frame: CGRect(origin: .zero, size: frame.size).insetBy(dx: 4, dy: 2),
            fieldID: field.id
        )
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.cornerRadius = 4
        self.layer?.masksToBounds = true
        addSubview(textView)
        configureTypographyIfNeeded(force: true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let contentFrame = bounds.insetBy(dx: 4, dy: 2)
        if textView.frame != contentFrame {
            textView.frame = contentFrame
        }
        configureTypographyIfNeeded(force: false)
    }

    func updateBrandAccent(_ brandColor: NSColor) {
        textView.selectedTextAttributes = [
            .backgroundColor: brandColor.withAlphaComponent(0.36)
        ]
    }

    func updateSelectionHeight(_ height: CGFloat) {
        if abs(selectionHeight - height) > 0.5 {
            selectionHeight = height
            configureTypographyIfNeeded(force: true)
        }
    }

    private func configureTypographyIfNeeded(force: Bool) {
        guard force || lastTypographySize != bounds.size else { return }
        lastTypographySize = bounds.size

        // 与 InlineTranslationRenderer.drawFields 的 box.insetBy(dx: 4, dy: 2) 及单行字高锚定保持 1:1 严格一致
        let insetW = max(8, bounds.width - 8)
        let insetH = max(10, bounds.height - 4)
        textView.textContainer?.containerSize = NSSize(width: insetW, height: .greatestFiniteMagnitude)

        let preferredLineH: CGFloat? = field.normalizedLineHeight > 0
            ? field.normalizedLineHeight * selectionHeight
            : nil
        let fontSize = InlineTranslationRenderer.fittedFontSize(
            for: field.translatedText,
            in: CGSize(width: insetW, height: insetH),
            preferredLineHeight: preferredLineH
        )
        let paragraph = InlineTranslationRenderer.makeParagraphStyle()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: field.textColor,
            .paragraphStyle: paragraph
        ]
        let savedSelection = textView.selectedRange()
        let attributed = NSAttributedString(string: field.translatedText, attributes: attrs)
        textView.textStorage?.setAttributedString(attributed)
        if savedSelection.length > 0 && savedSelection.location + savedSelection.length <= attributed.length {
            textView.setSelectedRange(savedSelection)
        }

        let measured = (field.translatedText as NSString).boundingRect(
            with: NSSize(width: insetW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let verticalInset = max(0, (textView.bounds.height - measured.height) / 2)
        textView.textContainerInset = NSSize(width: 0, height: verticalInset)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // 100% 不透明实底采色，彻底消除底层原文残影
        field.backgroundColor.withAlphaComponent(1.0).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    }
}

/// 贴合截图选区的原位翻译覆盖层（无中央加载遮挡 + 实底原位译文 + 鼠标直接划词复制）
@MainActor
final class InlineTranslationOverlayView: NSView {
    var onDraggedSelectionChanged: ((UUID, String) -> Void)?
    var onCopyShortcut: (() -> Void)?
    /// 当点位命中上层 8 锚点、已选标注手柄或已有标注时返回 true，让事件精准透传给截图画布
    var shouldPassthroughPointInSuperview: ((CGPoint) -> Bool)?
    /// 移除或隐藏译文子视图前回调，通知画布主动收回 firstResponder，避免键盘快捷键失效
    var onBeforeRemovingResponderViews: (() -> Void)?

    private var fields: [InlineTranslatedField] = []
    private var isLoading = false
    private var isComparingAllOriginal = false
    private var isPassthroughForAnnotation = false
    private var fieldViews: [UUID: InlineFieldBlockView] = [:]
    private var fallbackCardView: NSView?
    private var fallbackTextView: SelectableFieldTextView?

    /// 极淡不遮字扫光层（仅在翻译加载中运行，绝不模糊原文、绝不放中央文字胶囊）
    private var scanLayer: CAGradientLayer?
    private var lastScanBoundsSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        if isLoading || isComparingAllOriginal || isPassthroughForAnnotation {
            return nil
        }
        if shouldPassthroughPointInSuperview?(point) == true {
            return nil
        }
        let hit = super.hitTest(point)
        if hit === self {
            return nil
        }
        return hit
    }

    /// 供画布光标管理器判断当前鼠标是否正位于可划词的译文上（显示 I-Beam 光标）
    func containsInteractiveField(atPointInSuperview point: CGPoint) -> Bool {
        guard !isHidden, !isLoading, !isComparingAllOriginal, !isPassthroughForAnnotation else { return false }
        let local = convert(point, from: superview)
        for (_, view) in fieldViews where !view.isHidden && view.frame.contains(local) {
            return true
        }
        if let card = fallbackCardView, !card.isHidden, card.frame.contains(local) {
            return true
        }
        return false
    }

    func update(
        fields: [InlineTranslatedField],
        isLoading: Bool,
        isComparingAllOriginal: Bool,
        isPassthroughForAnnotation: Bool
    ) {
        let fieldsChanged = (self.fields != fields)
        let hideContent = isLoading || isComparingAllOriginal
        if fieldsChanged || hideContent {
            onBeforeRemovingResponderViews?()
        }

        self.fields = fields
        self.isLoading = isLoading
        self.isComparingAllOriginal = isComparingAllOriginal
        self.isPassthroughForAnnotation = isPassthroughForAnnotation

        updateScanAnimation(active: isLoading)

        if fieldsChanged {
            rebuildFieldViews()
        }

        for (_, view) in fieldViews {
            view.isHidden = hideContent
        }
        fallbackCardView?.isHidden = hideContent

        if !hideContent {
            let brandColor = AppState.shared.theme.primaryNSColor
            for (_, view) in fieldViews {
                view.updateBrandAccent(brandColor)
            }
        }
    }

    func clearTextSelections(exceptFieldID: UUID? = nil) {
        for (id, view) in fieldViews where id != exceptFieldID {
            view.textView.clearTextHighlight()
        }
        if let fb = fallbackTextView, fb.fieldID != exceptFieldID {
            fb.clearTextHighlight()
        }
    }

    override func layout() {
        super.layout()
        layoutFieldViews()
        updateScanLayerGeometry()
    }

    private func rebuildFieldViews() {
        onBeforeRemovingResponderViews?()
        for (_, view) in fieldViews {
            view.removeFromSuperview()
        }
        fieldViews.removeAll()
        fallbackCardView?.removeFromSuperview()
        fallbackCardView = nil
        fallbackTextView = nil

        let located = fields.filter { $0.normalizedTopLeftRect != nil }
        if !located.isEmpty {
            for field in located {
                let rect = fieldFrame(for: field)
                guard rect.width >= 10, rect.height >= 10 else { continue }

                let blockView = InlineFieldBlockView(frame: rect, field: field, selectionHeight: bounds.height)
                blockView.textView.onDraggedSelectionChanged = { [weak self] id, text in
                    // 无论在另一字段划词还是单击取消，一律清空其余字段的旧划选高亮
                    self?.clearTextSelections(exceptFieldID: id)
                    self?.onDraggedSelectionChanged?(id, text)
                }
                blockView.textView.onCopyShortcut = { [weak self] in
                    self?.onCopyShortcut?()
                }
                addSubview(blockView)
                fieldViews[field.id] = blockView
            }
        } else if let fallback = fields.first {
            buildFallbackCard(for: fallback)
        }
        layoutFieldViews()
    }

    private func buildFallbackCard(for field: InlineTranslatedField) {
        let cardRect = InlineTranslationRenderer.fallbackCardRect(for: field.translatedText, in: bounds.size)
        let card = NSView(frame: cardRect)
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(srgbRed: 0x16/255, green: 0x17/255, blue: 0x1B/255, alpha: 0.92).cgColor
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let scroll = NSScrollView(frame: card.bounds)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]

        let tv = SelectableFieldTextView(frame: card.bounds, fieldID: field.id)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 12, height: 9)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95),
            .paragraphStyle: InlineTranslationRenderer.makeParagraphStyle()
        ]
        tv.textStorage?.setAttributedString(NSAttributedString(string: field.translatedText, attributes: attrs))
        tv.onDraggedSelectionChanged = { [weak self] id, text in
            self?.onDraggedSelectionChanged?(id, text)
        }
        tv.onCopyShortcut = { [weak self] in
            self?.onCopyShortcut?()
        }

        scroll.documentView = tv
        card.addSubview(scroll)
        addSubview(card)

        self.fallbackCardView = card
        self.fallbackTextView = tv
    }

    private func layoutFieldViews() {
        for field in fields {
            if let view = fieldViews[field.id] {
                let targetFrame = fieldFrame(for: field)
                if view.frame != targetFrame {
                    view.frame = targetFrame
                }
                view.updateSelectionHeight(bounds.height)
            }
        }
        if let card = fallbackCardView, let fallback = fields.first {
            let cardRect = InlineTranslationRenderer.fallbackCardRect(for: fallback.translatedText, in: bounds.size)
            card.frame = cardRect
            if let scroll = card.subviews.first as? NSScrollView, let tv = fallbackTextView {
                scroll.frame = card.bounds
                let textW = max(20, card.bounds.width - 24)
                tv.textContainer?.containerSize = NSSize(width: textW, height: .greatestFiniteMagnitude)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                    .paragraphStyle: InlineTranslationRenderer.makeParagraphStyle()
                ]
                let measured = (fallback.translatedText as NSString).boundingRect(
                    with: NSSize(width: textW, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs
                )
                tv.frame = CGRect(x: 0, y: 0, width: card.bounds.width, height: max(card.bounds.height, measured.height + 20))
            }
        }
    }

    private func fieldFrame(for field: InlineTranslatedField) -> CGRect {
        InlineTranslationRenderer.resolvedBoxRect(for: field, in: bounds.size).integral
    }

    private func updateScanAnimation(active: Bool) {
        if active {
            if scanLayer == nil {
                let grad = CAGradientLayer()
                let accent = AppState.shared.theme.primaryNSColor
                grad.colors = [
                    accent.withAlphaComponent(0.0).cgColor,
                    accent.withAlphaComponent(0.22).cgColor,
                    accent.withAlphaComponent(0.0).cgColor
                ]
                grad.locations = [0.0, 0.5, 1.0]
                grad.startPoint = CGPoint(x: 0.5, y: 1.0)
                grad.endPoint = CGPoint(x: 0.5, y: 0.0)
                layer?.addSublayer(grad)
                scanLayer = grad
                lastScanBoundsSize = .zero
            }
            updateScanLayerGeometry()
        } else {
            scanLayer?.removeAllAnimations()
            scanLayer?.removeFromSuperlayer()
            scanLayer = nil
            lastScanBoundsSize = .zero
        }
    }

    private func updateScanLayerGeometry() {
        guard let grad = scanLayer else { return }
        guard bounds.size != lastScanBoundsSize || grad.animation(forKey: "scanMove") == nil else { return }
        lastScanBoundsSize = bounds.size

        let bandH = min(56, max(24, bounds.height * 0.28))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grad.removeAnimation(forKey: "scanMove")
        grad.frame = CGRect(x: 0, y: bounds.height, width: bounds.width, height: bandH)
        CATransaction.commit()

        let anim = CABasicAnimation(keyPath: "position.y")
        anim.fromValue = bounds.height + bandH / 2
        anim.toValue = -bandH / 2
        anim.duration = 1.15
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        grad.add(anim, forKey: "scanMove")
    }
}

/// 透明前景渲染视图：绘制矢量标注 + 选区边框/8 锚点/顶部尺寸与状态胶囊/像素放大镜，
/// 确保它们永远位于原位译文层之上且不拦截任何鼠标事件
final class CaptureAnnotationOverlayView: NSView {
    var drawForegroundHandler: ((NSRect) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawForegroundHandler?(dirtyRect)
    }
}
