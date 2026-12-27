import AppKit
import SwiftUI

/// 单张贴图的原生置顶悬浮窗口（尺寸严格紧贴图片、无隐形占位、系统原生阴影、滚轮缩放、⌥+滚轮调透明、双击即关）
final class PinPanel: NSPanel {
    let itemState: PinItemState
    var onClosePanel: ((UUID) -> Void)?
    var onCloseAllPanels: (() -> Void)?

    private var hostingView: NSHostingView<PinWindowView>!

    init(state: PinItemState, initialOrigin: CGPoint) {
        self.itemState = state
        let initialSize = state.currentDisplaySize
        let rect = NSRect(origin: initialOrigin, size: initialSize)

        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.appearance = NSAppearance(named: .darkAqua)
        self.level = .floating
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.hasShadow = true
        // 严禁开启 isMovableByWindowBackground（macOS 27 下与 NSHostingView 冲突会导致闪退）
        self.isMovableByWindowBackground = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = PinWindowView(
            state: state,
            onRotate: { [weak self] in self?.rotateClockwise() },
            onToggleOpacity: { [weak self] in self?.toggleHalfOpacity() },
            onOpenOCR: { [weak self] in self?.openOCRWindow() },
            onCopy: { [weak self] in self?.copyContent() },
            onClose: { [weak self] in
                guard let self else { return }
                self.onClosePanel?(self.itemState.id)
            },
            onRightClick: { [weak self] event, anchorView in
                self?.showContextMenu(with: event, for: anchorView)
            }
        )
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = host
        self.contentView = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 以窗口当前中心为锚点平滑更新尺寸，缩放/旋转时画面稳稳居中不乱飘
    func syncWindowFramePreservingCenter() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let newSize = itemState.currentDisplaySize
        let newOrigin = CGPoint(
            x: (center.x - newSize.width / 2).rounded(),
            y: (center.y - newSize.height / 2).rounded()
        )
        setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: false)
        invalidateShadow()
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.1 else { return }

        // 按住 Option + 滚轮：丝滑无级调透明度
        if event.modifierFlags.contains(.option) {
            let step: Double = delta > 0 ? 0.05 : -0.05
            itemState.opacity = max(0.25, min(1.0, itemState.opacity + step))
            let pct = Int((itemState.opacity * 100).rounded())
            itemState.flashBadge(tr("透明度 \(pct)%", "Opacity \(pct)%"))
            return
        }

        if itemState.isScrollableLongPin {
            // 超长卷轴贴图：⌘+滚轮调整阅读视口大小，直接滚轮留给内部滚动容器上下看全图
            if event.modifierFlags.contains(.command) {
                let factor: CGFloat = delta > 0 ? 1.06 : (1.0 / 1.06)
                let heightCapScale = 1_100.0 / max(itemState.baseSize.height, 1)
                let effectiveMax = min(itemState.maxScale, heightCapScale)
                itemState.scale = max(0.5, min(effectiveMax, itemState.scale * factor))
                syncWindowFramePreservingCenter()
                itemState.flashBadge("\(Int((itemState.scale * 100).rounded()))%")
            } else {
                super.scrollWheel(with: event)
            }
            return
        }

        // 普通贴图默认直接滚轮：按比例平滑缩放（最高不超过安全纹理上限）
        let factor: CGFloat = delta > 0 ? 1.08 : (1.0 / 1.08)
        itemState.scale = max(0.25, min(itemState.maxScale, itemState.scale * factor))
        syncWindowFramePreservingCenter()
        itemState.flashBadge("\(Int((itemState.scale * 100).rounded()))%")
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape 关闭
            onClosePanel?(itemState.id)
            return
        }
        super.keyDown(with: event)
    }

    override func performClose(_ sender: Any?) {
        onClosePanel?(itemState.id)
    }

    @objc func copy(_ sender: Any?) {
        copyContent()
    }

    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(with: event, for: hostingView)
    }

    private func showContextMenu(with event: NSEvent, for anchorView: NSView) {
        let menu = NSMenu()
        let copyTitle: String
        if case .text = itemState.content {
            copyTitle = tr("复制文字", "Copy Text")
        } else {
            copyTitle = tr("复制图片", "Copy Image")
        }
        menu.addItem(withTitle: copyTitle, action: #selector(menuCopy), keyEquivalent: "").target = self
        if case .image = itemState.content {
            menu.addItem(withTitle: tr("提取文字 (OCR)", "Extract Text (OCR)"), action: #selector(menuOpenOCR), keyEquivalent: "").target = self
            menu.addItem(withTitle: tr("保存为 PNG…", "Save as PNG…"), action: #selector(menuSave), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(
            withTitle: itemState.opacity < 0.9 ? tr("恢复 100% 不透明", "Restore 100% Opacity") : tr("切换 60% 半透明对照", "Switch to 60% Opacity"),
            action: #selector(menuToggleOpacity),
            keyEquivalent: ""
        ).target = self
        if case .image = itemState.content, !itemState.isScrollableLongPin {
            menu.addItem(withTitle: tr("顺时针旋转 90°", "Rotate 90° Clockwise"), action: #selector(menuRotate), keyEquivalent: "").target = self
        }
        if abs(itemState.scale - 1.0) > 0.02 || itemState.rotationDegrees != 0 {
            menu.addItem(withTitle: tr("还原原始尺寸", "Reset Size & Rotation"), action: #selector(menuResetTransform), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: tr("关闭此贴图（双击 / ESC）", "Close Pin (Double-click / ESC)"), action: #selector(menuClose), keyEquivalent: "").target = self
        if AppState.shared.activePinCount > 1 {
            menu.addItem(withTitle: tr("关闭全部贴图", "Close All Pins"), action: #selector(menuCloseAll), keyEquivalent: "").target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: anchorView)
    }

    private func rotateClockwise() {
        itemState.rotationDegrees = (itemState.rotationDegrees + 90) % 360
        syncWindowFramePreservingCenter()
    }

    private func toggleHalfOpacity() {
        itemState.opacity = itemState.opacity < 0.9 ? 1.0 : 0.60
        let pct = Int((itemState.opacity * 100).rounded())
        itemState.flashBadge(tr("透明度 \(pct)%", "Opacity \(pct)%"))
    }

    private func openOCRWindow() {
        guard case .image(let img) = itemState.content else { return }
        OCRWindowManager.shared.show(for: img, nearAppKitFrame: frame)
    }

    private func copyContent() {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch itemState.content {
        case .image(let img):
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let pngData = LosslessPNGEncoder.encode(cg) {
                pb.setData(pngData, forType: .png)
            } else {
                pb.writeObjects([img])
            }
            AppState.shared.showToast(tr("贴图已无损复制到剪贴板", "Pinned image copied"))
        case .text(let str):
            pb.setString(str, forType: .string)
            AppState.shared.showToast(tr("文本已复制到剪贴板", "Text copied to clipboard"))
        }
    }

    private func saveContent() {
        guard case .image(let img) = itemState.content else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "CutPro_Pin_\(formatter.string(from: Date())).png"
        panel.directoryURL = URL(fileURLWithPath: AppState.shared.saveDirectoryPath)
        panel.level = .floating + 2
        if panel.runModal() == .OK, let url = panel.url,
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let png = LosslessPNGEncoder.encode(cg) {
            try? png.write(to: url)
            AppState.shared.showToast(tr("贴图已保存：\(url.lastPathComponent)", "Saved pin: \(url.lastPathComponent)"))
        }
    }

    @objc private func menuCopy() { copyContent() }
    @objc private func menuOpenOCR() { openOCRWindow() }
    @objc private func menuSave() { saveContent() }
    @objc private func menuToggleOpacity() { toggleHalfOpacity() }
    @objc private func menuRotate() { rotateClockwise() }
    @objc private func menuClose() { onClosePanel?(itemState.id) }
    @objc private func menuCloseAll() { onCloseAllPanels?() }

    @objc private func menuResetTransform() {
        itemState.scale = 1.0
        itemState.rotationDegrees = 0
        syncWindowFramePreservingCenter()
        itemState.flashBadge("100%")
    }
}

/// 全部桌面悬浮贴图统一调度器
@MainActor
final class PinWindowManager {
    static let shared = PinWindowManager()

    private var panels: [UUID: PinPanel] = [:]

    private init() {}

    /// 从截图原位或屏幕居中位置 1:1 严丝合缝贴出图片（超长卷轴自动开启舒适滚动阅读视口）
    func pinImage(_ image: NSImage, atAppKitFrame sourceFrame: CGRect? = nil) {
        let raw = image.size
        let isLongScroll = PinItemState.shouldUseScrollableLongPin(for: raw)
        let baseSize: CGSize
        let origin: CGPoint
        if isLongScroll {
            let w = min(max(raw.width, 240), 500).rounded()
            let h = min(raw.height, 660).rounded()
            baseSize = CGSize(width: w, height: h)
            origin = centeredOrigin(forContentSize: baseSize)
        } else if let f = sourceFrame, f.width >= 20, f.height >= 20 {
            baseSize = CGSize(width: max(24, f.width.rounded()), height: max(24, f.height.rounded()))
            origin = CGPoint(x: f.origin.x.rounded(), y: f.origin.y.rounded())
        } else {
            baseSize = clampDisplaySize(raw)
            origin = centeredOrigin(forContentSize: baseSize)
        }
        let state = PinItemState(content: .image(image), baseSize: baseSize, isScrollableLongPin: isLongScroll)
        createAndShowPanel(state: state, origin: origin)
    }

    /// 贴出纯文字卡片贴图
    func pinText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let cardSize = CGSize(width: 320, height: 180)
        let state = PinItemState(content: .text(trimmed), baseSize: cardSize)
        let origin = centeredOrigin(forContentSize: cardSize)
        createAndShowPanel(state: state, origin: origin)
    }

    func closeAllPanels() {
        for panel in panels.values {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        AppState.shared.activePinCount = 0
    }

    private func createAndShowPanel(state: PinItemState, origin: CGPoint) {
        let panel = PinPanel(state: state, initialOrigin: origin)
        panel.onClosePanel = { [weak self] id in
            self?.closePanel(id: id)
        }
        panel.onCloseAllPanels = { [weak self] in
            self?.closeAllPanels()
        }
        panels[state.id] = panel
        AppState.shared.activePinCount = panels.count
        AppState.shared.arePinsHidden = false
        SettingsWindowManager.shared.sendToBackIfVisible()
        panel.makeKeyAndOrderFront(nil)
    }

    private func closePanel(id: UUID) {
        if let panel = panels.removeValue(forKey: id) {
            panel.orderOut(nil)
            panel.close()
        }
        AppState.shared.activePinCount = panels.count
    }

    private func clampDisplaySize(_ raw: CGSize) -> CGSize {
        let maxW: CGFloat = 900
        let maxH: CGFloat = 680
        var w = max(raw.width, 1)
        var h = max(raw.height, 1)
        if w > maxW || h > maxH {
            let ratio = min(maxW / w, maxH / h)
            w *= ratio
            h *= ratio
        }
        return CGSize(width: max(1, w.rounded()), height: max(1, h.rounded()))
    }

    private func centeredOrigin(forContentSize size: CGSize) -> CGPoint {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let target = screen else { return CGPoint(x: 200, y: 200) }
        let offset = CGFloat(panels.count % 5) * 22
        let x = target.frame.midX - size.width / 2 + offset
        let y = target.frame.midY - size.height / 2 - offset
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}
