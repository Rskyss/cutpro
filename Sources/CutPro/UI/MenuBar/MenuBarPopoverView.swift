import SwiftUI

/// 顶部菜单栏小剪刀点击后弹出的极简 3 项竖排控制面板（截图 / 长截图 / 录屏 GIF）
struct MenuBarPopoverView: View {
    @ObservedObject var appState = AppState.shared
    @ObservedObject var updateService = UpdateService.shared

    let onCapture: () -> Void
    let onLongScreenshot: () -> Void
    let onScreenRecord: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        let theme = appState.theme

        VStack(alignment: .leading, spacing: 8) {
            // 3 个核心直达入口：单列竖排满宽，左图标+标题、右等宽快捷键胶囊
            VStack(spacing: 6) {
                MenuActionRow(
                    systemIcon: "scissors",
                    title: "截图",
                    shortcut: appState.captureShortcut.compactDisplayString,
                    theme: theme,
                    action: onCapture
                )
                MenuActionRow(
                    systemIcon: "scroll",
                    title: "长截图",
                    shortcut: appState.longScreenshotShortcut.compactDisplayString,
                    theme: theme,
                    action: onLongScreenshot
                )
                MenuActionRow(
                    systemIcon: "video",
                    title: "录屏 / GIF",
                    shortcut: appState.screenRecordShortcut.compactDisplayString,
                    theme: theme,
                    action: onScreenRecord
                )
            }

            Divider().overlay(Color.white.opacity(0.10))

            // 底部精简栏（设置 / 退出）
            HStack(spacing: 10) {
                Button {
                    onOpenSettings()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11.5))
                        Text("设置")
                            .font(.system(size: 12))
                        if updateService.hasAvailableUpdate {
                            Circle()
                                .fill(Color(nsColor: .systemRed))
                                .frame(width: 6.5, height: 6.5)
                        }
                    }
                    .foregroundColor(.white.opacity(0.84))
                }
                .buttonStyle(.plain)
                .help(updateService.availableVersionTag.map { "发现新版本 \($0)，点击查看更新" } ?? "打开设置")

                Spacer()

                if !appState.hasScreenPermission {
                    Button("开启权限") {
                        onOpenSettings()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.orange)
                }

                Button("退出") {
                    onQuit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.56))
            }
            .padding(.horizontal, 4)
            .padding(.top, 1)
        }
        .padding(10)
        .frame(width: 244)
        .background(DesignTokens.glassDarkBackground)
    }
}

private struct MenuActionRow: View {
    let systemIcon: String
    let title: String
    let shortcut: String
    let theme: BrandTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemIcon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 20, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)

                Spacer()

                if !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.white.opacity(isHovered ? 0.16 : 0.11))
                        .foregroundColor(.white.opacity(isHovered ? 0.95 : 0.84))
                        .cornerRadius(5)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 38)
            .background(
                isHovered
                ? theme.primaryColor.opacity(0.28)
                : Color.white.opacity(0.06)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(
                        isHovered ? theme.primaryColor.opacity(0.55) : Color.white.opacity(0.09),
                        lineWidth: 1
                    )
            )
            .cornerRadius(9)
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
