import AppKit
import SwiftUI

/// 单张桌面贴图的极简响应式状态控制器
@MainActor
final class PinItemState: ObservableObject {
    let id = UUID()
    let content: PinContent
    let baseSize: CGSize

    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
    @Published var rotationDegrees: Int = 0
    @Published var isHovered: Bool = false
    /// 滚轮缩放或调透明度时短暂展示的角落反馈标签（如 "120%" / "透明度 60%"）
    @Published var transientBadge: String? = nil

    private var badgeHideWorkItem: DispatchWorkItem?

    init(content: PinContent, baseSize: CGSize) {
        self.content = content
        self.baseSize = baseSize
    }

    var currentDisplaySize: CGSize {
        let rotated = (rotationDegrees % 180 != 0)
        let w = (rotated ? baseSize.height : baseSize.width) * scale
        let h = (rotated ? baseSize.width : baseSize.height) * scale
        return CGSize(width: max(64, w.rounded()), height: max(48, h.rounded()))
    }

    func flashBadge(_ text: String) {
        badgeHideWorkItem?.cancel()
        transientBadge = text
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.18)) {
                self?.transientBadge = nil
            }
        }
        badgeHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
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

/// 极简顺手的桌面贴图视图（窗口紧贴图片、零隐形遮挡、悬停右上角常驻关闭、底部仅留 4 个高频纯图标）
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
            // 1. 贴图本体内容（紧贴窗口边缘 1:1 展示）
            Group {
                switch state.content {
                case .image(let img):
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: state.baseSize.width * state.scale, height: state.baseSize.height * state.scale)
                        .rotationEffect(.degrees(Double(state.rotationDegrees)))
                        .frame(width: size.width, height: size.height)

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
            .allowsHitTesting(false)

            // 2. 底层手势层：按住拖动、双击关闭、右键菜单（纯图片时铺满，文字贴图交由上方选字与拖栏）
            if case .image = state.content {
                PinSurfaceInteractionView(
                    onDoubleClick: onClose,
                    onRightClick: onRightClick
                )
            }

            // 3. 左上角瞬时反馈徽章（滚轮缩放 / Option+滚轮调透明度时短暂浮现）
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
                // 右上角：醒目清晰的「✕」关闭按钮，任何尺寸贴图永远不被裁切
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
                        .help("关闭贴图（双击或 ESC）")
                        .padding(7)
                    }
                    Spacer()
                }

                // 底部居中：极简 4 图标胶囊（宽度仅 ~128pt，仅当贴图足够容纳时展示，超小图可通过右键使用）
                if size.width >= 148 && size.height >= 76 {
                    VStack {
                        Spacer()
                        HStack(spacing: 4) {
                            pinMiniButton(
                                icon: state.opacity < 0.9 ? "circle.fill" : "circle.lefthalf.filled",
                                tip: state.opacity < 0.9 ? "恢复不透明（⌥+滚轮微调）" : "半透明对照（⌥+滚轮微调）",
                                active: state.opacity < 0.9,
                                theme: theme,
                                action: onToggleOpacity
                            )
                            if case .image = state.content {
                                pinMiniButton(
                                    icon: "rotate.right",
                                    tip: "顺时针旋转 90°",
                                    active: false,
                                    theme: theme,
                                    action: onRotate
                                )
                                pinMiniButton(
                                    icon: "text.viewfinder",
                                    tip: "提取文字 OCR",
                                    active: false,
                                    theme: theme,
                                    action: onOpenOCR
                                )
                            }
                            pinMiniButton(
                                icon: "doc.on.doc",
                                tip: "复制无损图片",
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
