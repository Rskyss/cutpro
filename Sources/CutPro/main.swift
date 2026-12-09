import AppKit

/// CutPro 应用程序生命周期入口（菜单栏常驻 + 双击必弹主控台，告别无反应尴尬）
@MainActor
final class CutProAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        setupStandardMainMenu()

        // 1. 初始化顶部菜单栏小剪刀
        MenuBarManager.shared.onStartCapture = {
            CaptureSessionManager.shared.startCapture(intent: .standard)
        }
        MenuBarManager.shared.onStartLongScreenshot = {
            CaptureSessionManager.shared.startCapture(intent: .longScreenshot)
        }
        MenuBarManager.shared.onStartScreenRecord = {
            CaptureSessionManager.shared.startCapture(intent: .screenRecord)
        }
        MenuBarManager.shared.setup()

        // 2. 注册三大全局快捷键（截图 / 滚动长截图 / 区域录屏，均支持自定义录制与冲突检测）
        GlobalHotkeyService.shared.configureHandlers(
            onCapture: {
                CaptureSessionManager.shared.startCapture(intent: .standard)
            },
            onLongScreenshot: {
                CaptureSessionManager.shared.startCapture(intent: .longScreenshot)
            },
            onScreenRecord: {
                CaptureSessionManager.shared.startCapture(intent: .screenRecord)
            }
        )

        // 3. 启动后展示极简单页设置窗口，并在 2.5 秒后静默检查一次 GitHub 新版本
        AppState.shared.refreshPermissions()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            SettingsWindowManager.shared.show()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            UpdateService.shared.checkForUpdates(silent: true)
        }
    }

    /// 当软件已在运行、用户再次在访达双击 CutPro.app 时，立刻弹出主窗口
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.refreshPermissions()
        SettingsWindowManager.shared.show()
        return true
    }

    /// 挂载标准 macOS 编辑与窗口菜单，使全软件所有输入框原生支持 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⌘W
    private func setupStandardMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "CutPro")
        appMenu.addItem(withTitle: "退出 CutPro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 标准编辑菜单（决定全站所有文本输入框能否响应系统复制、粘贴、剪切、全选、撤销）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 窗口菜单
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApplication.shared.mainMenu = mainMenu
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = CutProAppDelegate()
    app.delegate = delegate
    app.run()
}
