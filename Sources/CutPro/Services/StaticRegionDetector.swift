import CoreGraphics
import Foundation

/// 识别长截图选区里"滚动时不动"的部分（浏览器顶栏、微信标题栏 / 输入框 / 左侧会话列表、网站吸顶导航）。
///
/// 对比滚动前后两帧，把每一行 / 列分成三类：
/// - **固定**：有纹理，且这些纹理前后完全没变（真正的界面栏）；
/// - **在动**：大量像素发生变化（滚动的内容）；
/// - **中性**：空白，或变化很少（偶尔才有字的边缘列、固定栏里一小块跳动的字）——既不算固定栏，也不当作边界。
/// 从四条边向内扫，固定栏只算到最后一条"固定"为止，内侧空白留给滚动区，避免误裁内容。
/// 结果只是候选，最终由拼接器能否接上来确认（见 `LongImageStitcher.appendFrame`）。
enum StaticRegionDetector {
    enum Result: Equatable {
        /// 前后两帧几乎没变化，或变化太局部（如原地动图），不足以判断
        case noMovement
        /// 整个选区都在滚动，无需裁剪
        case fullFrame
        /// 只有该区域（像素坐标，左上原点）在滚动
        case crop(CGRect)
    }

    private enum LineKind { case fixed, moving, neutral }

    /// 单个像素视为"变化"的灰度差阈值
    private static let pixelDiffThreshold = 14
    /// 相邻像素差超过此值算一个纹理边缘
    private static let edgeThreshold = 24
    /// 一条线至少要有这么多纹理边缘才算"有纹理"
    private static let minEdges = 6
    /// 变化像素占比超过此值算"在动"
    private static let movingFraction = 0.12
    /// 纹理边缘中发生变化的比例不超过此值，才算"固定"
    private static let maxFixedEdgeChange = 0.2
    /// 分隔线与相邻线的最小色差
    private static let dividerContrast = 10
    /// 连续多少条"在动"才认定到达滚动区边界
    private static let boundaryRun = 3
    /// 每条边的固定栏最多占选区的比例
    private static let maxBandFraction = 0.45
    /// 滚动区域至少占选区的比例
    private static let minScrollFraction = 0.30
    /// 滚动区域里有内容的行中，在动的比例至少要达到此值（排除原地动图）
    private static let minMovingCoverage = 0.6

    static func detect(before: CGImage, after: CGImage) -> Result {
        guard before.width == after.width, before.height == after.height else { return .noMovement }
        // 大选区先缩小一半再识别（约快 4 倍），结果按 2 倍换回原图像素；固定栏边界误差不超过 1px
        let factor = before.width * before.height > 600_000 ? 2 : 1
        let w = before.width / factor, h = before.height / factor
        guard w >= 32, h >= 32 else { return .noMovement }
        let result = detectAt(a: gray(before, width: w, height: h), b: gray(after, width: w, height: h), w: w, h: h)
        guard factor > 1, case .crop(let rect) = result else { return result }
        let left = Int(rect.minX) * factor
        let top = Int(rect.minY) * factor
        let right = (w - Int(rect.maxX)) * factor
        let bottom = (h - Int(rect.maxY)) * factor
        return .crop(CGRect(x: left, y: top, width: before.width - left - right, height: before.height - top - bottom))
    }

    private static func detectAt(a: [UInt8], b: [UInt8], w: Int, h: Int) -> Result {
        let grid = Grid(a: a, b: b, width: w)

        // 第 1 遍：整行粗扫，得到大致的上下固定栏
        let rows0 = (0..<h).map { grid.rowKind(y: $0, x0: 0, x1: w) }
        guard rows0.filter({ $0 == .moving }).count >= max(8, h / 20) else { return .noMovement }
        let rowDividers0 = (0..<h).map { grid.isRowDivider(y: $0, x0: 0, x1: w) }
        var top = bandSize(rows0, dividers: rowDividers0, fromStart: true)
        var bottom = bandSize(rows0, dividers: rowDividers0, fromStart: false)
        guard h - top - bottom >= Int(Double(h) * minScrollFraction) else { return .noMovement }

        // 第 2 遍：在滚动行范围内扫列，得到左右固定栏
        let cols = (0..<w).map { grid.colKind(x: $0, y0: top, y1: h - bottom) }
        let colDividers = (0..<w).map { grid.isColDivider(x: $0, y0: top, y1: h - bottom) }
        let left = bandSize(cols, dividers: colDividers, fromStart: true)
        let right = bandSize(cols, dividers: colDividers, fromStart: false)
        guard w - left - right >= Int(Double(w) * minScrollFraction) else { return .noMovement }

        // 第 3 遍：排除左右栏后重扫行，避免侧栏的固定纹理把内容行误判成固定
        let rows = (0..<h).map { grid.rowKind(y: $0, x0: left, x1: w - right) }
        let rowDividers = (0..<h).map { grid.isRowDivider(y: $0, x0: left, x1: w - right) }
        top = bandSize(rows, dividers: rowDividers, fromStart: true)
        bottom = bandSize(rows, dividers: rowDividers, fromStart: false)
        guard h - top - bottom >= Int(Double(h) * minScrollFraction) else { return .noMovement }

        // 原地动图只会让一小段行在动；真正的滚动会让滚动区里绝大多数有内容的行都在动
        var contentRows = 0, movingRows = 0
        for y in top..<(h - bottom) {
            switch rows[y] {
            case .moving: movingRows += 1; contentRows += 1
            case .fixed: contentRows += 1
            case .neutral: if grid.hasTexture(y: y, x0: left, x1: w - right) { contentRows += 1 }
            }
        }
        guard contentRows > 0, Double(movingRows) / Double(contentRows) >= minMovingCoverage else { return .noMovement }

        if top == 0 && bottom == 0 && left == 0 && right == 0 { return .fullFrame }
        return .crop(CGRect(x: left, y: top, width: w - left - right, height: h - top - bottom))
    }

    /// 从一条边向内扫描：遇到连续 boundaryRun 条"在动"即停；固定栏只算到最后一条"固定"为止。
    /// 若这一侧确实有固定栏，其后紧跟的分隔线（如会话列表与聊天区之间的竖线）也算进固定栏，
    /// 分隔线之后的空白仍留给滚动区。没有固定栏的一侧，分隔线不起作用。
    private static func bandSize(_ kinds: [LineKind], dividers: [Bool], fromStart: Bool) -> Int {
        let count = kinds.count
        let limit = Int(Double(count) * maxBandFraction)
        var run = 0
        var lastFixed = -1
        var movingAfterFixed = false
        var steps = 0
        while steps < limit {
            let kind = kinds[fromStart ? steps : count - 1 - steps]
            if kind == .moving {
                run += 1
                movingAfterFixed = true
                if run >= boundaryRun { break }
            } else {
                run = 0
                let i = fromStart ? steps : count - 1 - steps
                if kind == .fixed || (lastFixed >= 0 && dividers[i]) {
                    lastFixed = steps
                    movingAfterFixed = false
                }
            }
            steps += 1
        }
        // 扫到上限都没遇到滚动边界：只有"固定栏之后全是空白"（如聊天区暂时只有右侧气泡）才认，
        // 否则这一侧没有可信的边界（如原地动图周围的静止内容），不裁
        if run < boundaryRun {
            guard lastFixed >= 0, !movingAfterFixed, steps - (lastFixed + 1) >= 8 else { return 0 }
        }
        let band = lastFixed + 1
        return band >= 4 ? band : 0
    }

    private struct Grid {
        let a: [UInt8]
        let b: [UInt8]
        let width: Int

        func rowKind(y: Int, x0: Int, x1: Int) -> LineKind {
            let off = y * width
            return kind(count: x1 - x0) { off + x0 + $0 }
        }

        func colKind(x: Int, y0: Int, y1: Int) -> LineKind {
            kind(count: y1 - y0) { (y0 + $0) * width + x }
        }

        /// 分隔线：自身前后完全没变，且与相邻一侧的线在几乎整段上都有明显色差
        func isRowDivider(y: Int, x0: Int, x1: Int) -> Bool {
            let n = x1 - x0
            guard n > 8 else { return false }
            return divider(count: n,
                           index: { y * width + x0 + $0 },
                           neighborBefore: y > 0 ? { (y - 1) * width + x0 + $0 } : nil,
                           neighborAfter: y + 1 < a.count / width ? { (y + 1) * width + x0 + $0 } : nil)
        }

        func isColDivider(x: Int, y0: Int, y1: Int) -> Bool {
            let n = y1 - y0
            guard n > 8 else { return false }
            return divider(count: n,
                           index: { (y0 + $0) * width + x },
                           neighborBefore: x > 0 ? { (y0 + $0) * width + x - 1 } : nil,
                           neighborAfter: x + 1 < width ? { (y0 + $0) * width + x + 1 } : nil)
        }

        private func divider(count: Int, index: (Int) -> Int,
                             neighborBefore: ((Int) -> Int)?, neighborAfter: ((Int) -> Int)?) -> Bool {
            var changed = 0, contrastBefore = 0, contrastAfter = 0
            for i in 0..<count {
                let idx = index(i)
                let pa = Int(a[idx])
                if abs(pa - Int(b[idx])) > pixelDiffThreshold { changed += 1 }
                if let nb = neighborBefore, abs(pa - Int(a[nb(i)])) > dividerContrast { contrastBefore += 1 }
                if let na = neighborAfter, abs(pa - Int(a[na(i)])) > dividerContrast { contrastAfter += 1 }
            }
            guard Double(changed) / Double(count) <= 0.005 else { return false }
            let need = Double(count) * 0.8
            return Double(contrastBefore) >= need || Double(contrastAfter) >= need
        }

        func hasTexture(y: Int, x0: Int, x1: Int) -> Bool {
            let off = y * width
            var edges = 0
            for x in (x0 + 1)..<max(x0 + 1, x1) {
                if abs(Int(a[off + x]) - Int(a[off + x - 1])) > edgeThreshold
                    || abs(Int(b[off + x]) - Int(b[off + x - 1])) > edgeThreshold {
                    edges += 1
                    if edges >= 2 { return true }
                }
            }
            return false
        }

        private func kind(count: Int, index: (Int) -> Int) -> LineKind {
            guard count > 1 else { return .neutral }
            var changed = 0, edges = 0, changedEdges = 0
            var prev = Int(a[index(0)])
            for i in 0..<count {
                let idx = index(i)
                let pa = Int(a[idx])
                let isChanged = abs(pa - Int(b[idx])) > pixelDiffThreshold
                if isChanged { changed += 1 }
                if i > 0 && abs(pa - prev) > edgeThreshold {
                    edges += 1
                    if isChanged { changedEdges += 1 }
                }
                prev = pa
            }
            if Double(changed) / Double(count) > movingFraction { return .moving }
            if edges >= minEdges && Double(changedEdges) / Double(edges) <= maxFixedEdgeChange { return .fixed }
            return .neutral
        }
    }

    private static func gray(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(
                data: buf.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .none
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return pixels
    }
}
