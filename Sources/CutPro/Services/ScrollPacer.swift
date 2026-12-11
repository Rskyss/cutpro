import Foundation

/// 长截图「预览窗控速滚动」的节奏控制器（纯逻辑，无任何系统调用，便于独立测试）
///
/// 用户在预览窗里向下滚 → 累积"待推距离"；驱动循环每次向它要一步指令量，
/// 推动目标页面并截一帧后把拼接结果反馈回来。它负责：
/// - 待推距离封顶（约 2 屏），用户猛甩也不会停不下来；
/// - 按"指令量 → 实际像素位移"的真实倍率自动校准步长，单步始终在安全重叠范围内；
/// - 连续推不动判定已到底部；
/// - 没对上时回推刚才那一步并缩小步长，连续失败则放弃推动。
struct ScrollPacer {
    enum Feedback: Equatable {
        /// 拼接成功，本次长图实际新增的像素高度（= 页面真实位移）
        case moved(px: Int)
        /// 画面没有可拼接的位移（未动或位移过小，拼接器会继续累积）
        case stationary
        /// 前后两帧没对上
        case missed
        /// 页面在已拼末尾上方这么多像素（用户往回滚过了头）：没有新内容，继续往下推
        case behind(px: Int)
    }

    enum Action: Equatable {
        case none
        /// 需要把页面往回推这么多指令量（正数表示向上回推的量）
        case rollback(pixels: Int32)
    }

    private(set) var viewportHeightPx: Int
    /// 每 1 个指令单位让页面移动多少截图像素（随反馈自动校准）
    private(set) var gain: Double
    private(set) var budgetPx: Double = 0
    private(set) var reachedEnd = false
    private(set) var gaveUp = false

    private var calibrated = false
    private var lastCommand: Int32 = 0
    /// 上一次成功拼接以来累计发出的指令量（拼接器对小位移会累积后再一次性报告）
    private var commandsSinceAppend: Double = 0
    private var stationaryStreak = 0
    private var missStreak = 0
    /// 没对上后的步长折减系数，成功拼接后逐步恢复
    private var stepDamping: Double = 1
    /// 撤销 / 暂停 / 抓屏失败后，页面位置与已拼内容的关系不可信：下一次预计位移不设范围，只按画面差异挑
    private var estimateUnreliable = false
    /// 页面在已拼末尾上方（commandsSinceAppend 为负）
    private var isBehind: Bool { commandsSinceAppend < 0 }

    private var maxBudgetPx: Double { Double(viewportHeightPx) * 2.0 }
    private var maxStepPx: Double { Double(viewportHeightPx) * 0.45 }
    /// 未校准前首步保守，防止真实倍率远大于猜测时一步越过安全线
    private var firstStepPx: Double { Double(viewportHeightPx) * 0.25 }
    private var minStepPx: Double { max(24, Double(viewportHeightPx) * 0.06) }

    init(viewportHeightPx: Int, initialGain: Double) {
        self.viewportHeightPx = max(1, viewportHeightPx)
        self.gain = max(0.1, initialGain)
    }

    var hasWork: Bool { !reachedEnd && !gaveUp && budgetPx >= minStepPx }

    /// 积压明显时显示「正在截图…」
    var isCatchingUp: Bool { hasWork && budgetPx > Double(viewportHeightPx) * 0.35 }

    struct ShiftEstimate {
        let expectedPx: Int
        let tolerancePx: Int
        let allowBehind: Bool

        init(expectedPx: Int, tolerancePx: Int, allowBehind: Bool = false) {
            self.expectedPx = expectedPx
            self.tolerancePx = tolerancePx
            self.allowBehind = allowBehind
        }
    }

    /// 自上次成功拼接以来，按已发出的指令量预计页面移动了多少（交给拼接器缩小候选范围）。
    /// 未校准前容差放宽到 60%，校准后收紧到 40%；预计太小时不给，交给拼接器自行判断
    var pendingShiftEstimate: ShiftEstimate? {
        let expected = commandsSinceAppend * gain
        if isBehind {
            // 页面在已拼末尾上方：预计可能很小甚至为负，照样交给拼接器（负位移它也认得）
            return ShiftEstimate(expectedPx: Int(expected.rounded()), tolerancePx: max(24, viewportHeightPx / 3), allowBehind: true)
        }
        if estimateUnreliable {
            return ShiftEstimate(expectedPx: Int(max(16, expected).rounded()), tolerancePx: viewportHeightPx * 2, allowBehind: true)
        }
        guard expected >= 16 else { return nil }
        // 未校准前倍率可能猜错一倍，容差放宽到 150%；校准后收紧到 40%（拼接器只用它作上限，下限不设）
        let fraction = calibrated ? 0.4 : 1.5
        return ShiftEstimate(expectedPx: Int(expected.rounded()), tolerancePx: Int(max(24, expected * fraction).rounded()), allowBehind: false)
    }

    /// 下一步会发出的指令量（不改变状态）
    var nextCommandPreview: Int32 {
        let cap = (calibrated ? maxStepPx : firstStepPx) * stepDamping
        // 已推出去还没接上的量 + 这一步 ≤ 0.7 屏：页面晚一步才画出来被判"没动"时，下一步自动缩小，
        // 保证真实位移始终落在拼接器可比较的范围内（超出范围时同模板卡片的假位置可能被接受）
        // 选区很矮时再以"拼接器可比较的上限（高度 − 48）− 最小步长"封顶，确保推到最小步长也不越界
        let limit = min(Double(viewportHeightPx) * 0.7, Double(viewportHeightPx - 48) - minStepPx)
        let room = limit - commandsSinceAppend * gain
        let targetPx = max(min(minStepPx, max(1, Double(viewportHeightPx - 48) - commandsSinceAppend * gain)),
                           min(budgetPx, cap, room))
        return Int32(max(1, min(4000, (targetPx / gain).rounded())))
    }

    /// 撤销等操作后调用：下一次预计位移不可信
    mutating func invalidateEstimate() {
        estimateUnreliable = true
    }

    /// 用户在预览窗向下滚动了 px 截图像素
    mutating func addUserScroll(px: Double) {
        guard px > 0 else { return }
        if reachedEnd || gaveUp {
            // 页面可能懒加载出了新内容，或用户已调整好位置：重新尝试（并允许识别回滚过头后的负位移）
            reachedEnd = false
            gaveUp = false
            estimateUnreliable = true
            stationaryStreak = 0
            missStreak = 0
            // 不清零 commandsSinceAppend：若"到底"是误判，之前推出去的量仍是真实位移，拼接器需要知道
            stepDamping = 0.5
        }
        budgetPx = min(maxBudgetPx, budgetPx + px)
    }

    /// 取下一步指令量（正数 = 向下推）
    mutating func nextCommand() -> Int32 {
        let cmd = nextCommandPreview
        lastCommand = cmd
        commandsSinceAppend += Double(cmd)
        return cmd
    }

    mutating func record(_ feedback: Feedback) -> Action {
        switch feedback {
        case .moved(let px):
            guard px > 0 else { return record(.stationary) }
            let expected = commandsSinceAppend * gain
            // 页面到底时最后一步只滚了一部分：只扣积压，不拿它校准倍率
            let isPartialMove = calibrated && !estimateUnreliable && Double(px) < expected * 0.5
            if commandsSinceAppend > 0 && !isPartialMove && !estimateUnreliable {
                let observed = Double(px) / commandsSinceAppend
                gain = calibrated ? (gain * 0.5 + observed * 0.5) : observed
                gain = max(0.1, gain)
                calibrated = true
            }
            estimateUnreliable = false
            budgetPx = max(0, budgetPx - Double(px))
            commandsSinceAppend = 0
            stationaryStreak = 0
            missStreak = 0
            stepDamping = min(1, stepDamping * 1.5)
            return .none

        case .stationary:
            stationaryStreak += 1
            // 累计已发出超过半屏的量画面仍不动 → 页面到底了
            let pushedPx = commandsSinceAppend * gain
            if stationaryStreak >= 2 && pushedPx >= Double(viewportHeightPx) * 0.5 {
                reachedEnd = true
                budgetPx = 0
                // 推出去的量页面并没有动（"没动"由位移 0 与其他候选统一比较得出，可靠）：清零，
                // 之后（如无限下拉加载出新内容）也不当作可信预计
                commandsSinceAppend = 0
                estimateUnreliable = true
            }
            return .none

        case .behind(let px):
            // 扣除本步已消耗的推动预算（防止页面卡在顶部时预算永不耗尽导致死循环），
            // 并把已推量改为"负的落后距离"：下一步的预计 = 推动量 − 落后距离
            budgetPx = max(0, budgetPx - Double(lastCommand) * gain)
            commandsSinceAppend = -Double(px) / gain
            stationaryStreak = 0
            missStreak = 0
            return .none

        case .missed:
            missStreak += 1
            stationaryStreak = 0
            let back = lastCommand
            commandsSinceAppend = max(0, commandsSinceAppend - Double(back))
            stepDamping = max(0.15, stepDamping * 0.4)
            if missStreak >= 3 {
                gaveUp = true
                budgetPx = 0
            }
            return back > 0 ? .rollback(pixels: back) : .none
        }
    }

    /// 识别出选区固定栏后，按实际滚动区域的高度重新计算每步上限与积压上限
    mutating func updateViewport(heightPx: Int) {
        guard heightPx > 0 else { return }
        viewportHeightPx = heightPx
        budgetPx = min(budgetPx, maxBudgetPx)
    }

    /// 回推后重截的结果：没对上时只计入连续失败次数，不再扣减已推量、不再收紧步长（这次并没有新的推动）
    mutating func recordRetry(_ feedback: Feedback) {
        guard feedback == .missed else {
            _ = record(feedback)
            return
        }
        missStreak += 1
        if missStreak >= 3 {
            gaveUp = true
            budgetPx = 0
        }
    }

    /// 回推后重截仍对不上：不再继续推（越推越偏），交给界面提示；用户再滚时重新开始
    mutating func abandon() {
        gaveUp = true
        budgetPx = 0
    }

    /// 撤销 / 重来 / 暂停 / 导出时清空积压
    mutating func cancelPending() {
        if commandsSinceAppend > 0 { estimateUnreliable = true }
        budgetPx = 0
        commandsSinceAppend = 0
        stationaryStreak = 0
        missStreak = 0
    }
}
