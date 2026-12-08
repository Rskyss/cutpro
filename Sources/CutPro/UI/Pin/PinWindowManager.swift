import AppKit
import SwiftUI

/// 单张贴图的原生置顶悬浮窗口（支持滚轮缩放、拖拽移动、双击折叠、ESC 关闭、右键完整菜单）
final class PinPanel: NSPanel {
    let itemState: PinItemState
    var onClosePanel: ((UUID) -> Void)?
    var onToggleAllHide: (() -> Void)?

    private var hostingView: NSHostingView<PinWindowView>!
    private var lastAnchorTopY: CGFloat = 0

    init(state: PinItemState, initialOrigin: CGPoint) {
        self.itemState = state
        let initialWinSize = Self.panelSize(for: state)
        let rect = NSRect(origin: initialOrigin, size: initialWinSize)

        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .floating
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.hasShadow = false
        self.isMovableByWindowBackground = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.lastAnchorTopY = rect.maxY

        let view = PinWindowView(
            state: state,
            onSizeChanged: { [weak self] in self?.syncWindowFramePreservingTopLeft() },
            onTogglePassthrough: { [weak self] in self?.togglePassthrough() },
            onToggleCollapse: { [weak self] in self?.toggleCollapse() },
            onReannotate: { [weak self] in self?.reannotate() },
            onSaveImage: { [weak self] in self?.saveContent() },
            onCopyImage: { [weak self] in self?.copyContent() },
            onClose: { [weak self] in
                guard let self else { return }
                self.onClosePanel?(self.itemState.id)
            }
        )
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = host
        self.contentView = host
    }

    override var canBecomeKey: Bool { !itemState.isPassthrough }
    override var canBecomeMain: Bool { false }

    private static func panelSize(for state: PinItemState) -> CGSize {
        if state.isCollapsed {
            return CGSize(width: 210, height: 40)
        }
        let s = state.currentDisplaySize
        return CGSize(width: max(s.width, 390), height: s.height + 54)
    }

    func syncWindowFramePreservingTopLeft() {
        let topLeft = CGPoint(x: frame.minX, y: frame.maxY)
        let newSize = Self.panelSize(for: itemState)
        let newOrigin = CGPoint(x: topLeft.x, y: topLeft.y - newSize.height)
        setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: false)
    }

    func togglePassthrough() {
        itemState.isPassthrough.toggle()
        self.ignoresMouseEvents = itemState.isPassthrough
        if itemState.isPassthrough {
            let key = AppState.shared.passthroughShortcut.compactDisplayString
            AppState.shared.showToast("已开启鼠标穿透，按 \(key) 可随时退出")
        }
    }

    func setPassthrough(_ enabled: Bool) {
        itemState.isPassthrough = enabled
        self.ignoresMouseEvents = enabled
    }

    func toggleCollapse() {
        itemState.isCollapsed.toggle()
        syncWindowFramePreservingTopLeft()
    }

    override func scrollWheel(with event: NSEvent) {
        guard !itemState.isCollapsed, !itemState.isPassthrough else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.1 else { return }
        let factor: CGFloat = delta > 0 ? 0.04 : -0.04
        itemState.scale = max(0.5, min(2.4, itemState.scale + factor))
        syncWindowFramePreservingTopLeft()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            toggleCollapse()
            return
        }
        if !itemState.isPassthrough && !itemState.isOCRSelectionMode {
            performDrag(with: event)
            return
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onClosePanel?(itemState.id)
            return
        }
        if event.charactersIgnoringModifiers?.lowercased() == "e" {
            if !itemState.ocrBlocks.isEmpty {
                itemState.isOCRSelectionMode.toggle()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "复制内容", action: #selector(menuCopy), keyEquivalent: "c").target = self
        if case .image = itemState.content {
            menu.addItem(withTitle: "识别并复制全部文字 (OCR)", action: #selector(menuOCRAll), keyEquivalent: "").target = self
            menu.addItem(withTitle: itemState.isOCRSelectionMode ? "退出图上选字" : "开启图上选字 (E)", action: #selector(menuToggleOCRSelect), keyEquivalent: "").target = self
            menu.addItem(withTitle: "再标注", action: #selector(menuReannotate), keyEquivalent: "").target = self
            menu.addItem(withTitle: "保存为 PNG...", action: #selector(menuSave), keyEquivalent: "s").target = self
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: itemState.isCollapsed ? "展开原尺寸" : "折叠成缩略胶囊", action: #selector(menuCollapse), keyEquivalent: "").target = self
        menu.addItem(withTitle: itemState.opacity < 0.9 ? "恢复 100% 不透明" : "设为 60% 半透明对照", action: #selector(menuToggleOpacity), keyEquivalent: "").target = self
        let passKey = AppState.shared.passthroughShortcut.compactDisplayString
        menu.addItem(withTitle: "开启鼠标穿透 (\(passKey) 退出)", action: #selector(menuPassthrough), keyEquivalent: "").target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "关闭此贴图 (ESC)", action: #selector(menuClose), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: hostingView)
    }

    @objc private func menuCopy() { copyContent() }
    @objc private func menuSave() { saveContent() }
    @objc private func menuReannotate() { reannotate() }
    @objc private func menuCollapse() { toggleCollapse() }
    @objc private func menuPassthrough() { togglePassthrough() }
    @objc private func menuClose() { onClosePanel?(itemState.id) }

    @objc private func menuToggleOpacity() {
        itemState.opacity = itemState.opacity < 0.9 ? 1.0 : 0.60
    }

    @objc private func menuToggleOCRSelect() {
        itemState.isOCRSelectionMode.toggle()
    }

    @objc private func menuOCRAll() {
        guard case .image(let img) = itemState.content else { return }
        Task { @MainActor in
            let res = await OCRService.recognizeText(in: img)
            if res.fullText.isEmpty {
                AppState.shared.showToast("贴图内未识别到文字")
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(res.fullText, forType: .string)
                AppState.shared.showToast("已识别 \(res.blocks.count) 段文字并复制到剪贴板")
            }
        }
    }

    private func copyContent() {
        NSPasteboard.general.clearContents()
        switch itemState.content {
        case .image(let img):
            NSPasteboard.general.writeObjects([img])
            AppState.shared.showToast("贴图已复制到剪贴板")
        case .text(let str):
            NSPasteboard.general.setString(str, forType: .string)
            AppState.shared.showToast("文本已复制到剪贴板")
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
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
            AppState.shared.showToast("贴图已保存：\(url.lastPathComponent)")
        }
    }

    private func reannotate() {
        guard case .image(let img) = itemState.content else { return }
        onClosePanel?(itemState.id)
        CaptureSessionManager.shared.startReannotate(image: img)
    }
}

/// 全部桌面悬浮贴图统一调度器
@MainActor
final class PinWindowManager {
    static let shared = PinWindowManager()

    private var panels: [UUID: PinPanel] = [:]

    private init() {}

    /// 从截图原位或中心位置贴出图片
    func pinImage(_ image: NSImage, atAppKitFrame sourceFrame: CGRect? = nil) {
        let baseSize = clampDisplaySize(image.size)
        let state = PinItemState(content: .image(image), baseSize: baseSize)
        let origin: CGPoint
        if let f = sourceFrame {
            // 补偿底部悬停槽位高度 54pt，让贴图画面和刚截下的区域 1:1 严丝合缝重叠！
            origin = CGPoint(x: f.origin.x, y: f.origin.y - 54)
        } else {
            origin = centeredOrigin(forContentSize: baseSize, extraBottom: 54)
        }
        createAndShowPanel(state: state, origin: origin)
    }

    /// 贴出纯文字卡片贴图
    func pinText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let cardSize = CGSize(width: 320, height: 180)
        let state = PinItemState(content: .text(trimmed), baseSize: cardSize)
        let origin = centeredOrigin(forContentSize: cardSize, extraBottom: 54)
        createAndShowPanel(state: state, origin: origin)
    }

    /// 读取系统剪贴板并直接贴图（⌥T 触发）
    func pinFromClipboard() {
        let pb = NSPasteboard.general
        if let images = pb.readObjects(forClasses: [NSImage.self]) as? [NSImage], let firstImg = images.first {
            pinImage(firstImg)
            return
        }
        if let text = pb.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pinText(text)
            return
        }
        let pinKey = AppState.shared.pinShortcut.compactDisplayString
        AppState.shared.showToast("剪贴板里还没有图片或文字，可先截一张图或复制文字后按 \(pinKey)")
    }

    func exitAllPassthrough() {
        var exitedCount = 0
        for panel in panels.values where panel.itemState.isPassthrough {
            panel.setPassthrough(false)
            exitedCount += 1
        }
        if exitedCount > 0 {
            AppState.shared.showToast("已退出 \(exitedCount) 张贴图的鼠标穿透")
        } else {
            AppState.shared.showToast("当前没有处于穿透状态的贴图")
        }
    }

    func toggleAllPinsVisibility() {
        guard !panels.isEmpty else { return }
        AppState.shared.arePinsHidden.toggle()
        let hidden = AppState.shared.arePinsHidden
        for panel in panels.values {
            if hidden {
                panel.orderOut(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
        AppState.shared.showToast(hidden ? "已隐藏全部桌面贴图" : "已恢复全部桌面贴图")
    }

    private func createAndShowPanel(state: PinItemState, origin: CGPoint) {
        let panel = PinPanel(state: state, initialOrigin: origin)
        panel.onClosePanel = { [weak self] id in
            self?.closePanel(id: id)
        }
        panels[state.id] = panel
        AppState.shared.activePinCount = panels.count
        AppState.shared.arePinsHidden = false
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
        var w = max(raw.width, 80)
        var h = max(raw.height, 48)
        if w > maxW || h > maxH {
            let ratio = min(maxW / w, maxH / h)
            w *= ratio
            h *= ratio
        }
        return CGSize(width: w.rounded(), height: h.rounded())
    }

    private func centeredOrigin(forContentSize size: CGSize, extraBottom: CGFloat) -> CGPoint {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let target = screen else { return CGPoint(x: 200, y: 200) }
        let offset = CGFloat(panels.count % 5) * 22
        let w = max(size.width, 390)
        let x = target.frame.midX - w / 2 + offset
        let y = target.frame.midY - (size.height + extraBottom) / 2 - offset
        return CGPoint(x: x, y: y)
    }
}
