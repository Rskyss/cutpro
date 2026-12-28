import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

/// 辅助功能（macOS 27 起称「设备控制和数据访问」）权限引导阶段
enum AccessibilityPermissionGuideStage: Equatable {
    /// 未授权初始态：仅展示「去开启」，保持界面干净
    case initial
    /// 已点过「去开启」但切回仍未生效：自动露出「已开无效？」一键自救
    case awaitingEnable
    /// 已执行单清旧记录并重新跳去系统设置：实时等待生效，同时提供「重启生效」兜底
    case afterReset
}

/// 辅助功能权限引导纯逻辑状态机（供长截图预览窗与设置页共享同一套口径）
struct AccessibilityPermissionGuideState: Equatable {
    private(set) var hasPermission: Bool
    private(set) var stage: AccessibilityPermissionGuideStage = .initial
    private(set) var isResetting: Bool = false

    init(hasPermission: Bool) {
        self.hasPermission = hasPermission
    }

    /// 同步最新系统权限结果；仅在从「未授权」变为「已授权」的瞬间返回 true
    @discardableResult
    mutating func syncPermission(_ granted: Bool) -> Bool {
        let becameGranted = !hasPermission && granted
        hasPermission = granted
        if granted && !isResetting {
            stage = .initial
        }
        return becameGranted
    }

    /// 用户点击「去开启 / 系统设置」：从未点过态进入等待生效态（已清理后保持兜底态不倒退）
    mutating func markRequestedOpen() {
        guard !hasPermission else { return }
        if stage == .initial {
            stage = .awaitingEnable
        }
    }

    /// 开始清理旧签名残留记录
    mutating func beginReset() {
        isResetting = true
    }

    /// 清理完成：若已实时生效则归位，否则切入「重开开关 / 可重启兜底」态
    mutating func finishReset(grantedNow: Bool) {
        isResetting = false
        hasPermission = grantedNow
        stage = grantedNow ? .initial : .afterReset
    }
}

/// 辅助功能权限引导文案生成（自动适配 macOS 27「设备控制和数据访问」与旧版「辅助功能」，且绝不写死左右方向）
enum AccessibilityGuideCopy {
    struct BannerText: Equatable {
        let title: String
        let subtitle: String
    }

    static func longScreenshotBanner(
        stage: AccessibilityPermissionGuideStage,
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> BannerText {
        let settingName = PermissionService.accessibilitySettingDisplayName(osMajorVersion: osMajorVersion)
        let shortName = PermissionService.accessibilityShortName(osMajorVersion: osMajorVersion)
        switch stage {
        case .initial:
            return BannerText(
                title: tr("先在框内慢慢滚动截图", "Scroll slowly inside the frame"),
                subtitle: tr("开启\(shortName)可自动控速", "Enable \(shortName) for auto-pacing")
            )
        case .awaitingEnable:
            return BannerText(
                title: tr("打开「\(settingName)」开关即生效", "Turn on “\(settingName)”"),
                subtitle: tr("可先在框内慢滚", "Scroll manually")
            )
        case .afterReset:
            return BannerText(
                title: tr("重开开关即生效，若仍无效点重启", "Re-enable switch, or click Restart"),
                subtitle: tr("不影响录屏权限", "Screen Recording unaffected")
            )
        }
    }
}

/// macOS 隐私权限检测、实测验证与一键重启服务
enum PermissionService {
    /// 按当前 macOS 版本返回系统设置中对应的权限页名称（macOS 27 起苹果更名为「设备控制和数据访问」）
    static func accessibilitySettingDisplayName(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        osMajorVersion >= 27
            ? tr("设备控制和数据访问", "Device Control & Data Access")
            : tr("辅助功能", "Accessibility")
    }

    /// 短名称（用于紧凑提示文案）
    static func accessibilityShortName(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        osMajorVersion >= 27
            ? tr("设备控制", "Device Control")
            : tr("辅助功能", "Accessibility")
    }

    /// 设置页常规分组单行标题（与「屏幕录制权限」保持 6 字等宽对齐）
    static func accessibilityPermissionRowTitle(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        osMajorVersion >= 27
            ? tr("设备控制权限", "Device Control")
            : tr("辅助功能权限", "Accessibility")
    }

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

    /// 检测当前电脑是否存在可用的麦克风音频输入设备
    static func hasAvailableMicrophoneDevice() -> Bool {
        AVCaptureDevice.default(for: .audio) != nil
    }

    /// 查询麦克风隐私授权状态
    static func microphoneAuthorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    /// 异步请求系统麦克风使用权限
    static func requestMicrophoneAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// 打开「系统设置 → 隐私与安全性 → 麦克风」
    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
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

    /// 仅清理当前应用在系统中的「辅助功能 / 设备控制」旧签名权限缓存（绝不影响已开启的屏幕录制权限）
    @discardableResult
    static func resetStaleAccessibilityPermissionCache() -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.cutpro.mac"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", bundleID]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    /// 后台单清辅助功能旧记录，回到主线程重新向系统登记应用并打开对应系统设置页
    static func resetStaleAccessibilityPermissionAndPrompt(completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        Task.detached(priority: .userInitiated) {
            let succeeded = resetStaleAccessibilityPermissionCache()
            await MainActor.run {
                // 清理后立即触发一次系统登记，让当前 CutPro 重新出现在系统开关列表里
                requestAccessibilityPermission()
                openAccessibilitySettings()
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
