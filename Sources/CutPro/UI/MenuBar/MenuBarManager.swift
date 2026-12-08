import AppKit
import SwiftUI

/// 顶部菜单栏常驻小剪刀管理器
@MainActor
final class MenuBarManager: NSObject {
    static let shared = MenuBarManager()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    var onStartCapture: (() -> Void)?
    var onStartLongScreenshot: (() -> Void)?
    var onStartScreenRecord: (() -> Void)?

    private override init() {
        super.init()
    }

    func setup() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let icon = BrandIcons.menuBarScissorsImage()
            icon.size = NSSize(width: 17, height: 17)
            button.image = icon
            button.toolTip = buildToolTip()
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.appearance = NSAppearance(named: .darkAqua)
        self.popover = pop
        refreshPopoverContent()
    }

    func refreshPopoverContent() {
        statusItem?.button?.toolTip = buildToolTip()

        let view = MenuBarPopoverView(
            onCapture: { [weak self] in
                self?.closePopover()
                // 给菜单栏气泡收起动画留出 120ms，避免把气泡自身截进屏幕
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    self?.onStartCapture?()
                }
            },
            onLongScreenshot: { [weak self] in
                self?.closePopover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    self?.onStartLongScreenshot?()
                }
            },
            onScreenRecord: { [weak self] in
                self?.closePopover()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    self?.onStartScreenRecord?()
                }
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                SettingsWindowManager.shared.show()
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            }
        )
        popover?.contentViewController = NSHostingController(rootView: view)
    }

    func closePopover() {
        popover?.performClose(nil)
    }

    private func buildToolTip() -> String {
        let capKey = AppState.shared.captureShortcut.compactDisplayString
        let longKey = AppState.shared.longScreenshotShortcut.compactDisplayString
        let recKey = AppState.shared.screenRecordShortcut.compactDisplayString
        return "CutPro（\(capKey) 截图 · \(longKey) 长截图 · \(recKey) 录屏）"
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            AppState.shared.refreshPermissions()
            refreshPopoverContent()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
