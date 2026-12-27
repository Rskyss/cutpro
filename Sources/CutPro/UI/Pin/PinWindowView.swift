import AppKit
import SwiftUI

/// 超长贴图的安全分块（每块高 <= 4,096px，彻底规避苹果显卡 16,384px 单图纹理上限崩溃）
struct PinImageTile: Identifiable {
    let id = UUID()
    let image: NSImage
    let heightRatio: CGFloat
}

/// 单张桌面贴图的极简响应式状态控制器
@MainActor
final class PinItemState: ObservableObject {
    let id = UUID()
    let content: PinContent
    let baseSize: CGSize
    let isScrollableLongPin: Bool
    let imageTiles: [PinImageTile]
    let totalImageAspectRatio: CGFloat
    let maxScale: CGFloat

    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
    @Published var rotationDegrees: Int = 0
    @Published var isHovered: Bool = false
    /// 滚轮缩放或调透明度时短暂展示的角落反馈标签（如 "120%" / "透明度 60%"）
    @Published var transientBadge: String? = nil

    private var badgeHideWorkItem: DispatchWorkItem?

    static func shouldUseScrollableLongPin(for imageSize: CGSize) -> Bool {
        imageSize.height > 1_400 && (imageSize.height / max(imageSize.width, 1)) > 2.8
    }

    init(content: PinContent, baseSize: CGSize, isScrollableLongPin: Bool = false) {
        self.content = content
        self.baseSize = baseSize
        self.isScrollableLongPin = isScrollableLongPin

        if case .image(let img) = content {
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let aspect = CGFloat(cg.height) / max(1, CGFloat(cg.width))
                self.totalImageAspectRatio = aspect

                if isScrollableLongPin {
                    // 若极端超宽则先限制宽度 <= 4,096，确保任何单块纹理绝对 <= 4,096px
                    let finalCG: CGImage
                    if cg.width > 4_096,
                       let resized = LosslessPNGEncoder.resize(
                           cg,
                           targetWidth: 4_096,
                           targetHeight: max(1, Int((4_096.0 * Double(cg.height) / Double(cg.width)).rounded())),
                           quality: .high
                       ) {
                        finalCG = resized
                    } else {
                        finalCG = cg
                    }

                    let tileMaxH = 4_096
                    let totalH = max(1, finalCG.height)
                    var tiles: [PinImageTile] = []
                    var offsetY = 0
                    while offsetY < finalCG.height {
                        let h = min(tileMaxH, finalCG.height - offsetY)
                        if let sliceCG = finalCG.cropping(to: CGRect(x: 0, y: offsetY, width: finalCG.width, height: h)) {
                            let tileImg = NSImage(
                                cgImage: sliceCG,
                                size: NSSize(width: sliceCG.width, height: sliceCG.height)
                            )
                            tiles.append(PinImageTile(
                                image: tileImg,
                                heightRatio: CGFloat(h) / CGFloat(totalH)
                            ))
                        }
                        offsetY += h
                    }
                    self.imageTiles = tiles
                    self.maxScale = 1.8
                } else {
                    if cg.width > 8_192 || cg.height > 8_192 {
                        let safeCG = LosslessPNGEncoder.downscale(cg, maxPixelDimension: 8_192)
                        let safeImg = NSImage(cgImage: safeCG, size: baseSize)
                        self.imageTiles = [PinImageTile(image: safeImg, heightRatio: 1.0)]
                    } else {
                        self.imageTiles = []
                    }
                    let safeCap = min(3.0, 6_000.0 / max(baseSize.width, baseSize.height, 1))
                    self.maxScale = max(1.0, safeCap)
                }
            } else {
                self.totalImageAspectRatio = baseSize.height / max(1, baseSize.width)
                self.imageTiles = []
                self.maxScale = 3.0
            }
        } else {
            self.totalImageAspectRatio = baseSize.height / max(1, baseSize.width)
            self.imageTiles = []
            self.maxScale = 3.0
        }
    }

    var currentDisplaySize: CGSize {
        let rotated = (rotationDegrees % 180 != 0)
        let w = (rotated ? baseSize.height : baseSize.width) * scale
        let h = (rotated ? baseSize.width : baseSize.height) * scale
        return CGSize(width: max(24, w.rounded()), height: max(24, h.rounded()))
    }

    func flashBadge(_ text: String, duration: TimeInterval = 0.9) {
        badgeHideWorkItem?.cancel()
        transientBadge = text
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.18)) {
                self?.transientBadge = nil
            }
        }
        badgeHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

/// 超长卷轴贴图专用原生滚动容器（按可见块按需绘制、严格 0 白缝、支持按住任意处拖窗/双击关闭/⌥或⌘滚轮转发）
private struct LongPinScrollContainerView: NSViewRepresentable {
    let tiles: [PinImageTile]
    let contentWidth: CGFloat
    let totalAspectRatio: CGFloat
    let onDoubleClick: () -> Void
    let onRightClick: (NSEvent, NSView) -> Void

    func makeNSView(context: Context) -> LongPinNSScrollView {
        let scrollView = LongPinNSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .automatic

        let docView = TiledDocumentView()
        docView.tiles = tiles
        docView.totalAspectRatio = totalAspectRatio
        docView.onDoubleClick = onDoubleClick
        docView.onRightClick = onRightClick
        let totalH = max(1, (contentWidth * totalAspectRatio).rounded())
        docView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: totalH)

        scrollView.documentView = docView
        return scrollView
    }

    func updateNSView(_ scrollView: LongPinNSScrollView, context: Context) {
        guard let docView = scrollView.documentView as? TiledDocumentView else { return }
        docView.onDoubleClick = onDoubleClick
        docView.onRightClick = onRightClick

        let newWidth = max(1, contentWidth)
        let newHeight = max(1, (newWidth * totalAspectRatio).rounded())
        let sizeChanged = abs(docView.frame.width - newWidth) > 0.5 || abs(docView.frame.height - newHeight) > 0.5
        let tilesChanged = docView.tiles.count != tiles.count || docView.tiles.first?.id != tiles.first?.id

        if tilesChanged {
            docView.tiles = tiles
            docView.totalAspectRatio = totalAspectRatio
        }
        if sizeChanged {
            let oldMaxScroll = max(1, docView.frame.height - scrollView.contentView.bounds.height)
            let oldProgress = scrollView.contentView.bounds.origin.y / oldMaxScroll
            docView.frame = NSRect(x: 0, y: 0, width: newWidth, height: newHeight)
            let newMaxScroll = max(0, newHeight - scrollView.contentView.bounds.height)
            let targetY = min(newMaxScroll, max(0, oldProgress * newMaxScroll))
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if tilesChanged || sizeChanged {
            docView.needsDisplay = true
        }
    }

    final class LongPinNSScrollView: NSScrollView {
        override func scrollWheel(with event: NSEvent) {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
                window?.scrollWheel(with: event)
                return
            }
            super.scrollWheel(with: event)
        }
    }

    final class TiledDocumentView: NSView {
        var tiles: [PinImageTile] = []
        var totalAspectRatio: CGFloat = 1.0
        var onDoubleClick: (() -> Void)?
        var onRightClick: ((NSEvent, NSView) -> Void)?

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.makeKeyAndOrderFront(nil)
            window?.performDrag(with: event)
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick?(event, self)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard !tiles.isEmpty else { return }
            let totalW = bounds.width
            let totalH = bounds.height
            guard totalW > 0, totalH > 0 else { return }

            var cumRatio: CGFloat = 0
            for (idx, tile) in tiles.enumerated() {
                let y0 = (cumRatio * totalH).rounded()
                cumRatio += tile.heightRatio
                let y1 = (idx == tiles.count - 1) ? totalH : (cumRatio * totalH).rounded()
                let drawRect = NSRect(x: 0, y: y0, width: totalW, height: max(1, y1 - y0))
                if drawRect.intersects(dirtyRect) {
                    tile.image.draw(
                        in: drawRect,
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0,
                        respectFlipped: true,
                        hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
                    )
                }
            }
        }
    }
}

/// 透明底层交互面板：仅接收空白/图片本体上的拖拽、双击关闭与右键菜单，绝不抢上层按钮的点击事件
private struct PinSurfaceInteractionView: NSViewRepresentable {
    let onDoubleClick: () -> Void
    let onRightClick: (NSEvent, NSView) -> Void

    func makeNSView(context: Context) -> InteractionNSView {
        let v = InteractionNSView()
        v.onDoubleClick = onDoubleClick
        v.onRightClick = onRightClick
        return v
    }

    func updateNSView(_ nsView: InteractionNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
        nsView.onRightClick = onRightClick
    }

    final class InteractionNSView: NSView {
        var onDoubleClick: (() -> Void)?
        var onRightClick: ((NSEvent, NSView) -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.makeKeyAndOrderFront(nil)
            window?.performDrag(with: event)
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick?(event, self)
        }
    }
}

/// 极简顺手的桌面贴图视图（普通图紧贴缩放、超长卷轴自动开启舒适滚动视口、零隐形遮挡、悬停右上角常驻关闭）
struct PinWindowView: View {
    @ObservedObject var state: PinItemState
    @ObservedObject var appState = AppState.shared

    let onRotate: () -> Void
    let onToggleOpacity: () -> Void
    let onOpenOCR: () -> Void
    let onCopy: () -> Void
    let onClose: () -> Void
    let onRightClick: (NSEvent, NSView) -> Void

    var body: some View {
        let theme = appState.theme
        let size = state.currentDisplaySize

        ZStack {
            // 1. 贴图本体内容
            Group {
                switch state.content {
                case .image(let img):
                    if state.isScrollableLongPin && !state.imageTiles.isEmpty {
                        LongPinScrollContainerView(
                            tiles: state.imageTiles,
                            contentWidth: size.width,
                            totalAspectRatio: state.totalImageAspectRatio,
                            onDoubleClick: onClose,
                            onRightClick: onRightClick
                        )
                        .frame(width: size.width, height: size.height)
                    } else {
                        let displayImage = state.imageTiles.first?.image ?? img
                        Image(nsImage: displayImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: state.baseSize.width * state.scale, height: state.baseSize.height * state.scale)
                            .rotationEffect(.degrees(Double(state.rotationDegrees)))
                            .frame(width: size.width, height: size.height)
                    }

                case .text(let text):
                    ScrollView {
                        Text(text)
                            .font(.system(size: max(11, 13 * state.scale), design: .monospaced))
                            .foregroundColor(.white.opacity(0.94))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .frame(width: size.width, height: size.height)
                    .background(DesignTokens.readingPanelBackground)
                }
            }
            .opacity(state.opacity)
            .allowsHitTesting(state.isScrollableLongPin)

            // 2. 底层手势层（仅普通图片使用；超长卷轴由滚动容器原生响应拖动/双击/右键及滚轮，文字贴图交由上方选字）
            if case .image = state.content, !state.isScrollableLongPin {
                PinSurfaceInteractionView(
                    onDoubleClick: onClose,
                    onRightClick: onRightClick
                )
            }

            // 3. 左上角瞬时反馈徽章（滚轮缩放 / 滚动阅读指引 / 调透明度时短暂浮现）
            if let badge = state.transientBadge {
                VStack {
                    HStack {
                        Text(badge)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.76))
                            .cornerRadius(6)
                            .padding(8)
                        Spacer()
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // 4. 悬停控制层（位于手势层之上，按钮点击 100% 独立响应，绝不触发拖拽或双击）
            if state.isHovered {
                VStack {
                    HStack {
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 24, height: 24)
                                .background(Color.black.opacity(0.74))
                                .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 0.8))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(tr("关闭贴图（双击或 ESC）", "Close pin (Double-click or ESC)"))
                        .padding(7)
                    }
                    Spacer()
                }

                if size.width >= 148 && size.height >= 76 {
                    VStack {
                        Spacer()
                        HStack(spacing: 4) {
                            pinMiniButton(
                                icon: state.opacity < 0.9 ? "circle.fill" : "circle.lefthalf.filled",
                                tip: state.opacity < 0.9 ? tr("恢复不透明（⌥+滚轮微调）", "Restore opacity (⌥+Scroll)") : tr("半透明对照（⌥+滚轮微调）", "Semi-transparent (⌥+Scroll)"),
                                active: state.opacity < 0.9,
                                theme: theme,
                                action: onToggleOpacity
                            )
                            if case .image = state.content {
                                if !state.isScrollableLongPin {
                                    pinMiniButton(
                                        icon: "rotate.right",
                                        tip: tr("顺时针旋转 90°", "Rotate 90° Clockwise"),
                                        active: false,
                                        theme: theme,
                                        action: onRotate
                                    )
                                }
                                pinMiniButton(
                                    icon: "text.viewfinder",
                                    tip: tr("提取文字 OCR", "Extract Text (OCR)"),
                                    active: false,
                                    theme: theme,
                                    action: onOpenOCR
                                )
                            }
                            pinMiniButton(
                                icon: "doc.on.doc",
                                tip: tr("复制无损图片", "Copy lossless image"),
                                active: false,
                                theme: theme,
                                action: onCopy
                            )
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.78))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                        .cornerRadius(9)
                        .padding(.bottom, 8)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    state.isHovered ? theme.primaryColor.opacity(0.85) : Color.white.opacity(0.20),
                    lineWidth: state.isHovered ? 1.5 : 0.8
                )
        )
        .preferredColorScheme(.dark)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                state.isHovered = hovering
            }
        }
        .onAppear {
            if state.isScrollableLongPin {
                state.flashBadge(tr("滚轮上下阅读 · ⌘+滚轮缩放", "Scroll to read · ⌘+Scroll to zoom"), duration: 2.0)
            }
        }
    }

    private func pinMiniButton(
        icon: String,
        tip: String,
        active: Bool,
        theme: BrandTheme,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(active ? theme.primaryForegroundColor : .white.opacity(0.92))
                .frame(width: 26, height: 24)
                .background(active ? theme.primaryColor : Color.clear)
                .cornerRadius(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}
