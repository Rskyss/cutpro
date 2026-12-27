import AppKit
import Combine
import SwiftUI

/// 顶部菜单栏常驻小剪刀管理器
@MainActor
final class MenuBarManager: NSObject {
    static let shared = MenuBarManager()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var updateBadgeDot: NSView?
    private var updateCancellable: AnyCancellable?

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

            // 右上角新版本提示小红点（独立子视图叠加，保留小剪刀原生浅/深色自动适配）
            let dotSize: CGFloat = 6.5
            let dot = NSView(frame: NSRect(x: button.bounds.width - dotSize - 2, y: button.bounds.height - dotSize - 3, width: dotSize, height: dotSize))
            dot.autoresizingMask = [.minXMargin, .minYMargin]
            dot.wantsLayer = true
            dot.layer?.cornerRadius = dotSize / 2
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
            dot.isHidden = !UpdateService.shared.hasAvailableUpdate
            button.addSubview(dot)
            self.updateBadgeDot = dot
        }
        self.statusItem = item

        updateCancellable = UpdateService.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncUpdateBadge()
            }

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

    private func syncUpdateBadge() {
        let hasUpdate = UpdateService.shared.hasAvailableUpdate
        if let button = statusItem?.button, let dot = updateBadgeDot {
            let dotSize: CGFloat = 6.5
            // 菜单栏按钮坐标系为 flipped=true（y=0 在顶部），右上角位于 (width - dotSize - 2, 3)
            let yPos: CGFloat = button.isFlipped ? 3 : (button.bounds.height - dotSize - 3)
            dot.frame = NSRect(x: max(10, button.bounds.width - dotSize - 2), y: yPos, width: dotSize, height: dotSize)
            dot.isHidden = !hasUpdate
        }
        statusItem?.button?.toolTip = buildToolTip()
    }

    private func buildToolTip() -> String {
        let capKey = AppState.shared.captureShortcut.compactDisplayString
        let longKey = AppState.shared.longScreenshotShortcut.compactDisplayString
        let recKey = AppState.shared.screenRecordShortcut.compactDisplayString
        if let tag = UpdateService.shared.availableVersionTag {
            return tr("CutPro（发现新版本 \(tag) · \(capKey) 截图）", "CutPro (Update \(tag) available · \(capKey) Screenshot)")
        }
        return tr("CutPro（\(capKey) 截图 · \(longKey) 长截图 · \(recKey) 录屏）", "CutPro (\(capKey) Screenshot · \(longKey) Scroll · \(recKey) Record)")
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
