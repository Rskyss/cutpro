import AppKit
import SwiftUI

/// 单张桌面贴图的响应式状态控制器
@MainActor
final class PinItemState: ObservableObject {
    let id = UUID()
    let content: PinContent
    let baseSize: CGSize

    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
    @Published var isGrayscale: Bool = false
    @Published var rotationDegrees: Int = 0
    @Published var isPassthrough: Bool = false
    @Published var isCollapsed: Bool = false
    @Published var isHovered: Bool = false

    /// 贴图内识别出的文字块（用于直接在图上选字）
    @Published var ocrBlocks: [OCRTextBlock] = []
    @Published var isOCRSelectionMode: Bool = false
    @Published var selectedBlockIDs: Set<UUID> = []

    init(content: PinContent, baseSize: CGSize) {
        self.content = content
        self.baseSize = baseSize
        if case .image(let img) = content {
            Task { @MainActor in
                let result = await OCRService.recognizeText(in: img)
                self.ocrBlocks = result.blocks
            }
        }
    }

    var currentDisplaySize: CGSize {
        if isCollapsed {
            return CGSize(width: 210, height: 40)
        }
        let rotated = (rotationDegrees % 180 != 0)
        let w = (rotated ? baseSize.height : baseSize.width) * scale
        let h = (rotated ? baseSize.width : baseSize.height) * scale
        return CGSize(width: max(80, w), height: max(48, h))
    }

    var selectedCombinedText: String {
        ocrBlocks
            .filter { selectedBlockIDs.contains($0.id) }
            .map(\.text)
            .joined(separator: "\n")
    }
}

/// 贴图窗口内容视图（包含图片/文字本体、OCR 热区选字层与底部悬停控制条）
struct PinWindowView: View {
    @ObservedObject var state: PinItemState
    @ObservedObject var appState = AppState.shared

    let onSizeChanged: () -> Void
    let onTogglePassthrough: () -> Void
    let onToggleCollapse: () -> Void
    let onReannotate: () -> Void
    let onSaveImage: () -> Void
    let onCopyImage: () -> Void
    let onClose: () -> Void

    var body: some View {
        let theme = appState.theme

        Group {
            if state.isCollapsed {
                collapsedPill(theme: theme)
            } else {
                expandedPinView(theme: theme)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                state.isHovered = hovering
            }
        }
    }

    @ViewBuilder
    private func collapsedPill(theme: BrandTheme) -> some View {
        Button(action: onToggleCollapse) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11))
                    .foregroundColor(theme.primaryColor)
                Text(collapsedLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.65))
            }
            .padding(.horizontal, 12)
            .frame(width: 210, height: 40)
            .background(DesignTokens.glassDarkBackground)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.primaryColor.opacity(0.7), lineWidth: 1.2))
            .cornerRadius(12)
            .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    private var collapsedLabel: String {
        switch state.content {
        case .image:
            return "贴图 \(Int(state.baseSize.width))×\(Int(state.baseSize.height))"
        case .text(let str):
            return str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ViewBuilder
    private func expandedPinView(theme: BrandTheme) -> some View {
        let size = state.currentDisplaySize
        let controlBarHeight: CGFloat = 46

        VStack(spacing: 8) {
            // 贴图主体区域
            ZStack(alignment: .topLeading) {
                switch state.content {
                case .image(let img):
                    let rotated = (state.rotationDegrees % 180 != 0)
                    let rawW = (rotated ? state.baseSize.height : state.baseSize.width) * state.scale
                    let rawH = (rotated ? state.baseSize.width : state.baseSize.height) * state.scale
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: state.baseSize.width * state.scale, height: state.baseSize.height * state.scale)
                        .rotationEffect(.degrees(Double(state.rotationDegrees)))
                        .frame(width: rawW, height: rawH)
                        .saturation(state.isGrayscale ? 0 : 1)

                    // 贴图内直接划词/点选文字层
                    if state.isOCRSelectionMode && state.rotationDegrees % 360 == 0 {
                        ocrOverlayLayer(size: size, theme: theme)
                    }

                case .text(let text):
                    ScrollView {
                        Text(text)
                            .font(.system(size: 13 * state.scale, design: .monospaced))
                            .foregroundColor(.white.opacity(0.94))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .frame(width: size.width, height: size.height)
                    .background(DesignTokens.glassDarkBackground)
                }

                // 顶部极简状态微章（穿透提示 或 已选中文字条）
                if state.isPassthrough {
                    HStack(spacing: 6) {
                        Image(systemName: "eye")
                            .font(.system(size: 10.5))
                        Text("鼠标穿透中（\(appState.passthroughShortcut.compactDisplayString) 退出）")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(theme.primaryColor)
                    .foregroundColor(theme.primaryForegroundColor)
                    .cornerRadius(8)
                    .padding(8)
                } else if !state.selectedBlockIDs.isEmpty {
                    HStack(spacing: 6) {
                        Text("已选中 \(state.selectedBlockIDs.count) 行文字")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                        Button("复制选中") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(state.selectedCombinedText, forType: .string)
                            AppState.shared.showToast("已复制选中文字")
                            state.selectedBlockIDs.removeAll()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.primaryColor)
                        .foregroundColor(theme.primaryForegroundColor)
                        .cornerRadius(6)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(DesignTokens.glassDarkBackground)
                    .cornerRadius(8)
                    .padding(8)
                }
            }
            .frame(width: size.width, height: size.height)
            .opacity(state.opacity)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        state.isPassthrough ? theme.primaryColor : (state.isHovered ? theme.primaryColor.opacity(0.7) : Color.white.opacity(0.22)),
                        lineWidth: state.isPassthrough ? 2.2 : 1
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)

            // 悬停时下方浮出极简纯反白控制条（固定占据透明槽位避免窗口跳动）
            Group {
                if state.isHovered && !state.isPassthrough {
                    pinControlToolbar(theme: theme)
                } else {
                    Color.clear
                }
            }
            .frame(height: controlBarHeight)
        }
        .frame(width: max(size.width, 390), height: size.height + controlBarHeight + 8, alignment: .top)
    }

    @ViewBuilder
    private func ocrOverlayLayer(size: CGSize, theme: BrandTheme) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.10)
            ForEach(state.ocrBlocks) { block in
                let box = CGRect(
                    x: block.normalizedTopLeftRect.origin.x * size.width,
                    y: block.normalizedTopLeftRect.origin.y * size.height,
                    width: max(block.normalizedTopLeftRect.width * size.width, 16),
                    height: max(block.normalizedTopLeftRect.height * size.height, 14)
                )
                let selected = state.selectedBlockIDs.contains(block.id)
                RoundedRectangle(cornerRadius: 3)
                    .fill(selected ? theme.primaryColor.opacity(0.42) : Color.white.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(selected ? theme.primaryColor : Color.white.opacity(0.45), lineWidth: 1)
                    )
                    .frame(width: box.width, height: box.height)
                    .offset(x: box.origin.x, y: box.origin.y)
                    .onTapGesture {
                        if selected {
                            state.selectedBlockIDs.remove(block.id)
                        } else {
                            state.selectedBlockIDs.insert(block.id)
                        }
                    }
                    .help(block.text)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private func pinControlToolbar(theme: BrandTheme) -> some View {
        HStack(spacing: 8) {
            // 缩放与透明精调
            HStack(spacing: 4) {
                Text("\(Int(state.scale * 100))%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 34)
                Slider(value: Binding(
                    get: { state.scale },
                    set: { newVal in
                        state.scale = newVal
                        onSizeChanged()
                    }
                ), in: 0.5...2.2)
                .frame(width: 58)
                .tint(theme.primaryColor)
            }

            HStack(spacing: 4) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.7))
                Slider(value: $state.opacity, in: 0.28...1.0)
                    .frame(width: 52)
                    .tint(theme.primaryColor)
            }

            Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 14)

            if case .image = state.content {
                pinBarButton(
                    icon: "text.viewfinder",
                    tip: state.ocrBlocks.isEmpty ? "复制文字" : (state.isOCRSelectionMode ? "退出选字" : "直接划词选字"),
                    active: state.isOCRSelectionMode,
                    theme: theme
                ) {
                    if state.ocrBlocks.isEmpty {
                        AppState.shared.showToast("未检测到文字")
                    } else {
                        state.isOCRSelectionMode.toggle()
                        if !state.isOCRSelectionMode {
                            state.selectedBlockIDs.removeAll()
                        }
                    }
                }
                pinBarButton(icon: "circle.righthalf.filled", tip: "灰度对比", active: state.isGrayscale, theme: theme) {
                    state.isGrayscale.toggle()
                }
                pinBarButton(icon: "rotate.right", tip: "顺时针旋转90°", active: false, theme: theme) {
                    state.rotationDegrees = (state.rotationDegrees + 90) % 360
                    onSizeChanged()
                }
                pinBarButton(icon: "pencil.and.outline", tip: "再标注", active: false, theme: theme, action: onReannotate)
            }

            pinBarButton(icon: "eye", tip: "鼠标穿透 (\(appState.passthroughShortcut.compactDisplayString) 退出)", active: state.isPassthrough, theme: theme, action: onTogglePassthrough)
            pinBarButton(icon: "arrow.down.right.and.arrow.up.left", tip: "折叠缩略", active: false, theme: theme, action: onToggleCollapse)
            pinBarButton(icon: "doc.on.doc", tip: "复制", active: false, theme: theme, action: onCopyImage)
            pinBarButton(icon: "xmark", tip: "关闭 ESC", active: false, theme: theme, action: onClose)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(DesignTokens.glassDarkBackground)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(DesignTokens.glassDarkBorder, lineWidth: 1))
        .cornerRadius(10)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    private func pinBarButton(
        icon: String,
        tip: String,
        active: Bool,
        theme: BrandTheme,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(active ? theme.primaryForegroundColor : .white.opacity(0.9))
                .frame(width: 24, height: 24)
                .background(active ? theme.primaryColor : Color.white.opacity(0.08))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}
