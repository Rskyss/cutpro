import CoreGraphics
import Foundation

/// 控速推动时的原图逐块对齐比较（纯计算，无系统依赖，便于独立测试）。
///
/// 纵向保持原图像素（位移精度 1px），横向减半，只比中间 88% 的列（避开靠边的滚动条）。
/// 挑位置的规则：
/// - 只认"有依据"的候选：重叠区里有足够多**有内容**的小块；按"有内容的小块里对不上的比例"排序，
///   重叠处恰好全是空白的错误位置没有依据，不能赢过有依据、只有一两块因光标闪烁对不上的真实位置；
/// - 位移 0 也是候选：只有它（或不足 16px 的位移）赢了才算"没动"，不再用固定门槛单独判断；
/// - 所有候选都没有依据（整屏空白）时，按 CutPro 自己推动的距离接上。
struct AlignmentGrid {
    enum Choice: Equatable {
        case shift(Int)
        /// 页面在参考帧上方这么多像素（用户往回滚过了已拼末尾）：不拼，继续往下推
        case behind(Int)
        case stationary
        case none
    }

    let width: Int
    let height: Int
    private let x0: Int
    private let x1: Int
    private let prev: [UInt8]
    private let curr: [UInt8]
    /// 每行"指纹"：中间区域按 bands 个竖条分别求灰度和
    private let prevRows: [Int32]
    private let currRows: [Int32]
    /// 动图 / 动画表情所在的块（当前帧坐标，8px 网格）：比较时跳过
    private var dynamicMask: [Bool]
    private let maskCols: Int
    private let maskRows: Int

    private static let bands = 8
    private static let block = 8
    /// 块内平均灰度差超过此值算"对不上"
    private static let badBlockMAD = 10
    /// 块内最亮与最暗之差达到此值算"有内容"
    private static let textureRange = 24
    /// 有内容的块至少这么多，候选才算有依据
    private static let minEvidence = 8
    /// 有依据的候选里，对不上的比例不超过此值才可信
    private static let maxBadRatio = 0.12
    /// 重叠区至少占画面高度的比例（重叠太小的位移证据不足）
    private static let minOverlapFraction = 0.15

    init(prev: CGImage, curr: CGImage) {
        width = max(32, curr.width / 2)
        height = curr.height
        x0 = Int(Double(width) * 0.06)
        x1 = Int(Double(width) * 0.94)
        let p = AlignmentGrid.gray(prev, width: width, height: height)
        let c = AlignmentGrid.gray(curr, width: width, height: height)
        self.prev = p
        self.curr = c
        prevRows = AlignmentGrid.rowSignatures(p, width: width, height: height, x0: x0, x1: x1)
        currRows = AlignmentGrid.rowSignatures(c, width: width, height: height, x0: x0, x1: x1)
        maskCols = (x1 - x0) / Self.block + 1
        maskRows = height / Self.block + 1
        dynamicMask = [Bool](repeating: false, count: maskCols * maskRows)
    }

    var dynamicBlockCount: Int { dynamicMask.filter { $0 }.count }

    /// 用同一页面位置稍后再截的几张图，找出自己在变的块（动图、动画表情、视频、光标），比较时排除。
    /// 只标记前后真的变了的块，并向四周扩一块，静止内容不受影响
    mutating func markDynamic(comparingWith samples: [CGImage]) {
        let b = Self.block
        var raw = [Bool](repeating: false, count: maskCols * maskRows)
        for sample in samples where sample.height == height {
            let other = AlignmentGrid.gray(sample, width: width, height: height)
            for row in 0..<(height / b) {
                for col in 0..<((x1 - x0) / b) {
                    var d = 0
                    for yy in 0..<b {
                        let base = (row * b + yy) * width + x0 + col * b
                        for xx in 0..<b {
                            let diff = Int(curr[base + xx]) - Int(other[base + xx])
                            d += diff < 0 ? -diff : diff
                        }
                    }
                    if d > 6 * b * b { raw[row * maskCols + col] = true }
                }
            }
        }
        for row in 0..<maskRows {
            for col in 0..<maskCols where raw[row * maskCols + col] {
                for dr in -1...1 {
                    for dc in -1...1 {
                        let r = row + dr, c = col + dc
                        if r >= 0 && r < maskRows && c >= 0 && c < maskCols { dynamicMask[r * maskCols + c] = true }
                    }
                }
            }
        }
    }

    var minOverlap: Int { max(48, Int(Double(height) * Self.minOverlapFraction)) }
    var maxShift: Int { height - minOverlap }

    // MARK: - 挑位置

    /// 凑候选名单（尽量覆盖真实位移）：
    /// ① 推动量附近 ±max(3px, 3%)（预计可信时；倍率校准有 1～2% 的误差）；② 粗略比较找到的位置，各自在 ±coarseRadius 内按行指纹取最像的 3 个（最多取 8 个粗略位置）；
    /// ③ 按行指纹在全部可能位移里最像的 12 个（页面到底时最后一步只滚了一部分，真实位移可能远小于预计）
    /// denseRadius > 0 时（排除动图后的重试）：预计附近每个像素都比较——动图会干扰行指纹粗筛，不能只靠它
    func gatherCandidates(expectedPx: Int, includeExact: Bool, coarseShiftsPx: [Int], coarseRadius: Int, denseRadius: Int = 0, allowBehind: Bool = false) -> Set<Int> {
        var set = Set<Int>()
        if includeExact {
            let r = max(3, expectedPx * 3 / 100)
            for d in -r...r { set.insert(expectedPx + d) }
        }
        if denseRadius > 0 {
            let lo = max(1, expectedPx - denseRadius), hi = min(maxShift, expectedPx + denseRadius)
            if lo <= hi {
                for s in lo...hi { set.insert(s) }
            }
        }
        for coarse in coarseShiftsPx.prefix(8) {
            set.formUnion(bestProfileShifts(around: coarse, radius: coarseRadius, keep: 3))
        }
        set.formUnion(topProfileShifts(count: 12, upTo: maxShift, expectedPx: expectedPx))
        if allowBehind || expectedPx <= 0 {
            // 页面可能在参考帧上方（漏截后用户往回滚过了头）：负位移也按行指纹取最像的几个
            set.formUnion(topProfileShifts(count: 6, upTo: maxShift, expectedPx: expectedPx, behind: true))
        }
        return set
    }

    /// 从候选位移中挑出页面真实位移（位移 0 自动加入候选）。
    /// allowBlankFallback：预计值不可信（撤销 / 暂停 / 抓屏失败后）时传 false，不按推动距离盲接空白段
    func choose(candidates: Set<Int>, expectedPx: Int, allowBlankFallback: Bool = true, allowBehind: Bool = false) -> Choice {
        // 分数 = (对不上 + 1) / (有内容 + 1)：严格比较、不设平手区间——完全对齐一定排在"只差几个编号"的位置前面；
        // 有内容的块很少（靠空白凑出来）的位置，分数会被拉高
        struct Scored { let shift: Int; let bad: Int; let evidence: Int; var ratio: Double { Double(bad + 1) / Double(evidence + 1) } }
        let allowNegative = allowBehind || expectedPx <= 0
        var all: [Scored] = []
        for shift in candidates.union([0]) where abs(shift) <= maxShift {
            if !allowNegative && shift < 0 { continue }
            guard let r = alignment(shift: shift) else { continue }
            all.append(Scored(shift: shift, bad: r.bad, evidence: r.evidence))
        }
        let distance = { (s: Scored) in abs(s.shift - expectedPx) }

        let informative = all.filter { $0.evidence >= Self.minEvidence }
        if let best = informative.min(by: { a, b in
            if abs(a.ratio - b.ratio) > 1e-9 { return a.ratio < b.ratio }
            return distance(a) < distance(b)
        }), best.ratio <= Self.maxBadRatio {
            if best.shift <= -16 { return .behind(-best.shift) }
            return abs(best.shift) < 16 ? .stationary : .shift(best.shift)
        }
        // 通道 2（抗局部懒加载/广告/弹窗突变）：通道 1 严格全盘匹配未命中时，
        // 扫描是否存在连续大段洁净稳态锚点带（如半屏广告外仍严丝合缝的大段正文）；含 shift=0 原地突变吸收
        if let localMatch = chooseByContiguousAnchor(
            candidates: candidates.union([0]),
            expectedPx: expectedPx,
            allowNegative: allowNegative,
            enforceWindow: allowBlankFallback && expectedPx >= 16
        ) {
            return localMatch
        }
        // 没有可信的"有依据"位置（如正在越过大段空白，重叠处全是空白）：
        // 只在推动距离附近、重叠处确实没有内容且完全一致的位置里，按推动距离接上
        let nearExpected = max(24, expectedPx / 4)
        guard allowBlankFallback, expectedPx >= 16,
              let blank = all
                  .filter({ $0.shift >= 0 && $0.bad == 0 && $0.evidence < Self.minEvidence && distance($0) <= nearExpected })
                  .min(by: { distance($0) < distance($1) })
        else { return .none }
        return blank.shift < 16 ? .stationary : .shift(blank.shift)
    }

    /// 重叠区逐块行扫描结果（不提前中断，供局部锚点带匹配与最佳切缝共同使用）
    private struct BlockRowMetrics {
        let overlap: Int
        let margin: Int
        let prevOffset: Int
        let rowYStarts: [Int]
        let rowEvidence: [Int]
        let rowBad: [Int]
        let rowBlankPrevBad: [Int]
        let rowDiffSum: [Int]
    }

    private func scanBlockRows(shift: Int) -> BlockRowMetrics? {
        let overlap = height - abs(shift)
        guard overlap >= minOverlap else { return nil }
        let prevOffset = max(0, shift)
        let currOffset = max(0, -shift)
        let margin = max(4, overlap / 20)
        let b = Self.block

        var rowYStarts: [Int] = []
        var rowEvidence: [Int] = []
        var rowBad: [Int] = []
        var rowBlankPrevBad: [Int] = []
        var rowDiffSum: [Int] = []

        prev.withUnsafeBufferPointer { p in
            curr.withUnsafeBufferPointer { c in
                var by = margin
                while by + b <= overlap - margin {
                    var ev = 0
                    var bd = 0
                    var bpb = 0
                    var diffTotal = 0
                    var bx = x0
                    while bx + b <= x1 {
                        if dynamicMask[((by + currOffset + b / 2) / b) * maskCols + (bx - x0 + b / 2) / b] {
                            bx += b
                            continue
                        }
                        var d = 0
                        var pLo = 255, pHi = 0, cLo = 255, cHi = 0
                        for yy in 0..<b {
                            let pr = (by + yy + prevOffset) * width + bx
                            let cr = (by + yy + currOffset) * width + bx
                            for xx in 0..<b {
                                let pv = Int(p[pr + xx]), cv = Int(c[cr + xx])
                                let diff = pv - cv
                                d += diff < 0 ? -diff : diff
                                if pv < pLo { pLo = pv }
                                if pv > pHi { pHi = pv }
                                if cv < cLo { cLo = cv }
                                if cv > cHi { cHi = cv }
                            }
                        }
                        diffTotal += d
                        let pRange = pHi - pLo
                        let cRange = cHi - cLo
                        let isBad = d > Self.badBlockMAD * b * b
                        if isBad {
                            bd += 1
                            if pRange < 18 {
                                bpb += 1
                            }
                        }
                        if isBad || pRange >= Self.textureRange || cRange >= Self.textureRange {
                            ev += 1
                        }
                        bx += b
                    }
                    rowYStarts.append(by)
                    rowEvidence.append(ev)
                    rowBad.append(bd)
                    rowBlankPrevBad.append(bpb)
                    rowDiffSum.append(diffTotal)
                    by += b
                }
            }
        }
        guard !rowYStarts.isEmpty else { return nil }
        return BlockRowMetrics(
            overlap: overlap,
            margin: margin,
            prevOffset: prevOffset,
            rowYStarts: rowYStarts,
            rowEvidence: rowEvidence,
            rowBad: rowBad,
            rowBlankPrevBad: rowBlankPrevBad,
            rowDiffSum: rowDiffSum
        )
    }

    /// 通道 2：局部连续稳定锚点带匹配（防半屏广告/懒加载突变断层，同时严防同模板不同编号卡片误接）
    private func chooseByContiguousAnchor(
        candidates: Set<Int>,
        expectedPx: Int,
        allowNegative: Bool,
        enforceWindow: Bool
    ) -> Choice? {
        struct BandMatch {
            let shift: Int
            let bandEvidence: Int
            let bandBad: Int
            let score: Int
            let bandHeightPx: Int
        }

        let maxWindowTol = max(140, expectedPx)
        var matches: [BandMatch] = []

        for shift in candidates where abs(shift) <= maxShift {
            if !allowNegative && shift < 0 { continue }
            if enforceWindow && shift > 0 && abs(shift - expectedPx) > maxWindowTol {
                continue
            }
            guard let metrics = scanBlockRows(shift: shift) else { continue }
            let rowCount = metrics.rowYStarts.count
            let minBandHeightPx = min(120, max(64, metrics.overlap / 4))
            let minRows = max(8, (minBandHeightPx + Self.block - 1) / Self.block)
            guard rowCount >= minRows else { continue }

        let bestBandTexturedMin = 4
        let minBandEvidence = max(18, maskCols * 3 / 4)
        // 检查所有连续洁净行区间（允许偶发单个单块闪烁）
            var bestBandEv = 0
            var bestBandBad = 0
            var bestBandRows = 0

            var r = 0
            while r < rowCount {
                let isClean = metrics.rowBad[r] == 0 || (metrics.rowEvidence[r] >= 8 && metrics.rowBad[r] == 1)
                if !isClean {
                    r += 1
                    continue
                }
                let start = r
                var evSum = 0
                var badSum = 0
                var texturedRows = 0
                while r < rowCount {
                    let cleanNow = metrics.rowBad[r] == 0 || (metrics.rowEvidence[r] >= 8 && metrics.rowBad[r] == 1)
                    if !cleanNow { break }
                    evSum += metrics.rowEvidence[r]
                    badSum += metrics.rowBad[r]
                    if metrics.rowEvidence[r] >= 2 { texturedRows += 1 }
                    r += 1
                }
                let len = r - start
                let badRatio = evSum > 0 ? Double(badSum) / Double(evSum) : 1.0
                if len >= minRows && texturedRows >= bestBandTexturedMin && badRatio <= 0.03 {
                    if evSum > bestBandEv {
                        bestBandEv = evSum
                        bestBandBad = badSum
                        bestBandRows = len
                    }
                }
            }

            guard bestBandEv >= minBandEvidence else { continue }

            let score = bestBandEv - bestBandBad * 6
            matches.append(BandMatch(
                shift: shift,
                bandEvidence: bestBandEv,
                bandBad: bestBandBad,
                score: score,
                bandHeightPx: bestBandRows * Self.block
            ))
        }

        guard !matches.isEmpty else { return nil }
        matches.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return abs(a.shift - expectedPx) < abs(b.shift - expectedPx)
        }
        let best = matches[0]

        // 严格防同模板卡片/重复边框错接：遍历所有其他非邻近峰值（不受中间元素顺序影响），任一接近 88% 即拒绝冒险拼接
        if matches.contains(where: { abs($0.shift - best.shift) > 20 && Double($0.bandEvidence) >= Double(best.bandEvidence) * 0.88 }) {
            return nil
        }

        // 严格区分「真实白框懒加载升级」与「大弹窗遮挡/跳页恰好留出一小条同背景区域」：
        // 若在通道 1 失败的前提下通道 2 命中在位移 ~0（abs(shift) < 16），必须同时满足 isPureLazyLoadUpgradeAtZeroShift()，
        // 否则（例如全屏/大半屏弹窗遮挡只露出一小段旧正文）绝不冒充 .stationary 吞掉，交由上层正常记为 miss 弹出恢复条！
        if best.shift <= -16 { return .behind(-best.shift) }
        if abs(best.shift) < 16 {
            return isPureLazyLoadUpgradeAtZeroShift() ? .stationary : nil
        }
        return .shift(best.shift)
    }

    /// 计算最佳无撕裂切缝位置（返回 prev 帧坐标系下的 Y 坐标）。
    /// - 若重叠区存在「上帧空白占位 → 当前帧实图加载」变化段，且其上方处于可安全回溯覆盖范围内，
    ///   自动将切缝上移到变化区上方洁净行，用完整实图覆盖掉空白占位，绝不留下半白半彩断层。
    /// - 否则在可安全范围内寻找远离变化区的连续洁净低误差行，绝不在变化区内部下刀。
    func bestSeamAnchorInPrev(shift: Int, maxTrimInPrev: Int) -> Int {
        let defaultMid = max(shift + 20, min(height - 20, (shift + height) / 2))
        guard shift > 0, let metrics = scanBlockRows(shift: shift) else {
            return defaultMid
        }
        let loY = max(shift + metrics.margin, height - max(20, maxTrimInPrev))
        let hiY = height - metrics.margin
        guard loY < hiY else { return defaultMid }

        let rowCount = metrics.rowYStarts.count
        let blockSize = Self.block
        func prevY(at row: Int) -> Int {
            metrics.prevOffset + metrics.rowYStarts[row] + blockSize / 2
        }

        // 1. 识别主要的变化区与「空白转实图」增量段
        var firstDirtyRow: Int?
        var lastDirtyRow: Int?
        var blankToRichTotal = 0
        for r in 0..<rowCount {
            blankToRichTotal += metrics.rowBlankPrevBad[r]
            if metrics.rowBad[r] > 0 {
                if firstDirtyRow == nil { firstDirtyRow = r }
                lastDirtyRow = r
            }
        }

        // 2. 收集所有严格洁净（连续两行 bad == 0）的候选安全缝隙行
        var cleanRowCandidates: [(row: Int, prevY: Int, diff: Int)] = []
        for r in 0..<rowCount {
            let prevClean = (r == 0 || metrics.rowBad[r - 1] == 0)
            let nextClean = (r + 1 == rowCount || metrics.rowBad[r + 1] == 0)
            guard metrics.rowBad[r] == 0 && prevClean && nextClean else { continue }
            let py = prevY(at: r)
            guard py >= loY && py <= hiY else { continue }
            cleanRowCandidates.append((r, py, metrics.rowDiffSum[r]))
        }

        guard !cleanRowCandidates.isEmpty else {
            return max(loY, min(hiY, defaultMid))
        }

        // 3. 若检测到明显的「白框变实图」（且变化区上方在可安全回溯覆盖范围内仍有洁净锚点）：
        //    切缝尽量上移到变化区上方洁净带的底部附近，用新帧完整广告/图片覆盖掉已拼末尾的空白占位。
        if blankToRichTotal >= 6, let firstDirty = firstDirtyRow {
            let dirtyTopPrevY = metrics.prevOffset + metrics.rowYStarts[firstDirty]
            let aboveDirty = cleanRowCandidates.filter { $0.prevY <= dirtyTopPrevY - 4 }
            if let bestAbove = aboveDirty.max(by: { a, b in
                if a.prevY != b.prevY { return a.prevY < b.prevY }
                return a.diff > b.diff
            }) {
                return bestAbove.prevY
            }
            // 若变化区贴近 overlap 顶部边缘（firstDirty <= 1）导致 cleanRowCandidates 未收录，
            // 从紧贴 tightLo 到 dirtyTopPrevY 扫描最早连续干净窄带即可安全覆盖
            let tightLo = max(shift + 4, height - max(20, maxTrimInPrev))
            let searchHi = min(dirtyTopPrevY - 4, hiY)
            if firstDirty <= 1 && searchHi >= tightLo {
                // 向上扫描一直到 tightLo，找一个从最上面 tightLo 开始就连续干净、直到突变前的最后干净行！
                var topCleanY: Int? = nil
                var y = tightLo
                while y <= searchHi {
                    if isCleanStrip(prevY: y, shift: shift) {
                        topCleanY = y
                        y += 4
                    } else {
                        break
                    }
                }
                if let cleanAnchor = topCleanY {
                    return cleanAnchor
                }
            }
        }

        // 4. 若变化区上方无法完整覆盖（比如广告顶部已滚出视野），只选变化区下方的洁净行，或离中点最近的最稳定洁净行
        if let lastDirty = lastDirtyRow {
            let dirtyBottomPrevY = metrics.prevOffset + metrics.rowYStarts[lastDirty] + blockSize
            let belowDirty = cleanRowCandidates.filter { $0.prevY >= dirtyBottomPrevY + 4 }
            if !belowDirty.isEmpty {
                // 优先取靠近中点、但避开变化区的洁净带
                let chosen = belowDirty.min { a, b in
                    let da = abs(a.prevY - defaultMid)
                    let db = abs(b.prevY - defaultMid)
                    if abs(da - db) > blockSize * 2 { return da < db }
                    return a.diff < b.diff
                }
                if let chosen { return chosen.prevY }
            }
        }

        let bestGeneral = cleanRowCandidates.min { a, b in
            let da = abs(a.prevY - defaultMid)
            let db = abs(b.prevY - defaultMid)
            if abs(da - db) > blockSize * 2 { return da < db }
            return a.diff < b.diff
        }
        return bestGeneral?.prevY ?? max(loY, min(hiY, defaultMid))
    }

    private func isCleanStrip(prevY: Int, shift: Int) -> Bool {
        let currY = prevY - shift
        guard prevY >= 2, prevY + 4 <= height, currY >= 2, currY + 4 <= height else { return false }
        var diff = 0
        var count = 0
        for dy in -2...2 {
            let pr = (prevY + dy) * width
            let cr = (currY + dy) * width
            for x in x0..<x1 {
                diff += abs(Int(prev[pr + x]) - Int(curr[cr + x]))
                count += 1
            }
        }
        return count > 0 && Double(diff) / Double(count) <= 6.0
    }

    /// 校验 shift=0 时是否属于纯粹的「空白占位加载出实图」（绝不把突然盖上来的深色弹窗当成懒加载升级而污染原文）
    func isPureLazyLoadUpgradeAtZeroShift() -> Bool {
        guard let metrics = scanBlockRows(shift: 0) else { return false }
        var totalBad = 0
        var totalBlankPrevBad = 0
        for r in 0..<metrics.rowYStarts.count {
            totalBad += metrics.rowBad[r]
            totalBlankPrevBad += metrics.rowBlankPrevBad[r]
        }
        return totalBlankPrevBad >= 8 && Double(totalBlankPrevBad) >= Double(max(1, totalBad)) * 0.72
    }

    /// 页面内容上移 shift 像素时，重叠区里"对不上"的块数与"有内容"的块数。
    /// shift 为负表示页面在参考帧上方 -shift 像素（参考帧第 y 行对应当前帧第 y - shift 行）
    func alignment(shift: Int) -> (bad: Int, evidence: Int)? {
        let overlap = height - abs(shift)
        guard overlap >= minOverlap else { return nil }
        let prevOffset = max(0, shift), currOffset = max(0, -shift)
        let margin = max(4, overlap / 20)
        let b = Self.block
        var bad = 0, evidence = 0
        // 提前放弃：对不上的块已超过"整块重叠区都算有内容也不可能被接受"的数量，就不必再算（减少逐像素比较的耗时）
        let blocksInOverlap = max(1, ((overlap - 2 * margin) / b) * ((x1 - x0) / b))
        let hopeless = Int(Double(blocksInOverlap) * Self.maxBadRatio) + 2
        prev.withUnsafeBufferPointer { p in
            curr.withUnsafeBufferPointer { c in
                var by = margin
                while by + b <= overlap - margin {
                    var bx = x0
                    while bx + b <= x1 {
                        if dynamicMask[((by + currOffset + b / 2) / b) * maskCols + (bx - x0 + b / 2) / b] {
                            bx += b
                            continue
                        }
                        var d = 0
                        var pLo = 255, pHi = 0, cLo = 255, cHi = 0
                        for yy in 0..<b {
                            let pr = (by + yy + prevOffset) * width + bx
                            let cr = (by + yy + currOffset) * width + bx
                            for xx in 0..<b {
                                let pv = Int(p[pr + xx]), cv = Int(c[cr + xx])
                                let diff = pv - cv
                                d += diff < 0 ? -diff : diff
                                if pv < pLo { pLo = pv }
                                if pv > pHi { pHi = pv }
                                if cv < cLo { cLo = cv }
                                if cv > cHi { cHi = cv }
                            }
                        }
                        let isBad = d > Self.badBlockMAD * b * b
                        if isBad { bad += 1 }
                        if bad > hopeless { return }
                        if isBad || pHi - pLo >= Self.textureRange || cHi - cLo >= Self.textureRange { evidence += 1 }
                        bx += b
                    }
                    by += b
                }
            }
        }
        return (bad, evidence)
    }

    // MARK: - 行指纹快速筛选

    /// 按每行指纹在 1...upTo 的全部位移里快速比较，返回最像的 count 个位移（同分时取接近预计的，结果确定）。
    /// behind 为 true 时比较负位移（页面在参考帧上方），返回负数
    func topProfileShifts(count: Int, upTo: Int, expectedPx: Int, behind: Bool = false) -> [Int] {
        let limit = min(upTo, maxShift)
        guard limit >= 1 else { return [] }
        var scored: [(shift: Int, score: Double)] = []
        scored.reserveCapacity(limit)
        prevRows.withUnsafeBufferPointer { p in
            currRows.withUnsafeBufferPointer { c in
                for k in 1...limit {
                    let shift = behind ? -k : k
                    let overlap = height - k
                    let margin = max(4, overlap / 20)
                    let po = behind ? 0 : k, co = behind ? k : 0
                    var sum: Int64 = 0
                    for y in margin..<(overlap - margin) {
                        let pr = (y + po) * Self.bands, cr = (y + co) * Self.bands
                        for k in 0..<Self.bands {
                            let d = Int64(p[pr + k]) - Int64(c[cr + k])
                            sum += d < 0 ? -d : d
                        }
                    }
                    scored.append((shift, Double(sum) / Double((overlap - 2 * margin) * Self.bands)))
                }
            }
        }
        return scored.sorted {
            if $0.score != $1.score { return $0.score < $1.score }
            return abs($0.shift - expectedPx) < abs($1.shift - expectedPx)
        }.prefix(count).map(\.shift)
    }

    /// 在 around 附近 ±radius 内，按行指纹最像的 keep 个位移
    func bestProfileShifts(around center: Int, radius: Int, keep: Int) -> [Int] {
        let lo = max(1, center - radius), hi = min(maxShift, center + radius)
        guard lo <= hi else { return [] }
        var scored: [(shift: Int, score: Double)] = []
        for shift in lo...hi {
            scored.append((shift, profileScore(shift: shift)))
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            return a.shift < b.shift
        }
        return scored.prefix(keep).map { $0.shift }
    }

    private func profileScore(shift: Int) -> Double {
        let overlap = height - shift
        let margin = max(4, overlap / 20)
        guard overlap - 2 * margin > 0 else { return .greatestFiniteMagnitude }
        var sum: Int64 = 0
        for y in margin..<(overlap - margin) {
            let pr = (y + shift) * Self.bands, cr = y * Self.bands
            for k in 0..<Self.bands {
                let d = Int64(prevRows[pr + k]) - Int64(currRows[cr + k])
                sum += d < 0 ? -d : d
            }
        }
        return Double(sum) / Double((overlap - 2 * margin) * Self.bands)
    }

    // MARK: - 图像预处理

    private static func rowSignatures(_ px: [UInt8], width: Int, height: Int, x0: Int, x1: Int) -> [Int32] {
        var out = [Int32](repeating: 0, count: height * bands)
        let span = max(1, (x1 - x0) / bands)
        for y in 0..<height {
            let row = y * width
            for k in 0..<bands {
                var sum: Int32 = 0
                let start = x0 + k * span
                for x in start..<min(x1, start + span) { sum += Int32(px[row + x]) }
                out[y * bands + k] = sum
            }
        }
        return out
    }

    private static func gray(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(
                data: buf.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .low
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return pixels
    }
}
