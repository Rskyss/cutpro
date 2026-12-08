import AppKit

/// CutPro 应用程序生命周期入口（菜单栏常驻 + 双击必弹主控台，告别无反应尴尬）
@MainActor
final class CutProAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)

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

        // 3. 启动后展示极简单页设置窗口
        AppState.shared.refreshPermissions()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            SettingsWindowManager.shared.show()
        }
    }

    /// 当软件已在运行、用户再次在访达双击 CutPro.app 时，立刻弹出主窗口
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.refreshPermissions()
        SettingsWindowManager.shared.show()
        return true
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = CutProAppDelegate()
    app.delegate = delegate
    app.run()
}
