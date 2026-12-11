import AppKit
import CoreGraphics

/// 长截图期间接管"落在框选区域里"的滚动：在系统层面拦下这些滚动，交给控速推动处理，
/// 让用户在框里滚和在预览窗里滚效果一样（直接滚真实页面一快就会跟不上、断开）。
///
/// - 需要「辅助功能」权限；没有权限时创建失败（返回 nil），调用方退回老方式并引导开启。
/// - CutPro 自己投递的合成滚动带标记，一律放行。
/// - 拦截由 handler 决定：返回 true 才吞掉事件（暂停、导出等状态下放行给页面）。
/// - 系统发现拦截处理太慢会自动停用它（保护机制）：偶发一次就重新启用，10 秒内连续 3 次则彻底放弃接管。
/// - 落在预览窗上、按住 ⌘/⌃/⌥/⇧、以横向为主、或用户已切到别的应用时，一律放行。
/// - 会话结束务必调用 stop()。
final class ScrollTakeover {
    /// 框选区域（合成事件坐标系：主屏左上原点）
    private let region: CGRect
    /// 被截图的应用（会话开始时框中心下方窗口所属进程）；用户切到别的应用时不接管
    private let targetPID: pid_t?
    /// 预览窗当前位置（事件坐标系）；落在预览窗上的滚动交给预览窗自己处理
    private let excludedRect: () -> CGRect?
    private let handler: (_ deltaY: CGFloat, _ isPrecise: Bool) -> Bool
    /// 系统嫌处理太慢而停用拦截时调用：连续多次就彻底放弃接管
    var onGiveUp: (() -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var disabledTimes: [Date] = []

    init?(
        region: CGRect,
        targetPID: pid_t?,
        excludedRect: @escaping () -> CGRect?,
        handler: @escaping (_ deltaY: CGFloat, _ isPrecise: Bool) -> Bool
    ) {
        self.region = region
        self.targetPID = targetPID
        self.excludedRect = excludedRect
        self.handler = handler
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: ScrollTakeover.callback,
            userInfo: nil
        ) else {
            return nil
        }
        self.tap = tap
        // userInfo 需要 self，tapCreate 之后再设置不了，所以通过全局表找回实例
        ScrollTakeover.active = self
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil
        if ScrollTakeover.active === self { ScrollTakeover.active = nil }
    }

    deinit { stop() }

    /// 同一时刻只有一个长截图会话；只在主线程读写（创建、停止和拦截回调都在主线程）
    private static weak var active: ScrollTakeover?

    /// 用户正在用的是不是被截图的应用（或 CutPro 自己）
    private var targetIsInFront: Bool {
        guard let targetPID, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return true }
        return front == targetPID || front == ProcessInfo.processInfo.processIdentifier
    }

    private func handleTapDisabled() {
        let now = Date()
        disabledTimes = disabledTimes.filter { now.timeIntervalSince($0) < 10 } + [now]
        if disabledTimes.count >= 3 {
            // 10 秒内被系统停用 3 次：说明处理跟不上，放弃接管，避免全系统滚动反复卡顿
            stop()
            onGiveUp?()
        } else if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        guard let me = ScrollTakeover.active else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            me.handleTapDisabled()
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel,
              !ScrollDriver.isSynthetic(cgEvent: event),
              me.region.contains(event.location),
              !(me.excludedRect()?.contains(event.location) ?? false),
              // 按住 ⌘ / ⌃ / ⌥（缩放等）或 ⇧（很多应用里是横向滚动）的滚动放行
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
              me.targetIsInFront,
              let nsEvent = NSEvent(cgEvent: event),
              // 以横向为主的滑动放行
              abs(nsEvent.scrollingDeltaX) <= abs(nsEvent.scrollingDeltaY)
        else {
            return Unmanaged.passUnretained(event)
        }
        // 事件源挂在主线程运行循环上，回调在主线程执行
        let consumed = me.handler(nsEvent.scrollingDeltaY, nsEvent.hasPreciseScrollingDeltas)
        return consumed ? nil : Unmanaged.passUnretained(event)
    }
}
