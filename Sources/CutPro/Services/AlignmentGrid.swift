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
