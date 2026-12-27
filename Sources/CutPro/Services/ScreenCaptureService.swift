import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

/// 单块显示器的冻结截图结果与该屏的窗口/控件边界列表
struct CapturedDisplaySnapshot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let image: NSImage
    let cgImage: CGImage
    /// 以该屏幕局部坐标（左下角原点）表示的窗口边界，Z 轴从前到后
    let windowFrames: [WindowCandidate]
}

struct WindowCandidate {
    let localFrame: CGRect
    let ownerName: String
    let title: String
}

/// 高清屏幕捕获与窗口边界识别服务
enum ScreenCaptureService {
    /// 需要排除的系统透明层 / 桌面宿主进程名（兼容中英文 macOS）
    private static let excludedSystemOwners: Set<String> = [
        "Window Server", "Dock", "程序坞",
        "Control Center", "控制中心",
        "Notification Center", "通知中心",
        "Wallpaper", "墙纸", "桌面壁纸",
        "Spotlight", "聚焦",
        "SystemUIServer", "ScreenSaverEngine", "loginwindow", "CoreServicesUIAgent"
    ]

    /// 捕获当前全部连接显示器的高清画面及对应窗口边界（多屏并发 + 单屏容错 + 断连自动重试）
    static func captureAllDisplays() async throws -> [CapturedDisplaySnapshot] {
        do {
            return try await performCaptureAllDisplays()
        } catch {
            // 若系统录屏守护进程在休眠唤醒/外接屏切换后短暂重连，自动重试一次
            try? await Task.sleep(nanoseconds: 180_000_000)
            return try await performCaptureAllDisplays()
        }
    }

    private static func performCaptureAllDisplays() async throws -> [CapturedDisplaySnapshot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let rawWindows = collectVisibleWindows()

        struct ScreenCaptureTarget {
            let index: Int
            let screen: NSScreen
            let displayID: CGDirectDisplayID
            let scDisplay: SCDisplay
            let frame: CGRect
            let scale: CGFloat
        }

        var targets: [ScreenCaptureTarget] = []
        for (idx, screen) in NSScreen.screens.enumerated() {
            guard let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = CGDirectDisplayID(displayNumber.uint32Value)
            guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                continue
            }
            targets.append(ScreenCaptureTarget(
                index: idx,
                screen: screen,
                displayID: displayID,
                scDisplay: scDisplay,
                frame: screen.frame,
                scale: screen.backingScaleFactor
            ))
        }

        guard !targets.isEmpty else { return [] }

        // 并发抓取所有显示器，单块副屏偶发失败不拖垮整次截图
        var indexedResults: [(Int, CapturedDisplaySnapshot)] = []
        var lastError: Error?

        await withTaskGroup(of: (Int, Result<CGImage, Error>).self) { group in
            for target in targets {
                group.addTask {
                    // 完整保留桌面此刻全部真实画面（不剔除 CutPro 设置窗或已有贴图），做到所见即所得
                    let filter = SCContentFilter(display: target.scDisplay, excludingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int(target.frame.width * target.scale))
                    config.height = max(1, Int(target.frame.height * target.scale))
                    config.captureResolution = .best
                    config.showsCursor = false
                    config.capturesAudio = false
                    do {
                        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        return (target.index, .success(cgImage))
                    } catch {
                        return (target.index, .failure(error))
                    }
                }
            }

            for await (idx, result) in group {
                guard let target = targets.first(where: { $0.index == idx }) else { continue }
                switch result {
                case .success(let cgImage):
                    let nsImage = NSImage(cgImage: cgImage, size: target.frame.size)
                    let localCandidates: [WindowCandidate] = rawWindows.compactMap { item in
                        let clipped = item.globalAppKitFrame.intersection(target.frame)
                        guard !clipped.isNull, clipped.width > 24, clipped.height > 24 else { return nil }
                        let localRect = CGRect(
                            x: clipped.origin.x - target.frame.origin.x,
                            y: clipped.origin.y - target.frame.origin.y,
                            width: clipped.width,
                            height: clipped.height
                        )
                        return WindowCandidate(localFrame: localRect, ownerName: item.ownerName, title: item.title)
                    }
                    indexedResults.append((idx, CapturedDisplaySnapshot(
                        screen: target.screen,
                        displayID: target.displayID,
                        image: nsImage,
                        cgImage: cgImage,
                        windowFrames: localCandidates
                    )))
                case .failure(let err):
                    lastError = err
                }
            }
        }

        if indexedResults.isEmpty, let err = lastError {
            throw err
        }

        return indexedResults.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    /// 如果用户已授辅助功能权限，尝试识别鼠标下方的细粒度 UI 控件边界（返回屏幕局部坐标）
    static func detectElementFrame(atGlobalAppKitPoint point: CGPoint, on screen: NSScreen) -> CGRect? {
        guard PermissionService.hasAccessibilityPermission() else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let cgPoint = CGPoint(x: point.x, y: mainHeight - point.y)

        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(cgPoint.x), Float(cgPoint.y), &elementRef) == .success,
              let element = elementRef else {
            return nil
        }

        // 若当前进程自身，忽略
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if pid == ProcessInfo.processInfo.processIdentifier {
            return nil
        }

        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posVal = posValue, let sizeVal = sizeValue else {
            return nil
        }

        var cgPos = CGPoint.zero
        var cgSize = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &cgPos),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &cgSize) else {
            return nil
        }

        guard cgSize.width >= 20, cgSize.height >= 20, cgSize.width < screen.frame.width * 0.98 else {
            return nil
        }

        let globalAppKitRect = CGRect(
            x: cgPos.x,
            y: mainHeight - cgPos.y - cgSize.height,
            width: cgSize.width,
            height: cgSize.height
        )
        let clipped = globalAppKitRect.intersection(screen.frame)
        guard !clipped.isNull else { return nil }
        return CGRect(
            x: clipped.origin.x - screen.frame.origin.x,
            y: clipped.origin.y - screen.frame.origin.y,
            width: clipped.width,
            height: clipped.height
        )
    }

    private struct RawWindowInfo {
        let globalAppKitFrame: CGRect
        let ownerName: String
        let title: String
    }

    private static func collectVisibleWindows() -> [RawWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var results: [RawWindowInfo] = []

        for info in list {
            // 仅采集普通应用窗口（layer == 0），彻底过滤程序坞(layer=20)、菜单栏(layer=25)等全屏透明系统层
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.05 { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
            guard cgRect.width >= 36, cgRect.height >= 36 else { continue }

            let owner = (info[kCGWindowOwnerName as String] as? String) ?? tr("窗口", "Window")
            let title = (info[kCGWindowName as String] as? String) ?? ""
            if excludedSystemOwners.contains(owner) { continue }

            let appKitRect = CGRect(
                x: cgRect.origin.x,
                y: mainHeight - cgRect.origin.y - cgRect.size.height,
                width: cgRect.size.width,
                height: cgRect.size.height
            )
            results.append(RawWindowInfo(globalAppKitFrame: appKitRect, ownerName: owner, title: title))
        }
        return results
    }
}
