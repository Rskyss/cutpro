import AppKit
import Foundation

/// 合并后的 OCR 语义块（保留原图单行字高与行数信息，防止多行段落合并后字号暴涨）
struct MergedOCRBlock: Equatable {
    let text: String
    /// 左上角归一化区域（0...1）
    let normalizedTopLeftRect: CGRect
    /// 原文平均单行归一化高度（0...1），用于严格锚定与统一译文字号
    var normalizedLineHeight: CGFloat
    let lineCount: Int
}

/// 单个可原位覆盖、可自由划词复制的翻译文本块
struct InlineTranslatedField: Identifiable, Equatable {
    let id: UUID
    let sourceText: String
    let translatedText: String
    /// 左上角归一化区域（0...1）；艺术字走视觉兜底无法定位时为 nil
    let normalizedTopLeftRect: CGRect?
    /// 原文归一化单行高度（0...1）；用于将译文字号锚定在原图字体大小
    let normalizedLineHeight: CGFloat
    /// 安全向右可舒展的最大右边界（0...1，已避开同行其他文字与非同色边框/图标）
    let normalizedMaxRightX: CGFloat
    /// 采样得到的局部背景填充色（用于原位抹平原文）
    let backgroundColor: NSColor
    /// 根据底色明度匹配的高对比文字色
    let textColor: NSColor

    init(
        id: UUID = UUID(),
        sourceText: String,
        translatedText: String,
        normalizedTopLeftRect: CGRect?,
        normalizedLineHeight: CGFloat = 0,
        normalizedMaxRightX: CGFloat? = nil,
        backgroundColor: NSColor = NSColor(srgbRed: 0x1B/255, green: 0x1C/255, blue: 0x20/255, alpha: 1),
        textColor: NSColor = .white
    ) {
        self.id = id
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.normalizedTopLeftRect = normalizedTopLeftRect
        self.normalizedLineHeight = normalizedLineHeight > 0
            ? normalizedLineHeight
            : (normalizedTopLeftRect?.height ?? 0)
        self.normalizedMaxRightX = normalizedMaxRightX ?? (normalizedTopLeftRect?.maxX ?? 1.0)
        self.backgroundColor = backgroundColor
        self.textColor = textColor
    }
}

/// 原位翻译的智能自然段合并器：仅合并真正写满折行的连续段落，严格保护独立菜单项/短标签与左右双栏
enum InlineTranslationBlockMerger {
    private struct ParagraphCluster {
        var text: String
        var lastLineText: String
        var unionRect: CGRect
        var lastLineRect: CGRect
        var firstLineMinX: CGFloat
        var averageLineHeight: CGFloat
        var lineCount: Int
    }

    static func merge(blocks: [OCRTextBlock]) -> [OCRTextBlock] {
        mergeWithMetrics(blocks: blocks).map {
            OCRTextBlock(text: $0.text, normalizedTopLeftRect: $0.normalizedTopLeftRect)
        }
    }

    static func mergeWithMetrics(blocks: [OCRTextBlock]) -> [MergedOCRBlock] {
        let valid = blocks.compactMap { block -> OCRTextBlock? in
            let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  block.normalizedTopLeftRect.width > 0.001,
                  block.normalizedTopLeftRect.height > 0.001 else {
                return nil
            }
            return OCRTextBlock(text: trimmed, normalizedTopLeftRect: block.normalizedTopLeftRect)
        }
        guard !valid.isEmpty else { return [] }

        // 严格弱序两步阅读排序：先按确定性全序 (minY, minX) 排序，再线性按行带分桶并在桶内按 minX 排序
        let sorted = sortBlocksInReadingOrder(valid)

        var clusters: [ParagraphCluster] = []

        for block in sorted {
            let rect = block.normalizedTopLeftRect
            if let matchIdx = bestMatchingClusterIndex(for: block, in: clusters) {
                var c = clusters[matchIdx]
                c.text = joinLines(c.text, block.text)
                c.lastLineText = block.text
                c.unionRect = c.unionRect.union(rect)
                c.lastLineRect = rect
                c.averageLineHeight = (c.averageLineHeight * CGFloat(c.lineCount) + rect.height) / CGFloat(c.lineCount + 1)
                c.lineCount += 1
                clusters[matchIdx] = c
            } else {
                clusters.append(
                    ParagraphCluster(
                        text: block.text,
                        lastLineText: block.text,
                        unionRect: rect,
                        lastLineRect: rect,
                        firstLineMinX: rect.minX,
                        averageLineHeight: rect.height,
                        lineCount: 1
                    )
                )
            }
        }

        let rawMerged = clusters.map {
            MergedOCRBlock(
                text: $0.text,
                normalizedTopLeftRect: $0.unionRect,
                normalizedLineHeight: $0.averageLineHeight,
                lineCount: $0.lineCount
            )
        }
        return sortMergedBlocksInReadingOrder(rawMerged, rowToleranceRatio: 0.35)
    }

    private static func bestMatchingClusterIndex(for block: OCRTextBlock, in clusters: [ParagraphCluster]) -> Int? {
        let rect = block.normalizedTopLeftRect
        var bestIdx: Int?
        var bestScore: CGFloat = .greatestFiniteMagnitude

        for (idx, cluster) in clusters.enumerated() {
            let prev = cluster.lastLineRect
            let minH = max(0.001, min(cluster.averageLineHeight, rect.height))
            let maxH = max(cluster.averageLineHeight, rect.height)

            // 1. 字高比校验：避免把大标题与小正文误合并
            guard maxH / minH <= 1.35 else { continue }

            // 2. 紧凑行距校验：真正段落折行行距紧凑，独立侧栏菜单项之间间距明显更宽
            let verticalGap = rect.minY - prev.maxY
            guard verticalGap >= -minH * 0.30, verticalGap <= maxH * 0.52 else { continue }

            // 3. 水平重叠校验：左右两栏之间无水平重叠，直接隔离
            let overlapLeft = max(cluster.unionRect.minX, rect.minX)
            let overlapRight = min(cluster.unionRect.maxX, rect.maxX)
            let overlapW = overlapRight - overlapLeft
            let minW = max(0.001, min(cluster.unionRect.width, rect.width))
            guard overlapW >= minW * 0.20 else { continue }

            // 4. 左对齐/首行缩进合理范围校验
            let leftDiffToFirst = abs(rect.minX - cluster.firstLineMinX)
            let leftDiffToPrev = abs(rect.minX - prev.minX)
            let maxIndentTolerance = max(maxH * 2.0, 0.06)
            guard min(leftDiffToFirst, leftDiffToPrev) <= maxIndentTolerance else { continue }

            // 5. 短标签/菜单列表保护：只有前一行真正“写满并自然折行”才合并，避免把上下独立菜单项（如 Projects / Cut）误拼成一句
            guard looksLikeWrappedParagraphLine(prevText: cluster.lastLineText, prevRect: prev, nextRect: rect) else {
                continue
            }

            let score = abs(verticalGap) + min(leftDiffToFirst, leftDiffToPrev) * 0.5
            if score < bestScore {
                bestScore = score
                bestIdx = idx
            }
        }
        return bestIdx
    }

    /// 判断上一行是否像自然段折行（而非独立的短菜单项/短标题）
    private static func looksLikeWrappedParagraphLine(prevText: String, prevRect: CGRect, nextRect: CGRect) -> Bool {
        let trimmed = prevText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // 若上一行明显比下一行短且未占满半屏，说明上一行提前结束（独立标题或短列表项）
        if prevRect.width < 0.42 && prevRect.width < nextRect.width * 0.88 {
            return false
        }

        // 若上一行宽度占选区超过 42%，通常为连续长句折行
        if prevRect.width >= 0.42 {
            return true
        }

        // 窄栏/小框场景：只有当上一行含多词长句或连贯标点（非 1~2 词菜单标签）才允许合并
        let hasContinuationPunct = trimmed.hasSuffix(",") || trimmed.hasSuffix("，") || trimmed.hasSuffix("、") || trimmed.hasSuffix("-")
        if hasContinuationPunct {
            return true
        }
        let hasCJK = trimmed.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        if hasCJK {
            return trimmed.count >= 12
        }
        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return wordCount >= 4 && trimmed.count >= 20
    }

    /// 严格弱序阅读顺序排序：先按 (minY, minX) 确定性全序，再线性划行带并在同行内严格按 minX 排序
    private static func sortBlocksInReadingOrder(_ blocks: [OCRTextBlock], rowToleranceRatio: CGFloat = 0.45) -> [OCRTextBlock] {
        guard blocks.count > 1 else { return blocks }
        let byTop = blocks.sorted { lhs, rhs in
            let r1 = lhs.normalizedTopLeftRect
            let r2 = rhs.normalizedTopLeftRect
            if r1.minY != r2.minY { return r1.minY < r2.minY }
            if r1.minX != r2.minX { return r1.minX < r2.minX }
            if r1.height != r2.height { return r1.height < r2.height }
            return r1.width < r2.width
        }

        var rows: [[OCRTextBlock]] = []
        var rowRefMidY: [CGFloat] = []
        var rowRefHeight: [CGFloat] = []

        for block in byTop {
            let rect = block.normalizedTopLeftRect
            if let lastMidY = rowRefMidY.last, let lastH = rowRefHeight.last {
                let threshold = min(lastH, rect.height) * rowToleranceRatio
                if abs(rect.midY - lastMidY) <= threshold {
                    rows[rows.count - 1].append(block)
                    continue
                }
            }
            rows.append([block])
            rowRefMidY.append(rect.midY)
            rowRefHeight.append(rect.height)
        }

        var result: [OCRTextBlock] = []
        result.reserveCapacity(blocks.count)
        for row in rows {
            let sortedRow = row.sorted { lhs, rhs in
                let r1 = lhs.normalizedTopLeftRect
                let r2 = rhs.normalizedTopLeftRect
                if r1.minX != r2.minX { return r1.minX < r2.minX }
                return r1.minY < r2.minY
            }
            result.append(contentsOf: sortedRow)
        }
        return result
    }

    private static func sortMergedBlocksInReadingOrder(_ blocks: [MergedOCRBlock], rowToleranceRatio: CGFloat = 0.35) -> [MergedOCRBlock] {
        guard blocks.count > 1 else { return blocks }
        let byTop = blocks.sorted { lhs, rhs in
            let r1 = lhs.normalizedTopLeftRect
            let r2 = rhs.normalizedTopLeftRect
            if r1.minY != r2.minY { return r1.minY < r2.minY }
            if r1.minX != r2.minX { return r1.minX < r2.minX }
            if r1.height != r2.height { return r1.height < r2.height }
            return r1.width < r2.width
        }

        var rows: [[MergedOCRBlock]] = []
        var rowRefMidY: [CGFloat] = []
        var rowRefHeight: [CGFloat] = []

        for block in byTop {
            let rect = block.normalizedTopLeftRect
            if let lastMidY = rowRefMidY.last, let lastH = rowRefHeight.last {
                let threshold = min(lastH, rect.height) * rowToleranceRatio
                if abs(rect.midY - lastMidY) <= threshold {
                    rows[rows.count - 1].append(block)
                    continue
                }
            }
            rows.append([block])
            rowRefMidY.append(rect.midY)
            rowRefHeight.append(rect.height)
        }

        var result: [MergedOCRBlock] = []
        result.reserveCapacity(blocks.count)
        for row in rows {
            let sortedRow = row.sorted { lhs, rhs in
                let r1 = lhs.normalizedTopLeftRect
                let r2 = rhs.normalizedTopLeftRect
                if r1.minX != r2.minX { return r1.minX < r2.minX }
                return r1.minY < r2.minY
            }
            result.append(contentsOf: sortedRow)
        }
        return result
    }

    private static func joinLines(_ existing: String, _ nextLine: String) -> String {
        guard let lastChar = existing.last, let firstChar = nextLine.first else {
            return existing + nextLine
        }
        if lastChar == "-" && firstChar.isASCII && firstChar.isLetter {
            return existing + nextLine
        }
        let needsSpace = shouldInsertSpaceBetween(lastChar, and: firstChar)
        return needsSpace ? "\(existing) \(nextLine)" : "\(existing)\(nextLine)"
    }

    private static func shouldInsertSpaceBetween(_ lhs: Character, and rhs: Character) -> Bool {
        if lhs.isWhitespace || rhs.isWhitespace { return false }
        let lhsASCIIWordOrPunct = lhs.isASCII && (lhs.isLetter || lhs.isNumber || ",.;:!?)]}\"'".contains(lhs))
        let rhsASCIIWordOrOpen = rhs.isASCII && (rhs.isLetter || rhs.isNumber || "([{\"'".contains(rhs))
        return lhsASCIIWordOrPunct && rhsASCIIWordOrOpen
    }
}

/// 同层级字号归一化引擎：消除 Vision OCR 因有无下伸字母（g/p/y vs AI）造成的单行高度微小波动，
/// 让同一视觉层级的菜单/正文译文字号 100% 整齐划一，同时保留大标题的层级差异
enum InlineTranslationLayoutNormalizer {
    static func normalizeLineHeights(_ blocks: [MergedOCRBlock]) -> [MergedOCRBlock] {
        guard blocks.count >= 2 else { return blocks }
        var result = blocks

        // 按单行高度升序排列原索引（确定性严格弱序）
        let sortedIndices = blocks.indices.sorted { lhs, rhs in
            let h1 = blocks[lhs].normalizedLineHeight
            let h2 = blocks[rhs].normalizedLineHeight
            if h1 != h2 { return h1 < h2 }
            return lhs < rhs
        }

        var groups: [[Int]] = []
        var groupBaseHeight: CGFloat = 0

        for idx in sortedIndices {
            let h = max(0.0001, blocks[idx].normalizedLineHeight)
            if groups.isEmpty {
                groups.append([idx])
                groupBaseHeight = h
            } else if h / groupBaseHeight <= 1.28 {
                groups[groups.count - 1].append(idx)
            } else {
                groups.append([idx])
                groupBaseHeight = h
            }
        }

        // 每组取中位数单行高度作为该视觉层级的统一字高
        for group in groups {
            let heights = group.map { blocks[$0].normalizedLineHeight }.sorted()
            let median = heights[heights.count / 2]
            for idx in group {
                result[idx].normalizedLineHeight = median
            }
        }
        return result
    }
}

/// 极简划词选择状态模型（鼠标自由拖选/双击划词复制优先，未划词时复制全部译文）
struct InlineTranslationSelectionModel: Equatable {
    private(set) var draggedText: String = ""

    var trimmedDraggedText: String {
        draggedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasDraggedText: Bool {
        !trimmedDraggedText.isEmpty
    }

    var hasActiveSelection: Bool {
        hasDraggedText
    }

    var copyButtonTitle: String {
        hasDraggedText ? tr("复制划选", "Copy Selection") : tr("复制译文", "Copy Translation")
    }

    mutating func setDraggedText(_ text: String) {
        draggedText = text
    }

    mutating func clearAll() {
        draggedText = ""
    }

    /// 计算最终复制纯文本（优先复制鼠标划选文字，未划选时复制全部译文）
    func copyPayload(for fields: [InlineTranslatedField]) -> String {
        if hasDraggedText {
            return trimmedDraggedText
        }
        return fields
            .map(\.translatedText)
            .joined(separator: "\n")
    }
}

/// 原位翻译高精度采底色、坐标映射、同底色舒展与高清 Retina 绘制引擎（画布展示与导出 1:1 严格一致）
enum InlineTranslationRenderer {
    struct SampledFieldStyle {
        let backgroundColor: NSColor
        let textColor: NSColor
    }

    /// 将左上角归一化矩形转换为 AppKit 左下角坐标系的选区局部矩形（自动做微扩防残边与越界裁切）
    static func fieldRectInSelection(
        normalizedTopLeftRect norm: CGRect,
        selectionSize: CGSize,
        expandInsets: CGSize = .zero
    ) -> CGRect {
        let raw = CGRect(
            x: norm.origin.x * selectionSize.width,
            y: (1.0 - norm.origin.y - norm.height) * selectionSize.height,
            width: norm.width * selectionSize.width,
            height: norm.height * selectionSize.height
        ).insetBy(dx: -expandInsets.width, dy: -expandInsets.height)
        return raw.intersection(CGRect(origin: .zero, size: selectionSize))
    }

    /// 计算某个译文字段在选区内的最终覆盖框（若译文略宽于原词且右侧存在安全的同底色空白区，平滑向右舒展以保持原图单行字号不折断）
    static func resolvedBoxRect(
        for field: InlineTranslatedField,
        in selectionSize: CGSize
    ) -> CGRect {
        guard let norm = field.normalizedTopLeftRect else { return .zero }
        let base = fieldRectInSelection(
            normalizedTopLeftRect: norm,
            selectionSize: selectionSize,
            expandInsets: CGSize(width: 4, height: 3)
        )
        guard base.width >= 10, base.height >= 10 else { return base }

        let lineHeightPt = field.normalizedLineHeight > 0
            ? field.normalizedLineHeight * selectionSize.height
            : base.height
        let targetFont = anchorFontSize(forLineHeightPt: lineHeightPt)
        let maxRightPt = min(selectionSize.width - 4, max(base.maxX, field.normalizedMaxRightX * selectionSize.width))
        let maxAllowedW = max(base.width, maxRightPt - base.minX)

        // 判断译文在原始宽度下以原图字号是否装得下
        let baseTextW = max(8, base.width - 8)
        let baseTextH = max(10, base.height - 4)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: targetFont, weight: .regular),
            .paragraphStyle: makeParagraphStyle()
        ]
        let nsText = field.translatedText as NSString
        let measuredAtBase = nsText.boundingRect(
            with: NSSize(width: baseTextW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )

        if measuredAtBase.height <= baseTextH + 1 && measuredAtBase.width <= baseTextW + 1 {
            return base
        }

        // 需要额外宽度时，仅按译文实际所需宽度向右安全舒展，绝不超过探测到的同底色空白上限
        guard maxAllowedW > base.width + 2 else { return base }
        let singleLineMeasured = nsText.size(withAttributes: attrs)
        let desiredW = min(maxAllowedW, max(base.width, ceil(singleLineMeasured.width) + 12))
        return CGRect(x: base.minX, y: base.minY, width: desiredW, height: base.height)
    }

    /// 探测某文本块右侧可安全向右舒展的最大归一化 X 坐标（自动避开同行右侧文字与任何非同色图标/分割线/卡片边缘）
    static func safeMaxRightX(
        for normalizedRect: CGRect,
        allBlocks: [CGRect],
        backgroundColor: NSColor,
        in sourceImage: NSImage
    ) -> CGFloat {
        guard let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return normalizedRect.maxX
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return safeMaxRightX(
            for: normalizedRect,
            allBlocks: allBlocks,
            backgroundColor: backgroundColor,
            imageSize: sourceImage.size,
            bitmap: bitmap
        )
    }

    static func safeMaxRightX(
        for normalizedRect: CGRect,
        allBlocks: [CGRect],
        backgroundColor: NSColor,
        imageSize: CGSize,
        bitmap: NSBitmapImageRep
    ) -> CGFloat {
        guard imageSize.width > 10, imageSize.height > 10,
              bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
            return normalizedRect.maxX
        }

        // 1. 先检查同行右侧是否存在其他文字块（留 1.5% 安全间距）
        var hardRightX: CGFloat = 0.98
        for other in allBlocks {
            guard other != normalizedRect else { continue }
            let vOverlap = min(normalizedRect.maxY, other.maxY) - max(normalizedRect.minY, other.minY)
            if vOverlap > 0 && other.minX > normalizedRect.maxX - 0.005 {
                hardRightX = min(hardRightX, max(normalizedRect.maxX, other.minX - 0.015))
            }
        }
        guard hardRightX > normalizedRect.maxX + 0.01 else {
            return normalizedRect.maxX
        }

        // 2. 向右逐格像素色差探测，遇到竖线/图标/按钮边框立刻刹停
        let bgSRGB = backgroundColor.usingColorSpace(.sRGB) ?? backgroundColor
        let sx = CGFloat(bitmap.pixelsWide) / imageSize.width
        let sy = CGFloat(bitmap.pixelsHigh) / imageSize.height

        let startXPt = normalizedRect.maxX * imageSize.width + 4
        let limitXPt = hardRightX * imageSize.width
        let topYPt = normalizedRect.minY * imageSize.height
        let midYPt = normalizedRect.midY * imageSize.height
        let botYPt = normalizedRect.maxY * imageSize.height
        let sampleYs = [topYPt, midYPt, botYPt]

        var safeXPt = normalizedRect.maxX * imageSize.width
        var xPt = startXPt
        let stepPt: CGFloat = 5.0

        while xPt <= limitXPt {
            let px = max(0, min(bitmap.pixelsWide - 1, Int((xPt * sx).rounded())))
            var allMatch = true
            for yTopDown in sampleYs {
                let py = max(0, min(bitmap.pixelsHigh - 1, Int((yTopDown * sy).rounded())))
                if let c = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                    let dr = c.redComponent - bgSRGB.redComponent
                    let dg = c.greenComponent - bgSRGB.greenComponent
                    let db = c.blueComponent - bgSRGB.blueComponent
                    let dist = sqrt(dr * dr + dg * dg + db * db)
                    if dist > 0.085 {
                        allMatch = false
                        break
                    }
                }
            }
            if !allMatch {
                // 在障碍边缘前预留 4pt 呼吸边距
                safeXPt = max(normalizedRect.maxX * imageSize.width, xPt - 4)
                break
            }
            safeXPt = xPt
            xPt += stepPt
        }

        return min(hardRightX, max(normalizedRect.maxX, safeXPt / imageSize.width))
    }

    /// 基于源图采样某个文字块外缘背景色与高对比文字色
    static func sampleStyle(for normalizedTopLeftRect: CGRect, in sourceImage: NSImage) -> SampledFieldStyle {
        guard let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return SampledFieldStyle(
                backgroundColor: NSColor(srgbRed: 0x1B/255, green: 0x1C/255, blue: 0x20/255, alpha: 1),
                textColor: .white
            )
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return sampleStyle(for: normalizedTopLeftRect, imageSize: sourceImage.size, bitmap: bitmap)
    }

    static func sampleStyle(
        for normalizedTopLeftRect: CGRect,
        imageSize: CGSize,
        bitmap: NSBitmapImageRep
    ) -> SampledFieldStyle {
        let rect = fieldRectInSelection(
            normalizedTopLeftRect: normalizedTopLeftRect,
            selectionSize: imageSize,
            expandInsets: CGSize(width: 3, height: 2)
        )
        let bg = sampleBackgroundColor(in: rect, imageSize: imageSize, bitmap: bitmap)
        let text = contrastingTextColor(for: bg)
        return SampledFieldStyle(backgroundColor: bg, textColor: text)
    }

    /// 由原图单行像素高度推算目标字号（Vision 行框高度通常为字号的 ~1.28 倍）
    static func anchorFontSize(forLineHeightPt lineHeightPt: CGFloat) -> CGFloat {
        min(max(lineHeightPt * 0.78, 10.5), 24.0)
    }

    /// 计算文本在指定矩形内完整容纳的最优字号：优先严格锁定原图单行字号，仅在内容确实塞不下时向下微调（最低 9pt）
    static func fittedFontSize(
        for text: String,
        in containerSize: CGSize,
        preferredLineHeight: CGFloat? = nil
    ) -> CGFloat {
        let availableW = max(8, containerSize.width)
        let availableH = max(12, containerSize.height)
        let nsText = text as NSString
        let paragraph = makeParagraphStyle()

        let startCap: CGFloat
        if let lineH = preferredLineHeight, lineH > 4 {
            // 严格锚定原图单行字号，绝不因多行合并导致字号翻倍暴涨
            startCap = anchorFontSize(forLineHeightPt: lineH)
        } else {
            startCap = min(max(availableH * 0.68, 11.0), 24.0)
        }

        var fontSize = startCap
        while fontSize > 9.0 {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                .paragraphStyle: paragraph
            ]
            let measured = nsText.boundingRect(
                with: NSSize(width: availableW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            if measured.height <= availableH + 1 && measured.width <= availableW + 1 {
                return fontSize
            }
            fontSize -= 0.75
        }
        return 9.0
    }

    /// 画布交互层与导出渲染器共用的视觉兜底卡片尺寸计算（1:1 一致）
    static func fallbackCardRect(for text: String, in selectionSize: CGSize) -> CGRect {
        let pad: CGFloat = 10
        let maxW = max(60, selectionSize.width - pad * 2)
        let maxH = max(40, selectionSize.height - pad * 2)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .paragraphStyle: makeParagraphStyle()
        ]
        let measured = (text as NSString).boundingRect(
            with: NSSize(width: max(20, maxW - 24), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let cardW = min(maxW, max(150, measured.width + 28))
        let cardH = min(maxH, max(40, measured.height + 22))
        return CGRect(
            x: (selectionSize.width - cardW) / 2,
            y: (selectionSize.height - cardH) / 2,
            width: cardW,
            height: cardH
        ).integral
    }

    static func makeParagraphStyle() -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        p.alignment = .left
        p.lineSpacing = 1.5
        return p
    }

    /// 在当前 AppKit 绘图上下文（以选区左下角为原点）高清绘制全部原位译文块（用于导出高清图片）
    static func drawFields(
        _ fields: [InlineTranslatedField],
        in selectionSize: CGSize,
        comparingAllOriginal: Bool = false
    ) {
        guard !comparingAllOriginal else { return }

        let locatedFields = fields.filter { $0.normalizedTopLeftRect != nil }
        if !locatedFields.isEmpty {
            for field in locatedFields {
                let box = resolvedBoxRect(for: field, in: selectionSize)
                guard box.width >= 10, box.height >= 10 else { continue }

                // 100% 不透明实底采色填充，彻底抹平原文杜绝透底残影
                field.backgroundColor.withAlphaComponent(1.0).setFill()
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()

                let textRect = box.insetBy(dx: 4, dy: 2)
                let preferredLineH = field.normalizedLineHeight > 0
                    ? field.normalizedLineHeight * selectionSize.height
                    : nil
                let fontSize = fittedFontSize(
                    for: field.translatedText,
                    in: textRect.size,
                    preferredLineHeight: preferredLineH
                )
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                    .foregroundColor: field.textColor,
                    .paragraphStyle: makeParagraphStyle()
                ]
                let nsText = field.translatedText as NSString
                let measured = nsText.boundingRect(
                    with: NSSize(width: textRect.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs
                )
                let yOffset = max(0, (textRect.height - measured.height) / 2)
                let drawRect = CGRect(
                    x: textRect.minX,
                    y: textRect.minY + yOffset,
                    width: textRect.width,
                    height: min(textRect.height, measured.height + 2)
                )
                nsText.draw(
                    with: drawRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                    attributes: attrs
                )
            }
        } else if let fallback = fields.first {
            let cardRect = fallbackCardRect(for: fallback.translatedText, in: selectionSize)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.95),
                .paragraphStyle: makeParagraphStyle()
            ]
            NSColor(srgbRed: 0x16/255, green: 0x17/255, blue: 0x1B/255, alpha: 0.92).setFill()
            NSBezierPath(roundedRect: cardRect, xRadius: 9, yRadius: 9).fill()
            NSColor.white.withAlphaComponent(0.18).setStroke()
            let stroke = NSBezierPath(roundedRect: cardRect, xRadius: 9, yRadius: 9)
            stroke.lineWidth = 1
            stroke.stroke()
            (fallback.translatedText as NSString).draw(
                with: cardRect.insetBy(dx: 12, dy: 9),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: attrs
            )
        }
    }

    private static func sampleBackgroundColor(in rect: CGRect, imageSize: CGSize, bitmap: NSBitmapImageRep) -> NSColor {
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return .white }
        let sx = CGFloat(bitmap.pixelsWide) / max(imageSize.width, 1)
        let sy = CGFloat(bitmap.pixelsHigh) / max(imageSize.height, 1)

        // 采样外缘 10 个点并采用中位数通道值，避开偶发边框/相邻图标/文字笔画的脏色干扰
        let pts: [CGPoint] = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX + rect.width * 0.25, y: rect.minY),
            CGPoint(x: rect.minX + rect.width * 0.75, y: rect.maxY)
        ]

        var reds: [CGFloat] = []
        var greens: [CGFloat] = []
        var blues: [CGFloat] = []

        for p in pts {
            let px = max(0, min(bitmap.pixelsWide - 1, Int((p.x * sx).rounded())))
            let py = max(0, min(bitmap.pixelsHigh - 1, Int(((imageSize.height - p.y) * sy).rounded())))
            if let c = bitmap.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                reds.append(c.redComponent)
                greens.append(c.greenComponent)
                blues.append(c.blueComponent)
            }
        }
        guard !reds.isEmpty else { return .white }
        reds.sort()
        greens.sort()
        blues.sort()
        let mid = reds.count / 2
        return NSColor(srgbRed: reds[mid], green: greens[mid], blue: blues[mid], alpha: 1.0)
    }

    private static func contrastingTextColor(for bg: NSColor) -> NSColor {
        let srgb = bg.usingColorSpace(.sRGB) ?? bg
        let lum = 0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent
        return lum > 0.55
            ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1.0)
            : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.98, alpha: 1.0)
    }
}
