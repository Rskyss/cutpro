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

    /// 打开「应用程序」文件夹，方便用户将从安装包直开的应用拖入安装
    static func openApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    /// 判断当前应用是否正在从挂载的安装包或系统安全隔离路径运行
    static var isRunningFromInstaller: Bool {
        isRunningFromInstallerPath(Bundle.main.bundleURL.path)
    }

    /// 判断指定应用包路径是否位于挂载镜像（/Volumes/）或系统随机隔离目录（/AppTranslocation/）
    static func isRunningFromInstallerPath(_ path: String) -> Bool {
        path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// 识别屏幕捕获错误是否由系统权限拒绝（含旧签名记录失效）导致，避免误报“系统波动”
    static func isPermissionDeniedError(_ error: Error, depth: Int = 0) -> Bool {
        guard depth < 4 else { return false }
        let nsErr = error as NSError
        if nsErr.domain == SCStreamErrorDomain && nsErr.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        let desc = nsErr.localizedDescription.lowercased()
        if desc.contains("user declined") || desc.contains("declined tccs") || (desc.contains("tcc") && desc.contains("denied")) {
            return true
        }
        if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionDeniedError(underlying, depth: depth + 1)
        }
        return false
    }

    /// 清理当前应用在系统中的旧签名权限缓存（Apple 官方 tccutil 工具，清理后需由用户重新打开开关）
    @discardableResult
    static func resetStalePermissionCache() -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.cutpro.mac"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "All", bundleID]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// 后台清理旧权限记录，回到主线程重新向系统登记应用并打开「录屏与系统录音」设置页
    static func resetStalePermissionAndPrompt(completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        Task.detached(priority: .userInitiated) {
            let succeeded = resetStalePermissionCache()
            await MainActor.run {
                // 清理后立即发起一次系统权限登记，确保「录屏与系统录音」列表里重新出现当前 CutPro
                _ = CGRequestScreenCaptureAccess()
                openScreenRecordingSettings()
                completion?(succeeded)
            }
        }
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
