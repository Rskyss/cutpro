import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

/// macOS 隐私权限检测、实测验证与一键重启服务
enum PermissionService {
    /// 检测屏幕录制权限（用于截图与窗口捕获）
    static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 通过 ScreenCaptureKit 实测是否真正具备抓屏权限（最准确，不受缓存误导）
    static func verifyScreenCaptureLive() async -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    /// 触发系统屏幕录制授权弹窗或打开系统设置
    static func requestScreenRecordingPermission() {
        let granted = CGRequestScreenCaptureAccess()
        if !granted {
            openScreenRecordingSettings()
        }
    }

    /// 检测辅助功能权限（用于识别细粒度 UI 控件、自动滚动与部分快捷键兼容）
    static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    /// 请求辅助功能权限并引导前往系统设置
    static func requestAccessibilityPermission() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 清理当前应用在系统中的旧签名权限缓存（Apple 官方 tccutil 工具，清理后需由用户重新打开开关）
    static func resetStalePermissionCache() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.cutpro.mac"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "All", bundleID]
        try? process.run()
        process.waitUntilExit()
    }

    /// 一键重启当前 CutPro.app 进程（先退出旧进程，再优雅拉起单实例新进程）
    @MainActor
    static func relaunchApp() {
        let bundlePath = Bundle.main.bundleURL.path
        let escaped = bundlePath.replacingOccurrences(of: "\"", with: "\\\"")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.35 && open \"\(escaped)\""]
        try? process.run()
        NSApplication.shared.terminate(nil)
    }
}
