import AppKit
import Carbon
import Foundation

/// 双引擎全局快捷键管理器（Carbon 主通道 + NSEvent 全局/本地兜底 + 防重触发 + 冲突检测）
@MainActor
final class GlobalHotkeyService {
    static let shared = GlobalHotkeyService()

    var isRecordingShortcut: Bool = false

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var actionByHotKeyID: [UInt32: ShortcutAction] = [:]
    private var handlers: [ShortcutAction: () -> Void] = [:]

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastTriggeredAt: [ShortcutAction: Date] = [:]

    private init() {
        installCarbonEventHandler()
        installEventMonitors()
    }

    func configureHandlers(
        onCapture: @escaping () -> Void,
        onLongScreenshot: @escaping () -> Void,
        onScreenRecord: @escaping () -> Void
    ) {
        handlers[.capture] = onCapture
        handlers[.longScreenshot] = onLongScreenshot
        handlers[.screenRecord] = onScreenRecord
        reloadFromAppState()
    }

    /// 进入快捷键录制模式：临时注销全部 Carbon 全局热键，防止按键被系统层提前吞掉
    func pauseForRecording() {
        isRecordingShortcut = true
        unregisterCarbonHotKeys()
    }

    /// 退出快捷键录制模式：立即恢复注册全部全局热键
    func resumeAfterRecording() {
        isRecordingShortcut = false
        reloadFromAppState()
    }

    /// 根据 AppState 当前配置的快捷键重新注册，并回写每个热键的实时状态
    func reloadFromAppState() {
        unregisterCarbonHotKeys()

        let appState = AppState.shared
        let hasAccessibility = PermissionService.hasAccessibilityPermission()
        var statuses: [ShortcutAction: ShortcutRegisterStatus] = [:]

        let bindings: [(UInt32, ShortcutAction, ShortcutCombo)] = [
            (1, .capture, appState.captureShortcut),
            (2, .longScreenshot, appState.longScreenshotShortcut),
            (3, .screenRecord, appState.screenRecordShortcut)
        ]

        // 检查内部是否重复绑定同一按键
        var seenCombos: [ShortcutAction: ShortcutCombo] = [:]

        for (id, action, combo) in bindings {
            if let conflictOwner = seenCombos.first(where: { $0.value == combo })?.key {
                statuses[action] = .conflict(tr("与「\(conflictOwner.title)」按键重复", "Duplicates “\(conflictOwner.title)”"))
                continue
            }
            seenCombos[action] = combo

            let status = registerCarbonHotKey(id: id, action: action, combo: combo)
            if status == noErr {
                statuses[action] = .active
            } else if status == OSStatus(eventHotKeyExistsErr) {
                statuses[action] = .conflict(tr("已被系统或其他软件占用，请换一组", "Already used by macOS or another app"))
            } else if hasAccessibility {
                statuses[action] = .fallbackOnly
            } else {
                statuses[action] = .conflict(tr("系统暂不支持此组合(\(status))，建议含 ⌘ 或 ⌃", "Unsupported shortcut (\(status)) — include ⌘ or ⌃"))
            }
        }

        appState.shortcutStatuses = statuses
    }

    func unregisterAll() {
        unregisterCarbonHotKeys()
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
        if let l = localMonitor {
            NSEvent.removeMonitor(l)
            localMonitor = nil
        }
    }

    private func unregisterCarbonHotKeys() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionByHotKeyID.removeAll()
    }

    private func registerCarbonHotKey(id: UInt32, action: ShortcutAction, combo: ShortcutCombo) -> OSStatus {
        let hotKeyID = EventHotKeyID(signature: OSType(0x4350494E), id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[id] = ref
            actionByHotKeyID[id] = action
        }
        return status
    }

    private func installCarbonEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let manager = Unmanaged<GlobalHotkeyService>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        manager.triggerFromCarbon(id: id)
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func installEventMonitors() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    _ = self?.handleNSEvent(event)
                }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.handleNSEvent(event) {
                return nil
            }
            return event
        }
    }

    private func triggerFromCarbon(id: UInt32) {
        guard !isRecordingShortcut, let action = actionByHotKeyID[id] else { return }
        trigger(action: action)
    }

    private func handleNSEvent(_ event: NSEvent) -> Bool {
        guard !isRecordingShortcut else { return false }
        let appState = AppState.shared
        for action in ShortcutAction.allCases {
            if appState.shortcut(for: action).matches(event: event) {
                trigger(action: action)
                return true
            }
        }
        return false
    }

    private func trigger(action: ShortcutAction) {
        let now = Date()
        if let last = lastTriggeredAt[action], now.timeIntervalSince(last) < 0.25 {
            return
        }
        lastTriggeredAt[action] = now
        handlers[action]?()
    }
}
