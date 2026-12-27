import AppKit
import Combine
import SwiftUI

/// 快捷键录制协调器（全页单行互斥、窗口源头截获按键、实时修饰键预览）
@MainActor
final class ShortcutRecorderCoordinator: ObservableObject {
    static let shared = ShortcutRecorderCoordinator()

    @Published var recordingAction: ShortcutAction? = nil
    @Published var liveModifierPreview: String = ""

    private var localMonitor: Any?

    private init() {}

    func beginRecording(_ action: ShortcutAction, in window: NSWindow?) {
        // 1. 强制剥离「API 密钥」等任何输入框焦点，彻底解除 macOS SecureField 安全输入锁定
        window?.makeFirstResponder(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)

        // 2. 临时注销全部 Carbon 全局热键，防止已绑定按键在系统层被吞掉
        GlobalHotkeyService.shared.pauseForRecording()
        recordingAction = action
        liveModifierPreview = ""

        // 3. 在 NSApplication 最前端（早于 mainMenu 快捷键匹配）安装本地监听，彻底截获 ⌘A/⌘C/⌘W/⌘Q 等所有组合键
        installLocalMonitor()
    }

    func cancelRecording() {
        removeLocalMonitor()
        guard recordingAction != nil else { return }
        recordingAction = nil
        liveModifierPreview = ""
        GlobalHotkeyService.shared.resumeAfterRecording()
    }

    private func installLocalMonitor() {
        removeLocalMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.recordingAction != nil else { return event }
            return self.handleWindowEvent(event) ? nil : event
        }
    }

    private func removeLocalMonitor() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    /// 在最源头拦截按键：完全免疫系统菜单 ⌘W/⌘Q/⌘A 抢占、密码框安全输入与 Carbon 热键吞键
    func handleWindowEvent(_ event: NSEvent) -> Bool {
        guard let action = recordingAction else { return false }

        if event.type == .flagsChanged {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var parts: [String] = []
            if flags.contains(.control) { parts.append("⌃") }
            if flags.contains(.option)  { parts.append("⌥") }
            if flags.contains(.shift)   { parts.append("⇧") }
            if flags.contains(.command) { parts.append("⌘") }
            liveModifierPreview = parts.isEmpty ? "" : parts.joined(separator: " ") + " …"
            return true
        }

        if event.type == .keyDown {
            // Escape 取消录制
            if event.keyCode == 53 {
                cancelRecording()
                return true
            }
            if let newCombo = ShortcutCombo.from(recordingEvent: event) {
                AppState.shared.setShortcut(newCombo, for: action)
                removeLocalMonitor()
                recordingAction = nil
                liveModifierPreview = ""
                GlobalHotkeyService.shared.resumeAfterRecording()
                MenuBarManager.shared.refreshPopoverContent()
            } else {
                AppState.shared.showToast(tr("请搭配 ⌘ / ⌃ / ⌥ 或使用 F1~F12", "Use ⌘ / ⌃ / ⌥ with a key, or F1–F12"))
            }
            return true
        }

        return false
    }
}

/// 支持快捷键源头截获的设置专用窗口（录制期间拦截一切按键，绝不误触 ⌘W/⌘Q 或被密码框吞掉）
private final class SettingsPanelWindow: NSWindow, NSWindowDelegate {
    override func sendEvent(_ event: NSEvent) {
        if MainActor.assumeIsolated({
            ShortcutRecorderCoordinator.shared.recordingAction != nil
        }) {
            if event.type == .keyDown || event.type == .flagsChanged {
                let handled = MainActor.assumeIsolated {
                    ShortcutRecorderCoordinator.shared.handleWindowEvent(event)
                }
                if handled { return }
            }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainActor.assumeIsolated({
            ShortcutRecorderCoordinator.shared.recordingAction != nil
        }) {
            return MainActor.assumeIsolated {
                ShortcutRecorderCoordinator.shared.handleWindowEvent(event)
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated {
            ShortcutRecorderCoordinator.shared.cancelRecording()
        }
    }

    func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            ShortcutRecorderCoordinator.shared.cancelRecording()
        }
    }
}

/// Mac 原生极简单页偏好设置窗口管理器
@MainActor
final class SettingsWindowManager {
    static let shared = SettingsWindowManager()
    private var window: SettingsPanelWindow?

    private init() {}

    func show() {
        AppState.shared.refreshPermissions()
        if let existing = window {
            refreshWindowTitle()
            existing.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                existing.makeFirstResponder(nil)
            }
            return
        }

        let win = SettingsPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 724),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = tr("CutPro 设置", "CutPro Settings")
        win.level = .normal
        win.collectionBehavior = [.managed, .participatesInCycle]
        win.isReleasedWhenClosed = false
        win.delegate = win
        win.center()
        win.contentViewController = NSHostingController(rootView: SettingsView())
        win.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        // 打开设置窗口时主动清空初始焦点，避免自动聚焦底部 API 密钥框触发安全输入保护
        DispatchQueue.main.async {
            win.makeFirstResponder(nil)
        }
        self.window = win
    }

    func refreshWindowTitle() {
        window?.title = tr("CutPro 设置", "CutPro Settings")
    }

    func currentWindow() -> NSWindow? {
        window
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
    @ObservedObject var updateService = UpdateService.shared
    @State private var showAPIKey = false
    @State private var dismissedInstallerBanner = false

    /// 仅在尚未获得屏幕录制或辅助功能权限时静默轮询检测
    private let permissionTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        let theme = appState.theme

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if appState.isRunningFromInstaller && !dismissedInstallerBanner {
                    installerLocationBanner
                }

                // 第一区：全局快捷键（截图 / 滚动长截图 / 区域录屏 GIF 全部可一键改键）
                SettingsGroupCard(title: tr("快捷键", "Shortcuts")) {
                    ForEach(Array(ShortcutAction.allCases.enumerated()), id: \.element.id) { index, action in
                        ShortcutRecorderRow(action: action, theme: theme)
                        if index < ShortcutAction.allCases.count - 1 {
                            Divider().padding(.leading, 16)
                        }
                    }
                }

                // 第二区：常规（界面语言 / 强调色 / 保存位置 / 权限 / 软件版本）
                SettingsGroupCard(title: tr("常规", "General")) {
                    HStack {
                        Text(tr("界面语言", "Language"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $appState.languagePreference) {
                            ForEach(AppLanguagePreference.allCases) { item in
                                Text(item.displayName(in: appState.appLanguage)).tag(item)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 168)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack {
                        Text(tr("强调色", "Accent Color"))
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
                        Text(tr("保存位置", "Save Location"))
                            .font(.system(size: 13))
                        Spacer()
                        Text(displayPath(appState.saveDirectoryPath))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(tr("更改…", "Change…")) {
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

                    screenPermissionSection(theme: theme)

                    Divider().padding(.leading, 16)

                    accessibilityPermissionSection(theme: theme)

                    Divider().padding(.leading, 16)

                    // 软件版本与一键自动更新
                    softwareUpdateSection(theme: theme)
                }

                // 第三区：AI 助手（支持任意 OpenAI 兼容接口；留空则自动使用本机内置配置）
                SettingsGroupCard(title: tr("AI 助手", "AI Assistant")) {
                    HStack {
                        Text(tr("默认翻译语言", "Target Language"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $appState.translationTargetLanguage) {
                            ForEach(TranslationTargetLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 168)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 10) {
                        Text(tr("API 密钥", "API Key"))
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
                        .help(showAPIKey ? tr("隐藏密钥", "Hide API Key") : tr("显示密钥", "Show API Key"))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                    Divider().padding(.leading, 16)

                    HStack(spacing: 10) {
                        Text(tr("接口地址", "Base URL"))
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
                        Text(tr("翻译 / 识图", "Models"))
                            .font(.system(size: 13))
                            .frame(width: 78, alignment: .leading)
                        TextField(AIService.effectiveDefaultTranslateModel, text: $appState.translateModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .help(tr("翻译模型", "Translation Model"))
                        TextField(AIService.effectiveDefaultVisionModel, text: $appState.visionModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .help(tr("视觉识图模型", "Vision Model"))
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
        .frame(width: 460, height: 724)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(permissionTimer) { _ in
            guard SettingsWindowManager.shared.currentWindow()?.isVisible == true else { return }
            if !appState.hasScreenPermission || !appState.hasAccessibilityPermission {
                appState.refreshPermissions()
            }
        }
    }

    /// 仅在从挂载安装包或系统隔离目录直接运行时展示的单行防呆提示条
    private var installerLocationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13))
                .foregroundColor(.orange)
            Text(tr("请先拖入「应用程序」再打开", "Move CutPro to Applications first"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Button(tr("打开文件夹", "Open Folder")) {
                PermissionService.openApplicationsFolder()
            }
            .controlSize(.small)
            Button {
                dismissedInstallerBanner = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(tr("暂时收起提示", "Dismiss notice"))
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color.orange.opacity(0.11))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.orange.opacity(0.32), lineWidth: 0.6)
        )
        .cornerRadius(9)
    }

    /// 屏幕录制权限单行原地切换区（已开启 / 未授权初始态 / 等待重启态，卡片高度不撑开）
    @ViewBuilder
    private func screenPermissionSection(theme: BrandTheme) -> some View {
        if appState.hasScreenPermission {
            HStack {
                Text(tr("屏幕录制权限", "Screen Recording"))
                    .font(.system(size: 13))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundColor(.green)
                    Text(tr("已开启", "Enabled"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
        } else {
            let awaitingRestart = appState.screenPermissionGuideStage == .awaitingRestart
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("屏幕录制权限", "Screen Recording"))
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Text(awaitingRestart ? tr("开启开关后点重启", "Turn on switch, then restart") : tr("开启后需重启", "Restart required after enabling"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                }
                Spacer(minLength: 4)
                if awaitingRestart {
                    Button(tr("系统设置", "System Settings")) {
                        PermissionService.openScreenRecordingSettings()
                    }
                    .controlSize(.small)
                    Button(tr("重启生效", "Restart")) {
                        PermissionService.relaunchApp()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(theme.lightSurfacePrimaryColor)
                } else {
                    Button(appState.isResettingScreenPermission ? tr("清理中…", "Resetting…") : tr("已开无效？", "Not working?")) {
                        guard !appState.isResettingScreenPermission else { return }
                        appState.isResettingScreenPermission = true
                        PermissionService.resetStalePermissionAndPrompt { succeeded in
                            appState.isResettingScreenPermission = false
                            appState.refreshPermissions()
                            if !appState.hasScreenPermission {
                                appState.screenPermissionGuideStage = .awaitingRestart
                                appState.showToast(
                                    succeeded
                                    ? tr("已清理旧记录，请重新开启开关后重启", "Cleared stale entry — re-enable and restart")
                                    : tr("已打开系统设置，请先删除旧项并重开开关", "Opened Settings — remove old entry and re-enable")
                                )
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.lightSurfacePrimaryColor)
                    .disabled(appState.isResettingScreenPermission)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(tr("清除旧记录并重新开启", "Clear stale entry and re-enable"))

                    Button(tr("前往开启", "Enable")) {
                        PermissionService.requestScreenRecordingPermission()
                        appState.refreshPermissions()
                        if !appState.hasScreenPermission {
                            appState.screenPermissionGuideStage = .awaitingRestart
                            appState.showToast(tr("开启开关后，点「重启生效」即可截图", "Enable switch, then click Restart to capture"))
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(theme.lightSurfacePrimaryColor)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
        }
    }

    /// 辅助功能 / 设备控制权限单行原地切换区（与屏幕录制权限保持完全一致的极简单行风格）
    @ViewBuilder
    private func accessibilityPermissionSection(theme: BrandTheme) -> some View {
        let rowTitle = PermissionService.accessibilityPermissionRowTitle()
        if appState.hasAccessibilityPermission {
            HStack {
                Text(rowTitle)
                    .font(.system(size: 13))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundColor(.green)
                    Text(tr("已开启", "Enabled"))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
        } else {
            let guide = appState.accessibilityPermissionGuide
            let subtitle: String = {
                switch guide.stage {
                case .initial:        return tr("长截图控速滚动", "Auto-paced scrolling capture")
                case .awaitingEnable: return tr("打开开关即生效", "Takes effect once enabled")
                case .afterReset:     return tr("重开开关，未生效点重启", "Re-enable switch, or restart")
                }
            }()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rowTitle)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                }
                Spacer(minLength: 4)
                if guide.stage == .afterReset {
                    Button(tr("系统设置", "System Settings")) {
                        PermissionService.openAccessibilitySettings()
                    }
                    .controlSize(.small)
                    Button(tr("重启生效", "Restart")) {
                        PermissionService.relaunchApp()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(theme.lightSurfacePrimaryColor)
                } else {
                    Button(guide.isResetting ? tr("清理中…", "Resetting…") : tr("已开无效？", "Not working?")) {
                        appState.resetStaleAccessibilityPermissionFromGuide()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.lightSurfacePrimaryColor)
                    .disabled(guide.isResetting)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(tr("仅清除旧记录（不影响录屏权限）并重新开启", "Reset only this entry (Screen Recording unaffected)"))

                    if guide.stage == .awaitingEnable {
                        Button(tr("系统设置", "System Settings")) {
                            appState.requestAccessibilityPermissionFromGuide()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(theme.lightSurfacePrimaryColor)
                    } else {
                        Button(tr("前往开启", "Enable")) {
                            appState.requestAccessibilityPermissionFromGuide()
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(theme.lightSurfacePrimaryColor)
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
        }
    }

    @ViewBuilder
    private func softwareUpdateSection(theme: BrandTheme) -> some View {
        switch updateService.state {
        case .idle:
            HStack {
                Text(tr("软件版本", "Version"))
                    .font(.system(size: 13))
                Spacer()
                Text(updateService.currentVersionString)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.trailing, 4)
                Button(tr("检查更新", "Check Updates")) {
                    updateService.checkForUpdates(silent: false)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

        case .checking:
            HStack(spacing: 8) {
                Text(tr("软件版本", "Version"))
                    .font(.system(size: 13))
                Spacer()
                ProgressView()
                    .controlSize(.mini)
                Text(tr("正在检查更新…", "Checking for updates…"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

        case .upToDate:
            HStack {
                Text(tr("软件版本", "Version"))
                    .font(.system(size: 13))
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.green)
                    Text(tr("已是最新 \(updateService.currentVersionString)", "Up to date (\(updateService.currentVersionString))"))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .padding(.trailing, 4)
                Button(tr("检查更新", "Check Updates")) {
                    updateService.checkForUpdates(silent: false)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

        case .available(let release):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(nsColor: .systemRed))
                        .frame(width: 7, height: 7)
                    Text(tr("发现新版本 \(release.version.rawLabel)", "Update \(release.version.rawLabel)"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(tr("当前 \(updateService.currentVersionString)", "Current \(updateService.currentVersionString)"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(tr("下载页", "Releases")) {
                        NSWorkspace.shared.open(release.releasePageURL)
                    }
                    .controlSize(.small)
                    Button(tr("立即更新", "Update")) {
                        updateService.startDownloadAndInstall(release)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(theme.lightSurfacePrimaryColor)
                }

                if !release.summaryLines.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(release.summaryLines.enumerated()), id: \.offset) { _, line in
                            Text("• \(line)")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.leading, 12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

        case .downloading(let release, let progress, let downloaded, let total):
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(tr("正在下载 \(release.version.rawLabel)… \(Int((progress * 100).rounded()))%", "Downloading \(release.version.rawLabel)… \(Int((progress * 100).rounded()))%"))
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Text(formatByteProgress(downloaded: downloaded, total: total))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                    Button(tr("取消", "Cancel")) {
                        updateService.cancelDownload()
                    }
                    .controlSize(.small)
                }
                ProgressView(value: progress)
                    .tint(theme.lightSurfacePrimaryColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

        case .installing(let release):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.mini)
                Text(tr("正在安装 \(release.version.rawLabel) 并重启 CutPro…", "Installing \(release.version.rawLabel) and relaunching…"))
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 44)

        case .failed(let message, let fallbackURL):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundColor(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(message)
                Spacer()
                if let url = fallbackURL {
                    Button(tr("浏览器下载", "Browser")) {
                        NSWorkspace.shared.open(url)
                    }
                    .controlSize(.small)
                }
                Button(tr("重试", "Retry")) {
                    updateService.checkForUpdates(silent: false)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
        }
    }

    private func formatByteProgress(downloaded: Int64, total: Int64) -> String {
        let dlMB = Double(downloaded) / (1024 * 1024)
        let totMB = max(0.1, Double(total) / (1024 * 1024))
        return String(format: "%.1f / %.1f MB", dlMB, totMB)
    }

    @ViewBuilder
    private var connectionStatusView: some View {
        switch appState.aiConnectionStatus {
        case .unconfigured:
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(tr("未配置密钥（截图 AI 按钮暂不可用）", "No API Key (AI tools disabled)"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        case .unverified:
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                Text(tr("未检测，点右侧检测通过后开启 AI", "Unverified — click Verify to enable AI"))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .lineLimit(1)
            }
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(tr("正在检测接口连接…", "Testing connection…"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        case .verified:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundColor(.green)
                Text(tr("已连接可用", "Connected"))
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
        case .checking: return tr("检测中…", "Checking…")
        case .verified: return tr("重新检测", "Re-verify")
        case .failed:   return tr("重试检测", "Retry")
        default:        return tr("检测连接", "Verify")
        }
    }

    private var apiKeyPlaceholder: String {
        AIService.hasBundledLocalKey
            ? tr("已内置本机默认密钥，留空即可", "Built-in local key active (leave blank)")
            : tr("填入 OpenAI 兼容 API Key", "Enter OpenAI-compatible API Key")
    }

    private func displayPath(_ raw: String) -> String {
        let home = NSHomeDirectory()
        if raw == home + "/Desktop" {
            return tr("桌面", "Desktop")
        }
        if raw.hasPrefix(home) {
            return "~" + raw.dropFirst(home.count)
        }
        return raw
    }
}

/// Mac 原生紧凑键帽录入行（单行互斥、实时修饰键预览、正常零噪点、冲突才提醒）
private struct ShortcutRecorderRow: View {
    @ObservedObject var appState = AppState.shared
    @ObservedObject var recorder = ShortcutRecorderCoordinator.shared
    let action: ShortcutAction
    let theme: BrandTheme

    @State private var isHovered = false

    private var isRecording: Bool {
        recorder.recordingAction == action
    }

    var body: some View {
        let combo = appState.shortcut(for: action)
        let status = appState.shortcutStatuses[action] ?? .active
        let displayLabel: String = {
            if isRecording {
                return recorder.liveModifierPreview.isEmpty ? tr("按下组合键…", "Press keys…") : recorder.liveModifierPreview
            }
            return combo.keycapDisplayString
        }()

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
                    recorder.cancelRecording()
                } else {
                    recorder.beginRecording(action, in: SettingsWindowManager.shared.currentWindow() ?? NSApp.keyWindow)
                }
            } label: {
                Text(displayLabel)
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
            .help(isRecording ? tr("按下新快捷键，或按 Esc 取消", "Press a new shortcut, or Esc to cancel") : tr("点击修改快捷键", "Click to change shortcut"))
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .onDisappear {
            if isRecording {
                recorder.cancelRecording()
            }
        }
    }
}
