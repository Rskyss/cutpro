import AppKit
import Combine
import SwiftUI

/// Mac 原生极简单页偏好设置窗口管理器
@MainActor
final class SettingsWindowManager {
    static let shared = SettingsWindowManager()
    private var window: NSWindow?

    private init() {}

    func show() {
        AppState.shared.refreshPermissions()
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 634),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "CutPro 设置"
        win.level = .normal
        win.collectionBehavior = [.managed, .participatesInCycle]
        win.isReleasedWhenClosed = false
        win.center()
        win.contentViewController = NSHostingController(rootView: SettingsView())
        win.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        self.window = win
    }

    func hide() {
        window?.orderOut(nil)
    }

    /// 当用户在其他软件里按快捷键截图时，保证原本沉在底下的设置窗不会被拽到最前挡路
    func sendToBackIfVisible() {
        guard let win = window, win.isVisible else { return }
        win.orderBack(nil)
    }
}

/// 统一的 Mac 原生分组卡片容器（10pt 圆角 + 0.5pt 极细边框）
private struct SettingsGroupCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .cornerRadius(10)
        }
    }
}

/// 单页上下分区的极简设置视图（常规 + 翻译，一屏尽览）
struct SettingsView: View {
    @ObservedObject var appState = AppState.shared
    @State private var showAPIKey = false

    /// 仅在尚未获得屏幕录制权限时静默轮询检测
    private let permissionTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        let theme = appState.theme

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 第一区：全局快捷键（截图 / 滚动长截图 / 区域录屏 GIF 全部可一键改键）
                SettingsGroupCard(title: "快捷键") {
                    ForEach(Array(ShortcutAction.allCases.enumerated()), id: \.element.id) { index, action in
                        ShortcutRecorderRow(action: action, theme: theme)
                        if index < ShortcutAction.allCases.count - 1 {
                            Divider().padding(.leading, 16)
                        }
                    }
                }

                // 第二区：常规（强调色 / 保存位置 / 权限）
                SettingsGroupCard(title: "常规") {
                    HStack {
                        Text("强调色")
                            .font(.system(size: 13))
                        Spacer()
                        HStack(spacing: 10) {
                            ForEach(BrandTheme.allCases) { item in
                                let selected = appState.theme == item
                                Button {
                                    appState.theme = item
                                    MenuBarManager.shared.refreshPopoverContent()
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(item == .mono ? Color(nsColor: .labelColor) : item.primaryColor)
                                            .frame(width: 16, height: 16)
                                        if selected {
                                            Circle()
                                                .stroke(item == .mono ? Color(nsColor: .labelColor) : item.primaryColor, lineWidth: 2)
                                                .frame(width: 22, height: 22)
                                        }
                                    }
                                    .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .help(item.displayName)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 12) {
                        Text("保存位置")
                            .font(.system(size: 13))
                        Spacer()
                        Text(displayPath(appState.saveDirectoryPath))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("更改…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url {
                                appState.saveDirectoryPath = url.path
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack {
                        Text("屏幕录制权限")
                            .font(.system(size: 13))
                        Spacer()
                        if appState.hasScreenPermission {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(.green)
                                Text("已开启")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Button("前往开启") {
                                PermissionService.requestScreenRecordingPermission()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .tint(theme.lightSurfacePrimaryColor)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                }

                // 第三区：AI 助手（支持任意 OpenAI 兼容接口；留空则自动使用本机内置配置）
                SettingsGroupCard(title: "AI 助手") {
                    HStack {
                        Text("默认翻译语言")
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $appState.translationTargetLanguage) {
                            ForEach(TranslationTargetLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 144)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 10) {
                        Text("API 密钥")
                            .font(.system(size: 13))
                            .frame(width: 78, alignment: .leading)
                        Group {
                            if showAPIKey {
                                TextField(apiKeyPlaceholder, text: $appState.aiAPIKey)
                            } else {
                                SecureField(apiKeyPlaceholder, text: $appState.aiAPIKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                        Button {
                            showAPIKey.toggle()
                        } label: {
                            Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(showAPIKey ? "隐藏密钥" : "显示密钥")
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 10) {
                        Text("接口地址")
                            .font(.system(size: 13))
                            .frame(width: 78, alignment: .leading)
                        TextField(AIService.effectiveDefaultBaseURL, text: $appState.aiBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 10) {
                        Text("翻译 / 识图")
                            .font(.system(size: 13))
                            .frame(width: 78, alignment: .leading)
                        TextField(AIService.effectiveDefaultTranslateModel, text: $appState.translateModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .help("翻译模型")
                        TextField(AIService.effectiveDefaultVisionModel, text: $appState.visionModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .help("视觉识图模型")
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    // 连通性检测行：检测通过后，截图工具栏里的翻译与问 AI 图标才会点亮
                    HStack(spacing: 8) {
                        connectionStatusView
                        Spacer()
                        Button {
                            appState.verifyAIConnection()
                        } label: {
                            Text(verifyButtonTitle)
                        }
                        .controlSize(.small)
                        .disabled(appState.aiConnectionStatus == .checking || appState.aiConnectionStatus == .unconfigured)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .frame(width: 460, height: 634)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(permissionTimer) { _ in
            if !appState.hasScreenPermission {
                appState.refreshPermissions()
            }
        }
    }

    @ViewBuilder
    private var connectionStatusView: some View {
        switch appState.aiConnectionStatus {
        case .unconfigured:
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text("未配置密钥（截图 AI 按钮暂不可用）")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        case .unverified:
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text("未检测，点右侧检测通过后开启 AI")
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .lineLimit(1)
            }
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在检测接口连接…")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        case .verified:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundColor(.green)
                Text("已连接可用")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        case .failed(let reason):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundColor(.red)
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(reason)
            }
        }
    }

    private var verifyButtonTitle: String {
        switch appState.aiConnectionStatus {
        case .checking: return "检测中…"
        case .verified: return "重新检测"
        case .failed:   return "重试检测"
        default:        return "检测连接"
        }
    }

    private var apiKeyPlaceholder: String {
        AIService.hasBundledLocalKey ? "已内置本机默认密钥，留空即可" : "填入 OpenAI 兼容 API Key"
    }

    private func displayPath(_ raw: String) -> String {
        let home = NSHomeDirectory()
        if raw == home + "/Desktop" {
            return "桌面"
        }
        if raw.hasPrefix(home) {
            return "~" + raw.dropFirst(home.count)
        }
        return raw
    }
}

/// Mac 原生紧凑键帽录入行（正常零噪点，冲突才提醒）
private struct ShortcutRecorderRow: View {
    @ObservedObject var appState = AppState.shared
    let action: ShortcutAction
    let theme: BrandTheme

    @State private var isRecording = false
    @State private var isHovered = false
    @State private var localMonitor: Any?

    var body: some View {
        let combo = appState.shortcut(for: action)
        let status = appState.shortcutStatuses[action] ?? .active

        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(.system(size: 13))
                if !status.isHealthy {
                    Text(status.label)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }
            }

            Spacer()

            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "按下组合键…" : combo.keycapDisplayString)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .frame(minWidth: 76)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isRecording
                        ? theme.lightSurfacePrimaryColor
                        : (isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.045))
                    )
                    .foregroundColor(isRecording ? theme.lightSurfaceForegroundColor : .primary)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isRecording
                                ? theme.lightSurfacePrimaryColor
                                : (!status.isHealthy ? Color.orange : Color.primary.opacity(0.10)),
                                lineWidth: isRecording ? 1.2 : 0.6
                            )
                    )
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(isRecording ? "按 Esc 取消" : "点击修改快捷键")
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        GlobalHotkeyService.shared.isRecordingShortcut = true

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if let newCombo = ShortcutCombo.from(recordingEvent: event) {
                appState.setShortcut(newCombo, for: action)
                GlobalHotkeyService.shared.reloadFromAppState()
                MenuBarManager.shared.refreshPopoverContent()
                stopRecording()
            } else {
                AppState.shared.showToast("请搭配 ⌘ / ⌃ / ⌥ 或使用 F1~F12")
            }
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        GlobalHotkeyService.shared.isRecordingShortcut = false
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }
}
