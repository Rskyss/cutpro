import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// 硬件加速无损 PNG 编码与轻量降采样工具（全流程基于 CoreGraphics / ImageIO，可在任意后台线程安全运行）
enum LosslessPNGEncoder {
    /// 直接将 CGImage 编码为无损 PNG 数据，避免中间生成巨型未压缩 TIFF 占用数百 MB 内存
    static func encode(_ cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// 线程安全的图片等比降采样（仅用 CGContext，不触碰 AppKit 主线程图形上下文）
    static func downscale(_ cgImage: CGImage, maxPixelDimension: Int) -> CGImage {
        let w = cgImage.width
        let h = cgImage.height
        let longest = max(w, h)
        guard longest > maxPixelDimension, maxPixelDimension >= 16 else { return cgImage }

        let scale = Double(maxPixelDimension) / Double(longest)
        let targetW = max(1, Int((Double(w) * scale).rounded()))
        let targetH = max(1, Int((Double(h) * scale).rounded()))
        return resize(cgImage, targetWidth: targetW, targetHeight: targetH, quality: .medium) ?? cgImage
    }

    static func resize(
        _ cgImage: CGImage,
        targetWidth: Int,
        targetHeight: Int,
        quality: CGInterpolationQuality = .medium
    ) -> CGImage? {
        guard targetWidth > 0, targetHeight > 0 else { return nil }
        let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = quality
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage()
    }
}

/// 侧边预览窗口使用的轻量分段缩略切片（单张尺寸极小，彻底规避显卡 16,384px 单图高度上限崩溃）
struct PreviewSlicePayload {
    let id: UUID
    let cgImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

/// 控速滚动时 CutPro 自己知道推了多少：把预计位移告诉拼接器，避免同模板卡片在大步长下被错认成更小的位移
struct StitchShiftHint {
    let expectedPx: Int
    let tolerancePx: Int
    let allowBehind: Bool

    init(expectedPx: Int, tolerancePx: Int, allowBehind: Bool = false) {
        self.expectedPx = expectedPx
        self.tolerancePx = tolerancePx
        self.allowBehind = allowBehind
    }
}

/// 单帧拼接结果状态
enum StitchAppendOutcome: Equatable {
    /// shiftPx：本次拼接对应的页面真实位移（像素），供控速滚动校准步长
    case appended(totalWidth: Int, totalHeight: Int, segmentCount: Int, reachedLimit: Bool, shiftPx: Int)
    /// 页面在已拼末尾上方 px 像素（漏截后用户往回滚过了头）：不拼接，继续往下推
    case behind(px: Int)
    case stationary
    case missedOverlap(consecutiveMisses: Int)
    case reachedMaxHeight(limitPx: Int)
}

/// 滚动长截图发动机快照（供 UI 安全同步）
struct StitcherSnapshot {
    let totalWidth: Int
    /// 含顶部固定栏在内的成品高度（仅用于显示）
    let totalHeight: Int
    /// 参与拼接的滚动区域在选区内的位置（像素，左上原点）；整块滚动时为整个选区
    let scrollRectInFrame: CGRect
    let segmentCount: Int
    let consecutiveMissCount: Int
    let previewSlices: [PreviewSlicePayload]
}

/// 单段长图切片记录（采集期仅存增量高清切片与轻量预览缩略图，延迟至导出时再合成完整长图）
private struct StitchSegment {
    let id: UUID
    var sliceImage: CGImage
    var previewCGImage: CGImage
    /// 本段拼接时从前序保留段底部裁掉的尾部切片，以及若跨小段覆盖时被弹出的完整尾部小段列表
    let overwrittenPrevTail: CGImage?
    let removedTailSegments: [StitchSegment]
    let replacedPrevID: UUID?

    init(
        id: UUID,
        sliceImage: CGImage,
        previewCGImage: CGImage,
        overwrittenPrevTail: CGImage?,
        removedTailSegments: [StitchSegment] = [],
        replacedPrevID: UUID? = nil
    ) {
        self.id = id
        self.sliceImage = sliceImage
        self.previewCGImage = previewCGImage
        self.overwrittenPrevTail = overwrittenPrevTail
        self.removedTailSegments = removedTailSegments
        self.replacedPrevID = replacedPrevID
    }
}

/// 滚动长截图无损高清无缝拼接引擎（采集期 O(1) 零全图重绘 + 防纯白留白误接 + 无损无限撤销 + 极限高度护栏）
actor LongImageStitcher {
    static let maxPixelHeight = 64_000
    static let warningPixelHeight = 54_000
    private static let maxPreviewPixelWidth = 520

    private var segments: [StitchSegment] = []
    private var lastRawGray: [UInt8]?
    private var sampleWidth: Int = 0
    private var sampleHeight: Int = 0
    private var baseFrameWidth: Int = 0
    private var baseFrameHeight: Int = 0
    private var lastReferenceFrame: CGImage?
    private var consecutiveMissCount: Int = 0
    private(set) var totalPixelHeight: Int = 0
    private(set) var totalPixelWidth: Int = 0

    // MARK: 选区固定栏（顶栏 / 底栏 / 侧栏）处理
    /// 会话首帧（完整选区，未裁剪），用于和第一次滚动后的画面对比找出不动的部分
    private var firstFullFrame: CGImage?
    /// 已确认的滚动区域（选区内像素坐标）；nil 表示整块选区都参与拼接
    private var scrollCrop: CGRect?
    /// 是否已经确定"有没有固定栏"
    private var fixedRegionResolved = false
    /// 成品顶部保留一次的固定顶栏（只取滚动区域对应的那几列；底栏和侧栏不保留）
    private var fixedHeader: (id: UUID, image: CGImage, preview: CGImage)?

    func snapshotState() -> StitcherSnapshot {
        var slices: [PreviewSlicePayload] = []
        if let header = fixedHeader {
            slices.append(PreviewSlicePayload(
                id: header.id,
                cgImage: header.preview,
                pixelWidth: header.preview.width,
                pixelHeight: header.preview.height
            ))
        }
        slices += segments.map {
            PreviewSlicePayload(
                id: $0.id,
                cgImage: $0.previewCGImage,
                pixelWidth: $0.previewCGImage.width,
                pixelHeight: $0.previewCGImage.height
            )
        }
        let fullFrameRect = CGRect(x: 0, y: 0, width: baseFrameWidth, height: baseFrameHeight)
        return StitcherSnapshot(
            totalWidth: totalPixelWidth,
            totalHeight: totalPixelHeight + (fixedHeader?.image.height ?? 0),
            scrollRectInFrame: scrollCrop ?? fullFrameRect,
            segmentCount: segments.count,
            consecutiveMissCount: consecutiveMissCount,
            previewSlices: slices
        )
    }

    func reset() {
        resetCore()
        firstFullFrame = nil
        scrollCrop = nil
        fixedRegionResolved = false
        fixedHeader = nil
    }

    private func resetCore() {
        segments.removeAll()
        lastRawGray = nil
        sampleWidth = 0
        sampleHeight = 0
        baseFrameWidth = 0
        baseFrameHeight = 0
        lastReferenceFrame = nil
        consecutiveMissCount = 0
        totalPixelHeight = 0
        totalPixelWidth = 0
    }

    /// 撤销最后一次拼接分段（恢复前一段被裁掉的尾部与被覆盖的小段，并自下而上重建标准一屏参考帧）
    @discardableResult
    func undoLastSegment() -> StitcherSnapshot {
        guard segments.count > 1 else { return snapshotState() }
        let removed = segments.removeLast()

        if let tail = removed.overwrittenPrevTail {
            let prevIdx = segments.count - 1
            let prevSeg = segments[prevIdx]
            if let restored = Self.stitchVertically(top: prevSeg.sliceImage, bottom: tail) {
                segments[prevIdx] = StitchSegment(
                    id: removed.replacedPrevID ?? UUID(),
                    sliceImage: restored,
                    previewCGImage: Self.makePreviewCGImage(from: restored),
                    overwrittenPrevTail: prevSeg.overwrittenPrevTail,
                    removedTailSegments: prevSeg.removedTailSegments,
                    replacedPrevID: prevSeg.replacedPrevID
                )
            }
        }
        if !removed.removedTailSegments.isEmpty {
            segments.append(contentsOf: removed.removedTailSegments)
        }

        totalPixelHeight = segments.reduce(0) { $0 + $1.sliceImage.height }
        consecutiveMissCount = 0

        if let rebuiltRef = rebuildBottomReferenceFrame() {
            lastReferenceFrame = rebuiltRef
            let (g, sw, sh) = Self.downsampleGray(rebuiltRef)
            lastRawGray = g
            sampleWidth = sw
            sampleHeight = sh
        }
        return snapshotState()
    }

    /// 喂入一帧新抓到的完整选区图像。
    /// 第一次出现滚动时，先识别选区里不动的部分（浏览器顶栏、微信标题栏 / 输入框 / 会话列表）：
    /// 若识别出固定栏，就用裁掉固定栏后的首帧重新起头，并以本帧能否接上来确认识别结果；接不上则退回整块选区拼接。
    /// motionSamples：同一页面位置稍后再截的几张图，用来排除动图 / 动画表情（仅控速推动时对不上后的重试使用）
    func appendFrame(_ frame: CGImage, hint: StitchShiftHint? = nil, motionSamples: [CGImage] = []) -> StitchAppendOutcome {
        if segments.isEmpty {
            firstFullFrame = frame
            return appendCoreFrame(frame)
        }
        if fixedRegionResolved {
            guard let crop = scrollCrop else { return appendCoreFrame(frame, hint: hint, motionSamples: motionSamples) }
            guard let cropped = frame.cropping(to: crop) else { return .stationary }
            return appendCoreFrame(cropped, hint: hint, motionSamples: motionSamples.compactMap { $0.cropping(to: crop) })
        }
        guard let first = firstFullFrame, segments.count == 1 else {
            fixedRegionResolved = true
            firstFullFrame = nil
            return appendCoreFrame(frame, hint: hint, motionSamples: motionSamples)
        }

        switch StaticRegionDetector.detect(before: first, after: frame) {
        case .noMovement:
            return appendCoreFrame(frame, hint: hint, motionSamples: motionSamples)
        case .fullFrame:
            let outcome = appendCoreFrame(frame, hint: hint, motionSamples: motionSamples)
            if case .appended = outcome {
                fixedRegionResolved = true
                firstFullFrame = nil
            }
            return outcome
        case .crop(let rect):
            guard let croppedFirst = first.cropping(to: rect), let croppedFrame = frame.cropping(to: rect) else {
                return appendCoreFrame(frame, hint: hint, motionSamples: motionSamples)
            }
            let savedMisses = consecutiveMissCount
            resetCore()
            _ = appendCoreFrame(croppedFirst)
            let outcome = appendCoreFrame(croppedFrame, hint: hint, motionSamples: motionSamples.compactMap { $0.cropping(to: rect) })
            if case .appended = outcome {
                scrollCrop = rect
                fixedRegionResolved = true
                firstFullFrame = nil
                if rect.minY >= 1,
                   let header = first.cropping(to: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.minY)) {
                    fixedHeader = (UUID(), header, Self.makePreviewCGImage(from: header))
                }
                return outcome
            }
            // 识别结果没被拼接确认（可能误判或这一步滚得太多）：退回整块选区，仅当实际拼接成功时才锁定固定栏识别状态
            resetCore()
            _ = appendCoreFrame(first)
            consecutiveMissCount = savedMisses
            let fallbackOutcome = appendCoreFrame(frame, hint: hint, motionSamples: motionSamples)
            if case .appended = fallbackOutcome {
                fixedRegionResolved = true
                firstFullFrame = nil
            }
            return fallbackOutcome
        }
    }

    /// 控速推动时挑选位移（原图像素）：粗略比较找到的位置只用来凑候选，挑选与"有没有动"都交给 AlignmentGrid
    private func selectShiftWithHint(
        hint: StitchShiftHint,
        grid: AlignmentGrid,
        errorsByShift: [(shift: Int, err: Double, hasValidTexture: Bool)],
        maxMatchedError: Double,
        scaleY: Double
    ) -> AlignmentGrid.Choice {
        var minima: [(px: Int, err: Double)] = []
        for i in 0..<errorsByShift.count {
            let item = errorsByShift[i]
            guard item.hasValidTexture, item.err < maxMatchedError else { continue }
            let prevErr = i > 0 ? errorsByShift[i - 1].err : Double.greatestFiniteMagnitude
            let nextErr = i + 1 < errorsByShift.count ? errorsByShift[i + 1].err : Double.greatestFiniteMagnitude
            guard item.err <= prevErr && item.err <= nextErr else { continue }
            minima.append((Int((Double(item.shift) * scaleY).rounded()), item.err))
        }
        let coarse = minima.sorted { $0.err < $1.err }.map(\.px)
        // 预计值不可信时（撤销 / 暂停 / 抓屏失败后，容差被放到两屏）：不用精确推动量，也不按推动距离盲接空白段
        let estimateReliable = hint.tolerancePx < grid.height
        // 排除了动图（对不上后的重试）：在预计附近逐像素比较，最多 ±0.4 屏
        let denseRadius = grid.dynamicBlockCount > 0 ? min(hint.tolerancePx, grid.height * 2 / 5) : 0
        let candidates = grid.gatherCandidates(
            expectedPx: hint.expectedPx,
            includeExact: estimateReliable,
            coarseShiftsPx: coarse,
            coarseRadius: Int(scaleY.rounded(.up)),
            denseRadius: denseRadius,
            allowBehind: hint.allowBehind
        )
        // 排除过动图时禁止按推动距离盲接：被排除的块对任何位移都"不出错"，会让剩下内容很少的画面看起来像空白
        return grid.choose(
            candidates: candidates,
            expectedPx: hint.expectedPx,
            allowBlankFallback: estimateReliable && grid.dynamicBlockCount == 0,
            allowBehind: hint.allowBehind
        )
    }

    /// 喂入一帧（已按滚动区域裁好）；采集期间仅做轻量级匹配与切片裁剪，绝不重绘整幅长图
    private func appendCoreFrame(
        _ frame: CGImage,
        hint: StitchShiftHint? = nil,
        motionSamples: [CGImage] = [],
        allowZeroShiftRefresh: Bool = true
    ) -> StitchAppendOutcome {
        // 已达单张长图极限长度时直接反馈封顶状态，绝不递增断档计数误报"滚太快"
        if totalPixelHeight >= Self.maxPixelHeight {
            return .reachedMaxHeight(limitPx: Self.maxPixelHeight)
        }

        let (gray, sw, sh) = Self.downsampleGray(frame)
        guard sw >= 16, sh >= 24 else { return .stationary }

        // 第一帧：仅在列表为空时执行初始化
        if segments.isEmpty {
            let cappedH = min(frame.height, Self.maxPixelHeight)
            let initialSlice = cappedH < frame.height
                ? (frame.cropping(to: CGRect(x: 0, y: 0, width: frame.width, height: cappedH)) ?? frame)
                : frame
            let previewCG = Self.makePreviewCGImage(from: initialSlice)
            segments = [StitchSegment(id: UUID(), sliceImage: initialSlice, previewCGImage: previewCG, overwrittenPrevTail: nil)]
            baseFrameWidth = frame.width
            baseFrameHeight = frame.height
            lastReferenceFrame = frame
            totalPixelWidth = initialSlice.width
            totalPixelHeight = initialSlice.height
            lastRawGray = gray
            sampleWidth = sw
            sampleHeight = sh
            consecutiveMissCount = 0
            return .appended(
                totalWidth: totalPixelWidth,
                totalHeight: totalPixelHeight,
                segmentCount: segments.count,
                reachedLimit: totalPixelHeight >= Self.maxPixelHeight,
                shiftPx: 0
            )
        }

        // 严禁在已有长图基础上因尺寸异常而覆盖清空用户已拼内容
        guard frame.width == baseFrameWidth, frame.height == baseFrameHeight else {
            return .stationary
        }
        if lastRawGray == nil || sw != sampleWidth || sh != sampleHeight {
            if let rebuilt = rebuildBottomReferenceFrame() {
                lastReferenceFrame = rebuilt
                let (rg, rsw, rsh) = Self.downsampleGray(rebuilt)
                lastRawGray = rg
                sampleWidth = rsw
                sampleHeight = rsh
            }
        }
        guard let prevGray = lastRawGray, sw == sampleWidth, sh == sampleHeight else {
            return .stationary
        }

        // 1. 原地不动误差判定：彻底防御 GIF 动态表情 / 光标闪烁 / 视频原地微动导致的"伪滚动"
        let safeTop = max(1, Int(Double(sh) * 0.02))
        let safeBottom = max(2, Int(Double(sh) * 0.04))
        let zeroOverlapH = max(10, sh - safeTop - safeBottom)
        let zeroShiftError = Self.bandMAD(
            prev: prevGray, prevY: safeTop,
            curr: gray, currY: safeTop,
            width: sw, bandHeight: zeroOverlapH
        )
        // 控速推动时改用原图清晰度逐块比较（AlignmentGrid）：
        // 同模板卡片恰好推了整张卡片高度时，缩小后的粗略画面几乎一样，会被误判成没动
        var alignGrid: AlignmentGrid?
        if hint != nil {
            // "有没有动"不在这里用固定门槛判断：位移 0 也作为候选，交给 AlignmentGrid.choose 统一比较
            guard let prevRef = lastReferenceFrame else { return .stationary }
            var grid = AlignmentGrid(prev: prevRef, curr: frame)
            if !motionSamples.isEmpty { grid.markDynamic(comparingWith: motionSamples) }
            alignGrid = grid
        } else if zeroShiftError < 1.8 {
            return .stationary
        } else if allowZeroShiftRefresh, let prevRef = lastReferenceFrame {
            // 手动模式先检一次原地懒加载（如页面静止时半屏白框突然加载成绿广告）：
            // 通道 2 已在 AlignmentGrid 内校验 isPureLazyLoadUpgradeAtZeroShift()，弹窗遮挡绝不误判为 .stationary
            let manualGrid = AlignmentGrid(prev: prevRef, curr: frame)
            if manualGrid.isPureLazyLoadUpgradeAtZeroShift(),
               case .stationary = manualGrid.choose(candidates: [0], expectedPx: 0, allowBlankFallback: false),
               case .stationary = manualGrid.choose(
                   candidates: manualGrid.gatherCandidates(expectedPx: 0, includeExact: false, coarseShiftsPx: [], coarseRadius: 4),
                   expectedPx: 0,
                   allowBlankFallback: false
               ) {
                refreshLatestVisibleFrameIfImproved(prevRef: prevRef, curr: frame)
                return .stationary
            }
        }

        // 2. 全重叠核心区搜索（支持 1.2% ~ 82% 屏高单次位移，全面覆盖慢速平滑滚动与快速翻滚）
        let minShift = max(2, Int(Double(sh) * 0.012))
        let maxShift = max(minShift + 2, Int(Double(sh) * 0.82))

        let prevEdgePrefix = Self.verticalEdgePrefixSum(prevGray, width: sw, height: sh)
        let currEdgePrefix = Self.verticalEdgePrefixSum(gray, width: sw, height: sh)

        // 微动防误报：若向下移动不到 minShift（不足 1.2% 屏高），且活跃文字行高度吻合，静待累积位移而不误报断档
        for smallShift in 1..<minShift where hint == nil {
            let overlapH = sh - safeTop - safeBottom - smallShift
            guard overlapH >= 12 else { continue }
            let microEdge = Self.queryVerticalEdgeEnergy(prefix: prevEdgePrefix, startY: safeTop + smallShift, bandHeight: overlapH, width: sw)
            guard microEdge >= 0.6 else { continue }
            let microErr = Self.bandEnvelopeMAD(
                prev: prevGray, prevY: safeTop + smallShift,
                curr: gray, currY: safeTop,
                width: sw, bandHeight: overlapH, prevHeight: sh
            )
            if microErr < 10.0 && Self.hasReliableActiveContentMatch(
                prev: prevGray, prevY: safeTop + smallShift,
                curr: gray, currY: safeTop,
                width: sw, bandHeight: overlapH,
                maxActiveMAD: 14.0,
                prevHeight: sh
            ) {
                return .stationary
            }
        }
        let isDisconnectedMode = consecutiveMissCount >= 3

        let minEdgeRequirement = isDisconnectedMode ? 1.2 : 0.5
        let minVarRequirement = isDisconnectedMode ? 1.5 : 0.7
        let minOverlapHRequirement = isDisconnectedMode ? max(24, Int(Double(sh) * 0.32)) : 12
        let maxMatchedError = isDisconnectedMode ? 9.5 : 18.0

        var errorsByShift: [(shift: Int, err: Double, hasValidTexture: Bool)] = []
        errorsByShift.reserveCapacity(maxShift - minShift + 1)
        var minValidErr = Double.greatestFiniteMagnitude

        for shift in minShift...maxShift {
            let currStartY = safeTop
            let currEndY = min(sh - shift, sh - safeBottom)
            let overlapH = currEndY - currStartY
            guard overlapH >= minOverlapHRequirement else { continue }
            let prevStartY = currStartY + shift
            guard prevStartY + overlapH <= sh else { continue }

            let err = Self.bandEnvelopeMAD(
                prev: prevGray, prevY: prevStartY,
                curr: gray, currY: currStartY,
                width: sw, bandHeight: overlapH, prevHeight: sh
            )

            // 铁闸 C：O(1) 校验重叠带垂直边能量 + 活跃内容行真实对齐度，彻底防止公众号大片纯白留白稀释不相关文字误接
            var validTexture = false
            if err < maxMatchedError {
                let prevEdge = Self.queryVerticalEdgeEnergy(prefix: prevEdgePrefix, startY: prevStartY, bandHeight: overlapH, width: sw)
                let currEdge = Self.queryVerticalEdgeEnergy(prefix: currEdgePrefix, startY: currStartY, bandHeight: overlapH, width: sw)
                if min(prevEdge, currEdge) >= minEdgeRequirement {
                    let prevVar = Self.bandVariance(prevGray, startY: prevStartY, width: sw, bandHeight: overlapH)
                    let currVar = Self.bandVariance(gray, startY: currStartY, width: sw, bandHeight: overlapH)
                    if min(prevVar, currVar) >= minVarRequirement {
                        validTexture = Self.hasReliableActiveContentMatch(
                            prev: prevGray, prevY: prevStartY,
                            curr: gray, currY: currStartY,
                            width: sw, bandHeight: overlapH,
                            maxActiveMAD: isDisconnectedMode ? 10.5 : 14.5,
                            prevHeight: sh
                        )
                    }
                }
            }

            errorsByShift.append((shift, err, validTexture))
            if validTexture && err < minValidErr {
                minValidErr = err
            }
        }

        let maxSafeBacktrackTrim = min(max(0, baseFrameHeight - 32), max(0, totalPixelHeight - 32))
        let chosenRefinedDeltaPx: Int
        let chosenAnchorYInPrev: Int
        let scaleYForSeam = Double(frame.height) / Double(sh)
        // 仅在“严格匹配和局部锚点带都失败”时，由上层判为异常；
        // 注意！一旦处于断档警告阶段（或者弹窗盖住页面导致整屏无法移动/变化巨大），不要在“静止/未接上”和“异常”之间反复摇摆，
        // 而是明确通过 `missedOverlap` 计数触发可复原恢复条。
        if let hint, let grid = alignGrid {
            let selection = selectShiftWithHint(
                hint: hint, grid: grid, errorsByShift: errorsByShift,
                maxMatchedError: maxMatchedError, scaleY: scaleYForSeam
            )
            let shift: Int
            switch selection {
            case .shift(let s):
                shift = s
            case .behind(let px):
                consecutiveMissCount = 0
                return .behind(px: px)
            case .stationary:
                if allowZeroShiftRefresh, let prevRef = lastReferenceFrame {
                    refreshLatestVisibleFrameIfImproved(prevRef: prevRef, curr: frame)
                }
                return .stationary
            case .none:
                consecutiveMissCount += 1
                return .missedOverlap(consecutiveMisses: consecutiveMissCount)
            }
            chosenRefinedDeltaPx = shift
            chosenAnchorYInPrev = grid.bestSeamAnchorInPrev(shift: shift, maxTrimInPrev: maxSafeBacktrackTrim)
        } else {
            // 手动慢滚（hint == nil）：优先走原有高精度全局校验；若因半屏懒加载广告等局部突变未通过，自动降级为局部连续稳定锚点带匹配
            var resolvedManually: (shift: Int, anchorY: Int)? = nil

            var passedGateA = false
            if minValidErr < maxMatchedError {
                // 铁闸 A（抗动态 GIF 表情原地闪动）：若原地其实也发生大块突变（zeroShiftError >= 8.0），交由通道 2 进一步仲裁，不直接截断成 stationary
                if minValidErr < zeroShiftError * 0.72 && (zeroShiftError - minValidErr) > 1.6 {
                    passedGateA = true
                } else if zeroShiftError < 8.0 {
                    return .stationary
                }
            }

            if passedGateA {
                // 铁闸 B（抗同模板/重复元素周期错位）
                let nearBestThreshold = max(minValidErr + max(1.5, minValidErr * 0.25), 8.5)
                var candidateShifts: [Int] = []
                for i in 0..<errorsByShift.count {
                    let item = errorsByShift[i]
                    guard item.hasValidTexture, item.err <= nearBestThreshold, item.err < maxMatchedError else { continue }
                    let prevErr = i > 0 ? errorsByShift[i - 1].err : Double.greatestFiniteMagnitude
                    let nextErr = i + 1 < errorsByShift.count ? errorsByShift[i + 1].err : Double.greatestFiniteMagnitude
                    if item.err <= prevErr && item.err <= nextErr {
                        candidateShifts.append(item.shift)
                        if candidateShifts.count >= 5 { break }
                    }
                }
                if candidateShifts.isEmpty,
                   let best = errorsByShift.filter(\.hasValidTexture).min(by: { $0.err < $1.err }),
                   best.err < maxMatchedError {
                    candidateShifts.append(best.shift)
                }

                let scaleY = Double(frame.height) / Double(sh)
                for candShift in candidateShifts {
                    let roughDeltaPx = Int((Double(candShift) * scaleY).rounded())
                    guard roughDeltaPx >= 16, roughDeltaPx < frame.height else { continue }

                    let overlapSafeTopInPrev = Int((Double(safeTop + candShift) * scaleY).rounded())
                    let overlapSafeBottomInPrev = Int((Double(sh - safeBottom) * scaleY).rounded())
                    let anchorYInPrev = max(
                        overlapSafeTopInPrev + 20,
                        min(overlapSafeBottomInPrev - 20, (overlapSafeTopInPrev + overlapSafeBottomInPrev) / 2)
                    )

                    let refinedDeltaPx: Int
                    if let prevRef = lastReferenceFrame,
                       prevRef.height >= anchorYInPrev + 12 {
                        refinedDeltaPx = Self.refineVerticalShift(
                            prev: prevRef,
                            curr: frame,
                            overlapTopInPrev: overlapSafeTopInPrev,
                            overlapBottomInPrev: overlapSafeBottomInPrev,
                            anchorYInPrev: anchorYInPrev,
                            roughShift: roughDeltaPx
                        )
                    } else {
                        refinedDeltaPx = roughDeltaPx
                    }

                    // 铁闸 E（高清逐块文字核验）
                    if let prevRef = lastReferenceFrame {
                        let overlapH_px = frame.height - refinedDeltaPx
                        if overlapH_px >= 48 && refinedDeltaPx < prevRef.height - 48 {
                            let highResOk = nil != Self.verifyHighResOverlap(
                                prev: prevRef,
                                curr: frame,
                                prevOverlapTop: refinedDeltaPx,
                                currOverlapTop: 0,
                                overlapHeight: overlapH_px,
                                strictMode: isDisconnectedMode
                            )
                            if !highResOk {
                                continue
                            }
                        }
                    }

                    let safeAnchor = lastReferenceFrame.map {
                        AlignmentGrid(prev: $0, curr: frame).bestSeamAnchorInPrev(shift: refinedDeltaPx, maxTrimInPrev: maxSafeBacktrackTrim)
                    } ?? anchorYInPrev
                    resolvedManually = (refinedDeltaPx, safeAnchor)
                    break
                }

                if resolvedManually == nil && !candidateShifts.isEmpty &&
                    candidateShifts.allSatisfy({ Int((Double($0) * scaleY).rounded()) < 16 }) {
                    return .stationary
                }
            }

            // 手动模式下，若全局校验未过（典型如 BBC 半屏懒加载广告突变），尝试局部连续稳定锚点带匹配
            if resolvedManually == nil, let prevRef = lastReferenceFrame {
                let fallbackGrid = AlignmentGrid(prev: prevRef, curr: frame)
                var coarsePx: [Int] = []
                for i in 0..<errorsByShift.count {
                    let item = errorsByShift[i]
                    guard item.err < 45 else { continue }
                    let pErr = i > 0 ? errorsByShift[i - 1].err : Double.greatestFiniteMagnitude
                    let nErr = i + 1 < errorsByShift.count ? errorsByShift[i + 1].err : Double.greatestFiniteMagnitude
                    if item.err <= pErr && item.err <= nErr {
                        coarsePx.append(Int((Double(item.shift) * scaleYForSeam).rounded()))
                    }
                }
                let fallbackCands = fallbackGrid.gatherCandidates(
                    expectedPx: 0,
                    includeExact: false,
                    coarseShiftsPx: coarsePx,
                    coarseRadius: Int(scaleYForSeam.rounded(.up))
                )
                switch fallbackGrid.choose(candidates: fallbackCands, expectedPx: 0, allowBlankFallback: false) {
                case .shift(let s):
                    let seamY = fallbackGrid.bestSeamAnchorInPrev(shift: s, maxTrimInPrev: maxSafeBacktrackTrim)
                    resolvedManually = (s, seamY)
                case .stationary:
                    if allowZeroShiftRefresh {
                        refreshLatestVisibleFrameIfImproved(prevRef: prevRef, curr: frame)
                    }
                    return .stationary
                case .behind, .none:
                    break
                }
            }

            guard let resolved = resolvedManually else {
                // 若在向下位移区未命中，检查是否为手指轻微向上回滚（画面仍在已拼末尾附近），避免误报断开
                if Self.isSmallUpwardScroll(prev: prevGray, curr: gray, safeTop: safeTop, safeBottom: safeBottom, width: sw, height: sh, edgePrefix: prevEdgePrefix) {
                    return .stationary
                }
                consecutiveMissCount += 1
                return .missedOverlap(consecutiveMisses: consecutiveMissCount)
            }

            chosenRefinedDeltaPx = resolved.shift
            chosenAnchorYInPrev = resolved.anchorY
        }
        let refinedDeltaPx = chosenRefinedDeltaPx
        let anchorYInPrev = chosenAnchorYInPrev

        // 支持一屏安全窗口内的跨小段无损回溯裁剪（例如跨 2~3 个控速小步后将整块白框占位替换为刚加载完的新广告）
        let desiredTrim = min(maxSafeBacktrackTrim, max(0, frame.height - anchorYInPrev))
        let maxTrimmableTotal = max(0, totalPixelHeight - 24)
        let targetTrim = min(desiredTrim, maxTrimmableTotal)

        var poppedTailSegments: [StitchSegment] = []
        var trimmedTail: CGImage?
        var replacedPrevID: UUID?
        var actualTrim = 0
        var workingSegments = segments
        var workingHeight = totalPixelHeight

        var remTrim = targetTrim
        while remTrim > 0, let last = workingSegments.last {
            if remTrim < last.sliceImage.height - 16 {
                let keepH = last.sliceImage.height - remTrim
                if let trimmedSlice = last.sliceImage.cropping(to: CGRect(x: 0, y: 0, width: last.sliceImage.width, height: keepH)),
                   let cutTail = last.sliceImage.cropping(to: CGRect(x: 0, y: keepH, width: last.sliceImage.width, height: remTrim)) {
                    replacedPrevID = last.id
                    trimmedTail = cutTail
                    workingSegments[workingSegments.count - 1] = StitchSegment(
                        id: UUID(),
                        sliceImage: trimmedSlice,
                        previewCGImage: Self.makePreviewCGImage(from: trimmedSlice),
                        overwrittenPrevTail: last.overwrittenPrevTail,
                        removedTailSegments: last.removedTailSegments,
                        replacedPrevID: last.replacedPrevID
                    )
                    workingHeight -= remTrim
                    actualTrim += remTrim
                    remTrim = 0
                } else {
                    break
                }
            } else if workingSegments.count > 1 && workingHeight - last.sliceImage.height >= 24 {
                let popped = workingSegments.removeLast()
                poppedTailSegments.insert(popped, at: 0)
                workingHeight -= popped.sliceImage.height
                actualTrim += popped.sliceImage.height
                remTrim -= popped.sliceImage.height
            } else {
                // 只剩首段或已接近最小保护高度：最多裁到留 24px 为止
                let maxFromLast = max(0, last.sliceImage.height - 24)
                let clampTrim = min(remTrim, maxFromLast)
                if clampTrim > 0 {
                    let keepH = last.sliceImage.height - clampTrim
                    if let trimmedSlice = last.sliceImage.cropping(to: CGRect(x: 0, y: 0, width: last.sliceImage.width, height: keepH)),
                       let cutTail = last.sliceImage.cropping(to: CGRect(x: 0, y: keepH, width: last.sliceImage.width, height: clampTrim)) {
                        replacedPrevID = last.id
                        trimmedTail = cutTail
                        workingSegments[workingSegments.count - 1] = StitchSegment(
                            id: UUID(),
                            sliceImage: trimmedSlice,
                            previewCGImage: Self.makePreviewCGImage(from: trimmedSlice),
                            overwrittenPrevTail: last.overwrittenPrevTail,
                            removedTailSegments: last.removedTailSegments,
                            replacedPrevID: last.replacedPrevID
                        )
                        workingHeight -= clampTrim
                        actualTrim += clampTrim
                    }
                }
                remTrim = 0
                break
            }
        }

        let seamInNewFromTop = max(0, frame.height - refinedDeltaPx - actualTrim)
        guard seamInNewFromTop < frame.height - 12 else { return .stationary }

        let rawAppendH = frame.height - seamInNewFromTop
        let maxAllowedAppend = Self.maxPixelHeight - workingHeight

        var appendH = rawAppendH
        var reachedLimitNow = false
        if appendH >= maxAllowedAppend {
            guard maxAllowedAppend >= 24 else {
                return .reachedMaxHeight(limitPx: Self.maxPixelHeight)
            }
            appendH = maxAllowedAppend
            reachedLimitNow = true
        }

        // 先确保新帧增量切片可成功裁取，再原子提交回溯裁剪与新增段
        guard let newSlice = frame.cropping(to: CGRect(x: 0, y: seamInNewFromTop, width: frame.width, height: appendH)) else {
            return .stationary
        }
        let newPreview = Self.makePreviewCGImage(from: newSlice)

        segments = workingSegments
        totalPixelHeight = workingHeight
        segments.append(StitchSegment(
            id: UUID(),
            sliceImage: newSlice,
            previewCGImage: newPreview,
            overwrittenPrevTail: trimmedTail,
            removedTailSegments: poppedTailSegments,
            replacedPrevID: replacedPrevID
        ))

        totalPixelHeight += newSlice.height
        if newSlice.height >= baseFrameHeight {
            lastReferenceFrame = frame
            lastRawGray = gray
        } else if let rebuiltRef = rebuildBottomReferenceFrame() {
            lastReferenceFrame = rebuiltRef
            let (rg, rsw, rsh) = Self.downsampleGray(rebuiltRef)
            lastRawGray = rg
            sampleWidth = rsw
            sampleHeight = rsh
        } else {
            lastReferenceFrame = frame
            lastRawGray = gray
        }
        consecutiveMissCount = 0

        if totalPixelHeight >= Self.maxPixelHeight {
            reachedLimitNow = true
        }

        return .appended(
            totalWidth: totalPixelWidth,
            totalHeight: totalPixelHeight,
            segmentCount: segments.count,
            reachedLimit: reachedLimitNow,
            shiftPx: refinedDeltaPx
        )
    }

    /// 供「从这里继续」使用：先尝试正常局部对齐；若画面确实完全跳走无重合，则平顺把当前画面接在已拼末尾，并清零断档状态（支持随时撤销）
    func forceAppendCurrentFrame(_ frame: CGImage) -> StitchAppendOutcome {
        if segments.isEmpty {
            firstFullFrame = frame
            return appendCoreFrame(frame)
        }
        if totalPixelHeight >= Self.maxPixelHeight {
            return .reachedMaxHeight(limitPx: Self.maxPixelHeight)
        }

        // 若此前还没解决固定栏（例如第 2 帧就断开），先在安全状态锁死整框或已有 scrollCrop，避免第 2 段直接误判整页跳走为固定栏
        fixedRegionResolved = true
        firstFullFrame = nil

        let targetFrame: CGImage
        if let crop = scrollCrop {
            guard let cropped = frame.cropping(to: crop) else { return .stationary }
            targetFrame = cropped
        } else {
            targetFrame = frame
        }

        // 若其实能够局部对齐，优先无损接上；探测期间禁止触发原地刷新副作用，避免与后续追加形成重复段
        let savedMiss = consecutiveMissCount
        let normalOutcome = appendCoreFrame(targetFrame, allowZeroShiftRefresh: false)
        switch normalOutcome {
        case .appended(_, _, _, _, let shiftPx) where shiftPx > 0:
            return normalOutcome
        case .reachedMaxHeight:
            return normalOutcome
        default:
            consecutiveMissCount = savedMiss
        }

        guard targetFrame.width == baseFrameWidth, targetFrame.height == baseFrameHeight, targetFrame.height > 16 else {
            return .stationary
        }

        let maxAllowedAppend = Self.maxPixelHeight - totalPixelHeight
        guard maxAllowedAppend >= 24 else {
            return .reachedMaxHeight(limitPx: Self.maxPixelHeight)
        }

        let appendH = min(targetFrame.height, maxAllowedAppend)
        let slice = appendH < targetFrame.height
            ? (targetFrame.cropping(to: CGRect(x: 0, y: 0, width: targetFrame.width, height: appendH)) ?? targetFrame)
            : targetFrame
        let preview = Self.makePreviewCGImage(from: slice)

        segments.append(StitchSegment(
            id: UUID(),
            sliceImage: slice,
            previewCGImage: preview,
            overwrittenPrevTail: nil
        ))
        totalPixelHeight += slice.height
        consecutiveMissCount = 0

        if slice.height >= baseFrameHeight {
            lastReferenceFrame = targetFrame
            let (g, sw, sh) = Self.downsampleGray(targetFrame)
            lastRawGray = g
            sampleWidth = sw
            sampleHeight = sh
        } else if let rebuiltRef = rebuildBottomReferenceFrame() {
            lastReferenceFrame = rebuiltRef
            let (rg, rsw, rsh) = Self.downsampleGray(rebuiltRef)
            lastRawGray = rg
            sampleWidth = rsw
            sampleHeight = rsh
        }

        let reachedLimitNow = totalPixelHeight >= Self.maxPixelHeight
        return .appended(
            totalWidth: totalPixelWidth,
            totalHeight: totalPixelHeight,
            segmentCount: segments.count,
            reachedLimit: reachedLimitNow,
            shiftPx: slice.height
        )
    }

    /// 当页面原地静止且末屏恰好被懒加载新图刷亮时，在不破坏 Reference-Segment 一致性前提下同步更新末屏片段
    private func refreshLatestVisibleFrameIfImproved(prevRef: CGImage, curr: CGImage) {
        guard segments.count >= 1,
              curr.width == baseFrameWidth,
              curr.height == baseFrameHeight,
              let last = segments.last,
              last.sliceImage.height == curr.height else {
            return
        }
        // 仅当新帧的最后一段完整铺满一屏（不会破坏分段尾接）且确实是空白占位加载出实图时原地刷新（绝不把弹窗覆盖当成升级）
        let grid = AlignmentGrid(prev: prevRef, curr: curr)
        guard case .stationary = grid.choose(candidates: [0], expectedPx: 0, allowBlankFallback: false),
              grid.isPureLazyLoadUpgradeAtZeroShift() else {
            return
        }
        segments[segments.count - 1] = StitchSegment(
            id: UUID(),
            sliceImage: curr,
            previewCGImage: Self.makePreviewCGImage(from: curr),
            overwrittenPrevTail: last.overwrittenPrevTail,
            removedTailSegments: last.removedTailSegments,
            replacedPrevID: last.replacedPrevID
        )
        lastReferenceFrame = curr
        let (g, sw, sh) = Self.downsampleGray(curr)
        lastRawGray = g
        sampleWidth = sw
        sampleHeight = sh
        consecutiveMissCount = 0
    }

    /// 仅在导出（完成复制 / 保存 / 贴图）时一次性 1:1 无损合成完整高清长图
    /// 顶部固定栏（若有）与正文在同一张画布上一次合成；正文高度受 64,000px 上限约束，顶栏另计
    func composeFinalImage() -> CGImage? {
        guard let first = segments.first else { return nil }
        let header = fixedHeader?.image
        if segments.count == 1 && header == nil { return first.sliceImage }

        let totalW = first.sliceImage.width
        let bodyH = segments.reduce(0) { $0 + $1.sliceImage.height }
        guard totalW > 0, bodyH > 0, bodyH <= Self.maxPixelHeight else { return nil }
        let totalH = bodyH + (header?.height ?? 0)

        let colorSpace = first.sliceImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .none

        var cursorY = totalH
        if let header {
            cursorY -= header.height
            ctx.draw(header, in: CGRect(x: 0, y: cursorY, width: totalW, height: header.height))
        }
        for seg in segments {
            let h = seg.sliceImage.height
            cursorY -= h
            ctx.draw(seg.sliceImage, in: CGRect(x: 0, y: cursorY, width: totalW, height: h))
        }
        return ctx.makeImage()
    }

    // MARK: - 内存与图像算法辅助

    /// 从末尾切片自下而上重建标准一屏高度（baseFrameHeight）的无损参考帧
    private func rebuildBottomReferenceFrame() -> CGImage? {
        guard !segments.isEmpty, baseFrameWidth > 0, baseFrameHeight > 0 else { return nil }
        let targetH = min(baseFrameHeight, totalPixelHeight)
        guard targetH > 0 else { return nil }
        if let last = segments.last, last.sliceImage.height == targetH {
            return last.sliceImage
        }

        let colorSpace = segments[0].sliceImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: baseFrameWidth,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .none

        var cursorY = 0
        for seg in segments.reversed() {
            let needed = targetH - cursorY
            guard needed > 0 else { break }
            let h = seg.sliceImage.height
            if h <= needed {
                ctx.draw(seg.sliceImage, in: CGRect(x: 0, y: cursorY, width: baseFrameWidth, height: h))
                cursorY += h
            } else {
                // CGImage.cropping 使用左上角原点：取最底部 needed 像素
                if let bottomPart = seg.sliceImage.cropping(to: CGRect(x: 0, y: h - needed, width: seg.sliceImage.width, height: needed)) {
                    ctx.draw(bottomPart, in: CGRect(x: 0, y: cursorY, width: baseFrameWidth, height: needed))
                }
                cursorY += needed
                break
            }
        }
        return ctx.makeImage()
    }

    private static func stitchVertically(top: CGImage, bottom: CGImage) -> CGImage? {
        let totalW = top.width
        let totalH = top.height + bottom.height
        guard totalW > 0, totalH > 0 else { return nil }
        let colorSpace = top.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.draw(top, in: CGRect(x: 0, y: bottom.height, width: totalW, height: top.height))
        ctx.draw(bottom, in: CGRect(x: 0, y: 0, width: totalW, height: bottom.height))
        return ctx.makeImage()
    }

    private static func makePreviewCGImage(from slice: CGImage) -> CGImage {
        let w = slice.width
        let h = slice.height
        guard w > maxPreviewPixelWidth else { return slice }
        let scale = Double(maxPreviewPixelWidth) / Double(w)
        let targetW = maxPreviewPixelWidth
        let targetH = max(1, Int((Double(h) * scale).rounded()))
        return LosslessPNGEncoder.resize(slice, targetWidth: targetW, targetHeight: targetH, quality: .medium) ?? slice
    }

    /// 在原始分辨率下做 ±10px 垂直位移精调：自动避开纯白留白锚点，只在有清晰文字纹理的横带上精调
    private static func refineVerticalShift(
        prev: CGImage,
        curr: CGImage,
        overlapTopInPrev: Int,
        overlapBottomInPrev: Int,
        anchorYInPrev: Int,
        roughShift: Int
    ) -> Int {
        let stripH = 28
        let cropX = Int(Double(prev.width) * 0.12)
        let cropW = max(32, Int(Double(prev.width) * 0.76))
        let sampleW = min(140, cropW)
        let radius = max(14, Int((Double(prev.height) / 180.0 * 2.2).rounded()))

        // 从重叠区（中、上、下及多等分点）挑选文字纹理最丰富的 28px 横带，避免在纯白留白上精调乱偏
        let safeLo = max(roughShift + radius, overlapTopInPrev)
        let safeHi = min(prev.height - stripH, overlapBottomInPrev - stripH)
        guard safeLo <= safeHi else { return roughShift }

        var candidatesY: [Int] = [max(safeLo, min(safeHi, anchorYInPrev - stripH / 2))]
        let span = safeHi - safeLo
        if span >= 20 {
            for frac in [0.15, 0.30, 0.50, 0.70, 0.85] {
                candidatesY.append(safeLo + Int(Double(span) * frac))
            }
        }

        var chosenPrevY = candidatesY[0]
        var chosenPrevBytes: [UInt8] = []
        var bestTextureScore = -1

        for cy in candidatesY {
            guard let stripCG = prev.cropping(to: CGRect(x: cropX, y: cy, width: cropW, height: stripH)) else { continue }
            let bytes = grayBytes(stripCG, width: sampleW, height: stripH)
            var vertScore = 0
            for y in 0..<(stripH - 1) {
                let r1 = y * sampleW
                let r2 = (y + 1) * sampleW
                for x in 0..<sampleW {
                    vertScore += abs(Int(bytes[r2 + x]) - Int(bytes[r1 + x]))
                }
            }
            if vertScore > bestTextureScore {
                bestTextureScore = vertScore
                chosenPrevY = cy
                chosenPrevBytes = bytes
            }
        }

        // 若整块重叠区垂直边缘都很弱，保持降采样粗匹配结果不乱偏移
        guard !chosenPrevBytes.isEmpty, bestTextureScore >= sampleW * stripH * 2 else {
            return roughShift
        }

        let prevY = chosenPrevY
        let searchMin = max(8, roughShift - radius)
        let searchMax = min(prevY - 1, roughShift + radius)
        guard searchMin <= searchMax else { return roughShift }

        let currTop = max(0, prevY - searchMax)
        let currBottom = min(curr.height, prevY - searchMin + stripH)
        let currSpanH = currBottom - currTop
        guard currSpanH >= stripH else { return roughShift }
        guard let currSpanCG = curr.cropping(to: CGRect(x: cropX, y: currTop, width: cropW, height: currSpanH)) else {
            return roughShift
        }
        let currBytes = grayBytes(currSpanCG, width: sampleW, height: currSpanH)

        func stripError(forShift shift: Int) -> Int? {
            let currOffsetY = (prevY - shift) - currTop
            guard currOffsetY >= 0, currOffsetY + stripH <= currSpanH else { return nil }
            var err = 0
            for y in 0..<stripH {
                let r1 = y * sampleW
                let r2 = (currOffsetY + y) * sampleW
                for x in 0..<sampleW {
                    err += abs(Int(chosenPrevBytes[r1 + x]) - Int(currBytes[r2 + x]))
                }
            }
            return err
        }

        let roughErr = stripError(forShift: roughShift) ?? Int.max
        var bestShift = roughShift
        var bestErr = roughErr
        for shift in searchMin...searchMax {
            guard let err = stripError(forShift: shift) else { continue }
            if err < bestErr {
                bestErr = err
                bestShift = shift
            }
        }
        return bestShift
    }

    private static func grayBytes(_ cg: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let cs = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(
                data: buf.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.interpolationQuality = .low
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return pixels
    }

    private static func downsampleGray(_ cgImage: CGImage) -> ([UInt8], Int, Int) {
        let maxW = 140
        let maxH = 180
        let scale = min(1.0, min(Double(maxW) / Double(max(1, cgImage.width)), Double(maxH) / Double(max(1, cgImage.height))))
        let w = max(16, Int((Double(cgImage.width) * scale).rounded()))
        let h = max(24, Int((Double(cgImage.height) * scale).rounded()))
        return (grayBytes(cgImage, width: w, height: h), w, h)
    }

    private static func verticalEdgePrefixSum(_ pixels: [UInt8], width: Int, height: Int) -> [Int] {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        var prefix = [Int](repeating: 0, count: max(1, height))
        guard height > 1, endX > startX else { return prefix }

        for y in 0..<(height - 1) {
            let row1 = y * width
            let row2 = (y + 1) * width
            var rowSum = 0
            for x in startX..<endX {
                rowSum += abs(Int(pixels[row2 + x]) - Int(pixels[row1 + x]))
            }
            prefix[y + 1] = prefix[y] + rowSum
        }
        return prefix
    }

    private static func queryVerticalEdgeEnergy(prefix: [Int], startY: Int, bandHeight: Int, width: Int) -> Double {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        let spanX = max(1, endX - startX)
        let rows = bandHeight - 1
        guard rows > 0, startY >= 0, startY + rows < prefix.count else { return 0 }
        let total = prefix[startY + rows] - prefix[startY]
        return Double(total) / Double(rows * spanX)
    }

    private static func bandVariance(_ pixels: [UInt8], startY: Int, width: Int, bandHeight: Int) -> Double {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        var sum = 0.0
        var count = 0.0
        for dy in 0..<bandHeight {
            let row = (startY + dy) * width
            for x in startX..<endX {
                sum += Double(pixels[row + x])
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        var devSum = 0.0
        for dy in 0..<bandHeight {
            let row = (startY + dy) * width
            for x in startX..<endX {
                devSum += abs(Double(pixels[row + x]) - mean)
            }
        }
        return devSum / count
    }

    private static func bandMAD(
        prev: [UInt8], prevY: Int,
        curr: [UInt8], currY: Int,
        width: Int, bandHeight: Int
    ) -> Double {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        var sum = 0
        var count = 0
        for dy in 0..<bandHeight {
            let r1 = (prevY + dy) * width
            let r2 = (currY + dy) * width
            for x in startX..<endX {
                sum += abs(Int(prev[r1 + x]) - Int(curr[r2 + x]))
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 255.0
    }

    /// 带垂直 ±1 采样行包络容错的平均误差：彻底消除锐利文字在降采样半格相位偏移时的虚高误杀
    private static func bandEnvelopeMAD(
        prev: [UInt8], prevY: Int,
        curr: [UInt8], currY: Int,
        width: Int, bandHeight: Int, prevHeight: Int
    ) -> Double {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        var sum = 0
        var count = 0
        for dy in 0..<bandHeight {
            let py = prevY + dy
            let rMid = py * width
            let rUp = max(0, py - 1) * width
            let rDn = min(prevHeight - 1, py + 1) * width
            let rCurr = (currY + dy) * width
            for x in startX..<endX {
                let p0 = Int(prev[rUp + x])
                let p1 = Int(prev[rMid + x])
                let p2 = Int(prev[rDn + x])
                let lo = min(p0, min(p1, p2))
                let hi = max(p0, max(p1, p2))
                let cv = Int(curr[rCurr + x])
                if cv < lo {
                    sum += lo - cv
                } else if cv > hi {
                    sum += cv - hi
                }
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 255.0
    }

    /// 校验重叠带中“真正有文字/图像特征的活跃行”是否确实对齐，防止大片纯白留白把不相关边角文字的误差稀释拉低
    private static func hasReliableActiveContentMatch(
        prev: [UInt8], prevY: Int,
        curr: [UInt8], currY: Int,
        width: Int, bandHeight: Int,
        maxActiveMAD: Double,
        prevHeight: Int? = nil
    ) -> Bool {
        let startX = max(1, Int(Double(width) * 0.12))
        let endX = min(width - 1, Int(Double(width) * 0.88))
        let spanX = endX - startX
        guard spanX > 0, bandHeight > 2 else { return false }

        var activeRows = 0
        var activeDiffSum = 0
        var activeCount = 0
        let maxPrevY = (prevHeight ?? (prev.count / max(1, width))) - 1

        for dy in 0..<bandHeight {
            let py = prevY + dy
            let r1 = py * width
            let r1EnvUp = max(0, py - 1) * width
            let r1EnvDn = min(maxPrevY, py + 1) * width
            let r2 = (currY + dy) * width
            var pMin = 255
            var pMax = 0
            var cMin = 255
            var cMax = 0
            var rowDiff = 0
            var pVertDiff = 0
            var cVertDiff = 0

            let hasPrevRow = dy > 0
            let r1Up = hasPrevRow ? (prevY + dy - 1) * width : r1
            let r2Up = hasPrevRow ? (currY + dy - 1) * width : r2

            for x in startX..<endX {
                let pv = Int(prev[r1 + x])
                let cv = Int(curr[r2 + x])
                if pv < pMin { pMin = pv }
                if pv > pMax { pMax = pv }
                if cv < cMin { cMin = cv }
                if cv > cMax { cMax = cv }

                let p0 = Int(prev[r1EnvUp + x])
                let p2 = Int(prev[r1EnvDn + x])
                let lo = min(p0, min(pv, p2))
                let hi = max(p0, max(pv, p2))
                if cv < lo {
                    rowDiff += lo - cv
                } else if cv > hi {
                    rowDiff += cv - hi
                }

                if hasPrevRow {
                    pVertDiff += abs(pv - Int(prev[r1Up + x]))
                    cVertDiff += abs(cv - Int(curr[r2Up + x]))
                }
            }

            let isActiveRow = (pMax - pMin >= 16)
                || (cMax - cMin >= 16)
                || (hasPrevRow && (Double(pVertDiff) / Double(spanX) >= 3.0 || Double(cVertDiff) / Double(spanX) >= 3.0))

            if isActiveRow {
                activeRows += 1
                activeDiffSum += rowDiff
                activeCount += spanX
            }
        }

        let minActiveRows = max(8, Int(Double(bandHeight) * 0.12))
        guard activeCount > 0 else { return false }
        let activeMAD = Double(activeDiffSum) / Double(activeCount)
        // 常规比例过关，或遇大面积纯白留白但少量文字行极高精准对齐时放行
        return (activeRows >= minActiveRows && activeMAD <= maxActiveMAD)
            || (activeRows >= 3 && activeMAD <= 7.5)
    }

    private static func isSmallUpwardScroll(
        prev: [UInt8],
        curr: [UInt8],
        safeTop: Int,
        safeBottom: Int,
        width: Int,
        height: Int,
        edgePrefix: [Int]
    ) -> Bool {
        let maxUpShift = min(36, height / 3)
        guard maxUpShift >= 1 else { return false }
        for upShift in 1...maxUpShift {
            let overlapH = height - safeTop - safeBottom - upShift
            guard overlapH >= 16 else { continue }
            let edge = queryVerticalEdgeEnergy(prefix: edgePrefix, startY: safeTop, bandHeight: overlapH, width: width)
            guard edge >= 0.8 else { continue }
            let err = bandEnvelopeMAD(
                prev: prev, prevY: safeTop,
                curr: curr, currY: safeTop + upShift,
                width: width, bandHeight: overlapH, prevHeight: height
            )
            if err < 8.5 {
                return true
            }
        }
        return false
    }

    /// 高清原图分辨率局部方块核验：识别“同模板框架相同、但局部文字内容不同”的跨段落伪重叠。
    /// 通过时返回整体差异分（越小越像），不通过返回 nil
    private static func verifyHighResOverlap(
        prev: CGImage,
        curr: CGImage,
        prevOverlapTop: Int,
        currOverlapTop: Int,
        overlapHeight: Int,
        strictMode: Bool
    ) -> Double? {
        // 避开最顶/最底 5% 边缘（防止浏览器吸顶栏或固定滚动条干扰）
        let marginTop = max(4, Int(Double(overlapHeight) * 0.05))
        let marginBottom = max(4, Int(Double(overlapHeight) * 0.05))
        let safeH = overlapHeight - marginTop - marginBottom
        guard safeH >= 32 else { return nil }

        let pTop = prevOverlapTop + marginTop
        let cTop = currOverlapTop + marginTop
        guard pTop >= 0, pTop + safeH <= prev.height,
              cTop >= 0, cTop + safeH <= curr.height else { return nil }

        let cropX = Int(Double(prev.width) * 0.06)
        let cropW = max(32, Int(Double(prev.width) * 0.88))
        guard let prevCrop = prev.cropping(to: CGRect(x: cropX, y: pTop, width: cropW, height: safeH)),
              let currCrop = curr.cropping(to: CGRect(x: cropX, y: cTop, width: cropW, height: safeH)) else {
            return Double.greatestFiniteMagnitude / 2
        }

        let sampleW = min(280, cropW)
        let sampleH = min(200, safeH)
        let prevBytes = grayBytes(prevCrop, width: sampleW, height: sampleH)
        let currBytes = grayBytes(currCrop, width: sampleW, height: sampleH)

        // 按 16x16 局部方块校验：彻底消除同行空白背景对局部文字/数字差异的稀释
        let blockSize = 16
        let cols = sampleW / blockSize
        let rows = (sampleH - 2) / blockSize
        guard cols >= 2, rows >= 1 else { return nil }

        var activeBlocks = 0
        var badBlocks = 0
        var severeBadBlocks = 0
        var totalActiveDiff = 0
        var totalActivePixels = 0

        let badBlockThreshold = strictMode ? 14.0 : 18.0
        let severeBlockThreshold = 24.0
        let maxBadRatio = strictMode ? 0.18 : 0.25
        let maxOverallMAD = strictMode ? 11.0 : 14.5

        for br in 0..<rows {
            let by = 1 + br * blockSize
            for bc in 0..<cols {
                let bx = bc * blockSize
                var pMin = 255
                var pMax = 0
                var cMin = 255
                var cMax = 0
                for dy in 0..<blockSize {
                    let rowOff = (by + dy) * sampleW + bx
                    for dx in 0..<blockSize {
                        let pv = Int(prevBytes[rowOff + dx])
                        let cv = Int(currBytes[rowOff + dx])
                        if pv < pMin { pMin = pv }
                        if pv > pMax { pMax = pv }
                        if cv < cMin { cMin = cv }
                        if cv > cMax { cMax = cv }
                    }
                }
                guard pMax - pMin >= 22 || cMax - cMin >= 22 else { continue }

                // 块内允许 ±1px 垂直亚像素微移容错
                var bestBlockDiff = Int.max
                for shiftY in -1...1 {
                    var diff = 0
                    for dy in 0..<blockSize {
                        let pOff = (by + dy) * sampleW + bx
                        let cOff = (by + dy + shiftY) * sampleW + bx
                        for dx in 0..<blockSize {
                            diff += abs(Int(prevBytes[pOff + dx]) - Int(currBytes[cOff + dx]))
                        }
                    }
                    if diff < bestBlockDiff { bestBlockDiff = diff }
                }

                let pxCount = blockSize * blockSize
                let blockMAD = Double(bestBlockDiff) / Double(pxCount)
                activeBlocks += 1
                totalActiveDiff += bestBlockDiff
                totalActivePixels += pxCount
                if blockMAD > badBlockThreshold {
                    badBlocks += 1
                }
                if blockMAD > severeBlockThreshold {
                    severeBadBlocks += 1
                }
            }
        }

        guard activeBlocks >= 1, totalActivePixels > 0 else { return nil }
        // 同模板不同编号卡片通常有 >=2 处标题/序号严重不对齐，直接拒绝
        guard severeBadBlocks <= 1 else { return nil }
        let badRatio = Double(badBlocks) / Double(activeBlocks)
        let overallMAD = Double(totalActiveDiff) / Double(totalActivePixels)
        let normalOk = activeBlocks >= 3 && badRatio <= maxBadRatio && overallMAD <= maxOverallMAD
        let sparsePerfectOk = badBlocks == 0 && overallMAD <= 9.0
        return (normalOk || sparsePerfectOk) ? overallMAD : nil
    }
}

/// 会话级高速区域捕屏器（同一长截图会话内缓存窗口排除过滤器，彻底消除每帧重复盘点全电脑窗口的卡顿）
actor RegionCaptureSession {
    private var cachedDisplayID: CGDirectDisplayID?
    private var cachedFilter: SCContentFilter?

    func invalidate() {
        cachedDisplayID = nil
        cachedFilter = nil
    }

    func captureRegion(
        displayID: CGDirectDisplayID,
        screenHeight: CGFloat,
        backingScale: CGFloat,
        localSelectionBottomLeft: CGRect
    ) async throws -> CGImage {
        let config = makeConfiguration(
            screenHeight: screenHeight,
            backingScale: backingScale,
            localSelectionBottomLeft: localSelectionBottomLeft
        )

        do {
            let filter = try await resolveFilter(for: displayID)
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            // 缓存可能因显示器热插拔等失效，清空后重拉一次
            invalidate()
            let freshFilter = try await resolveFilter(for: displayID)
            return try await SCScreenshotManager.captureImage(contentFilter: freshFilter, configuration: config)
        }
    }

    private func resolveFilter(for displayID: CGDirectDisplayID) async throws -> SCContentFilter {
        if cachedDisplayID == displayID, let existing = cachedFilter {
            return existing
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(domain: "CutPro.RegionCapture", code: -2, userInfo: [NSLocalizedDescriptionKey: tr("无法定位目标显示器", "Unable to locate target display")])
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])
        cachedDisplayID = displayID
        cachedFilter = filter
        return filter
    }

    private func makeConfiguration(
        screenHeight: CGFloat,
        backingScale: CGFloat,
        localSelectionBottomLeft: CGRect
    ) -> SCStreamConfiguration {
        let topLeftRect = CGRect(
            x: localSelectionBottomLeft.origin.x,
            y: screenHeight - localSelectionBottomLeft.maxY,
            width: localSelectionBottomLeft.width,
            height: localSelectionBottomLeft.height
        ).integral

        let config = SCStreamConfiguration()
        config.sourceRect = topLeftRect
        config.width = max(16, Int((topLeftRect.width * backingScale).rounded()))
        config.height = max(16, Int((topLeftRect.height * backingScale).rounded()))
        config.captureResolution = .best
        config.scalesToFit = false
        config.showsCursor = false
        config.capturesAudio = false
        return config
    }
}

/// 区域单帧 Retina 原生高清快速捕获服务兼容入口
enum RegionFrameCaptureService {
    static func captureRegion(
        screen: NSScreen,
        localSelectionBottomLeft: CGRect
    ) async throws -> CGImage {
        guard let displayNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw NSError(domain: "CutPro.RegionCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: tr("未找到显示器", "Display not found")])
        }
        let displayID = CGDirectDisplayID(displayNum.uint32Value)
        let session = RegionCaptureSession()
        return try await session.captureRegion(
            displayID: displayID,
            screenHeight: screen.frame.height,
            backingScale: screen.backingScaleFactor,
            localSelectionBottomLeft: localSelectionBottomLeft
        )
    }
}
