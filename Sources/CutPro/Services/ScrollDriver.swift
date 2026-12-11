import AppKit
import CoreGraphics

/// 长截图「预览窗控速滚动」的推动工具：往选区中心投递一步合成滚轮事件，并立即把鼠标指针放回原处。
///
/// 可行性实验（2026-12-10）结论：会话层投递 + 设置事件位置能推动鼠标下方以外的窗口（Chrome / 微信均验证），
/// 但会把指针挪到事件位置，因此投递后必须立刻放回；直接投给目标进程的方式推不动页面，已排除。
/// 需要「辅助功能」权限。节奏控制见 `ScrollPacer`。
enum ScrollDriver {
    static var hasPermission: Bool { PermissionService.hasAccessibilityPermission() }

    /// 合成事件的标记：CutPro 自己的滚轮监听一律忽略带此标记的事件，避免把自己推出去的滚动当成用户操作
    private static let syntheticMarker: Int64 = 0x4355_5450

    static func isSynthetic(_ event: NSEvent) -> Bool {
        event.cgEvent.map(isSynthetic(cgEvent:)) ?? false
    }

    static func isSynthetic(cgEvent: CGEvent) -> Bool {
        cgEvent.getIntegerValueField(.eventSourceUserData) == syntheticMarker
    }

    /// 关闭"投递事件后短暂屏蔽本机鼠标键盘"的系统默认行为，避免用户在预览窗里继续滚动或移动鼠标时被吞掉
    private static let eventSource: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.localEventsSuppressionInterval = 0
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        return source
    }()

    /// 将 AppKit 全局坐标（左下原点）转换为合成事件使用的全局坐标（主屏左上原点）
    static func eventPoint(fromAppKitGlobal point: CGPoint) -> CGPoint {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: point.x, y: mainHeight - point.y)
    }

    /// 在 target（主屏左上原点坐标）处让页面滚动 pixels 个像素单位：正数向下看更多内容，负数往回滚
    @discardableResult
    static func scroll(pixels: Int32, at target: CGPoint) -> Bool {
        guard pixels != 0, hasPermission else { return false }
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 1,
            wheel1: -pixels,
            wheel2: 0,
            wheel3: 0
        ) else {
            return false
        }
        let home = CGEvent(source: nil)?.location
        event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        event.location = target
        event.post(tap: .cgSessionEventTap)
        if let home {
            CGWarpMouseCursorPosition(home)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        return true
    }
}
