import AppKit
import SwiftUI

/// 截图唤起意图（普通截图 / 直达滚动长截图 / 直达区域录屏）
enum CaptureStartIntent {
    case standard
    case longScreenshot
    case screenRecord
}

/// 全屏截图会话统一调度器（管理多屏同步、开始捕屏、结束收尾）
@MainActor
final class CaptureSessionManager {
    static let shared = CaptureSessionManager()

    private var overlayWindows: [CaptureOverlayWindow] = []
    private var activeScreenID: CGDirectDisplayID?
    private var isStarting = false
    private var captureAttemptID: UInt64 = 0
    private var currentIntent: CaptureStartIntent = .standard
    /// 记录截图前用户正在使用的其他软件，截完图后平滑交还焦点，避免把沉在底下的设置窗拽到最顶层
    private var previousFrontmostApp: NSRunningApplication?

    private init() {}

    func startCapture(intent: CaptureStartIntent = .standard) {
        // 清理任何异常残留或不可见的旧遮罩，防止二次点击卡死
        if !overlayWindows.isEmpty && overlayWindows.allSatisfy({ !$0.isVisible }) {
            endCapture()
        }
        guard overlayWindows.isEmpty, !isStarting else { return }
        self.currentIntent = intent

        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            previousFrontmostApp = front
        } else {
            previousFrontmostApp = nil
        }

        isStarting = true
        captureAttemptID &+= 1
        let currentAttempt = captureAttemptID

        // 超时看门狗：若系统录屏服务极端无响应，4.5 秒自动解锁并给出清晰提示，绝不静默卡死
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
            guard let self, self.isStarting, self.captureAttemptID == currentAttempt else { return }
            self.isStarting = false
            AppState.shared.showToast(tr("系统抓屏响应超时，请再试一次", "Screen capture timed out — please try again"))
        }

        Task { @MainActor in
            defer {
                if self.captureAttemptID == currentAttempt {
                    self.isStarting = false
                }
            }
            do {
                let snapshots = try await ScreenCaptureService.captureAllDisplays()
                guard self.captureAttemptID == currentAttempt else { return }
                guard !snapshots.isEmpty else {
                    AppState.shared.showToast(tr("未检测到可捕获的显示器", "No display available to capture"))
                    return
                }
                AppState.shared.markScreenPermissionVerified()
                presentOverlays(for: snapshots)
            } catch {
                guard self.captureAttemptID == currentAttempt else { return }
                AppState.shared.refreshPermissions()
                if !AppState.shared.hasScreenPermission || PermissionService.isPermissionDeniedError(error) {
                    AppState.shared.markScreenPermissionDenied()
                    AppState.shared.showToast(tr("录屏权限尚未生效，请在设置页重启或点「已开无效？」", "Screen Recording not active — restart or click “Not working?” in Settings"))
                    SettingsWindowManager.shared.show()
                } else {
                    AppState.shared.showToast(tr("屏幕捕获遇到系统波动，请再点一次重试", "Capture interrupted — please try again"))
                }
            }
        }
    }

    /// 供贴图“再标注”直接编辑已有图片
    func startReannotate(image: NSImage) {
        guard overlayWindows.isEmpty else { return }
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let screen = targetScreen else { return }

        let scale = screen.backingScaleFactor
        let screenSize = screen.frame.size
        let clampedW = min(image.size.width, screenSize.width - 120)
        let clampedH = min(image.size.height, screenSize.height - 160)
        let centeredRect = CGRect(
            x: (screenSize.width - clampedW) / 2,
            y: (screenSize.height - clampedH) / 2 + 20,
            width: clampedW,
            height: clampedH
        ).integral

        let pixelW = max(1, Int(screenSize.width * scale))
        let pixelH = max(1, Int(screenSize.height * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = screenSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1).setFill()
        CGRect(origin: .zero, size: screenSize).fill()
        image.draw(in: centeredRect)
        NSGraphicsContext.restoreGraphicsState()

        let backdropImage = NSImage(size: screenSize)
        backdropImage.addRepresentation(rep)
        guard let cgImage = backdropImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        guard let displayNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }

        let snapshot = CapturedDisplaySnapshot(
            screen: screen,
            displayID: CGDirectDisplayID(displayNum.uint32Value),
            image: backdropImage,
            cgImage: cgImage,
            windowFrames: []
        )

        let window = CaptureOverlayWindow(snapshot: snapshot, preselectedSize: centeredRect.size)
        window.onSessionActive = { [weak self] displayID in
            self?.activateSingleDisplay(displayID)
        }
        window.onFinish = { [weak self] _ in
            self?.endCapture()
        }
        overlayWindows = [window]
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func endCapture(cancelled: Bool = false) {
        let appToRestore = previousFrontmostApp
        previousFrontmostApp = nil

        for win in overlayWindows {
            win.orderOut(nil)
        }
        overlayWindows.removeAll()
        activeScreenID = nil

        // 若截图前用户正在使用其他软件，平滑交还前台焦点并确保设置窗不抢占最顶层
        if let appToRestore {
            SettingsWindowManager.shared.sendToBackIfVisible()
            appToRestore.activate()
        }
    }

    private func presentOverlays(for snapshots: [CapturedDisplaySnapshot]) {
        for win in overlayWindows {
            win.orderOut(nil)
        }
        overlayWindows.removeAll()
        activeScreenID = nil

        let intent = currentIntent
        let windows = snapshots.map { snap -> CaptureOverlayWindow in
            let win = CaptureOverlayWindow(snapshot: snap, intent: intent)
            win.onSessionActive = { [weak self] displayID in
                self?.activateSingleDisplay(displayID)
            }
            win.onFinish = { [weak self] cancelled in
                self?.endCapture(cancelled: cancelled)
            }
            return win
        }
        overlayWindows = windows

        // 若截图前用户正在看其他软件，先将设置窗置底，防止激活进程时把它拽到别的软件前面
        if previousFrontmostApp != nil {
            SettingsWindowManager.shared.sendToBackIfVisible()
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        if previousFrontmostApp != nil {
            SettingsWindowManager.shared.sendToBackIfVisible()
        }

        let mouseLocation = NSEvent.mouseLocation
        let mouseWin = windows.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? windows.first

        for win in windows {
            win.orderFrontRegardless()
        }
        if let mouseWin {
            mouseWin.makeKeyAndOrderFront(nil)
        }
        for win in windows {
            win.notifyPresented(isMouseScreen: win === mouseWin)
        }
    }

    private func activateSingleDisplay(_ displayID: CGDirectDisplayID) {
        guard activeScreenID == nil || activeScreenID == displayID else { return }
        activeScreenID = displayID
        for win in overlayWindows where win.displayID != displayID {
            win.resetSelectionSilently()
        }
    }
}

/// 单个显示器的全屏无边框截图窗口（继承普通 NSWindow，禁用 hidesOnDeactivate 防止窗口自动消失）
final class CaptureOverlayWindow: NSWindow {
    let displayID: CGDirectDisplayID
    var onSessionActive: ((CGDirectDisplayID) -> Void)?
    var onFinish: ((Bool) -> Void)?

    private var canvasView: CaptureCanvasView!

    init(snapshot: CapturedDisplaySnapshot, preselectedSize: CGSize? = nil, intent: CaptureStartIntent = .standard) {
        self.displayID = snapshot.displayID
        super.init(
            contentRect: snapshot.screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = true
        self.backgroundColor = .black
        self.level = .screenSaver
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.isMovable = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        self.acceptsMouseMovedEvents = true
        self.hasShadow = false
        self.setFrame(snapshot.screen.frame, display: false)

        let canvas = CaptureCanvasView(
            frame: NSRect(origin: .zero, size: snapshot.screen.frame.size),
            snapshot: snapshot,
            intent: intent
        )
        canvas.onSessionActivated = { [weak self] in
            guard let self else { return }
            self.onSessionActive?(self.displayID)
        }
        canvas.onCloseRequested = { [weak self] cancelled in
            self?.onFinish?(cancelled)
        }
        self.canvasView = canvas
        self.contentView = canvas

        if let preSize = preselectedSize {
            canvas.setInitialCenteredSelection(size: preSize)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    func notifyPresented(isMouseScreen: Bool) {
        if isMouseScreen {
            makeFirstResponder(canvasView)
        }
        invalidateCursorRects(for: canvasView)
        canvasView.didBecomePresented(isMouseScreen: isMouseScreen)
    }

    func resetSelectionSilently() {
        canvasView.clearSelectionWithoutClosing()
    }
}
