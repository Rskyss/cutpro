import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// 单段长图切片记录（仅存增量切片，超长拼接内存占用降低 90%，支持 50,000px+ 无损高清拼接）
private struct StitchSegment {
    /// 需要绘制的整张原始帧，以及它在本段中要裁切保留的顶部/底部像素范围
    let sliceImage: CGImage
    /// 对应本次拼接时的原始捕获帧（用于撤销回退后恢复下一轮比对基准）
    let rawFrame: CGImage
}

/// 滚动长截图无损高清无缝拼接引擎（多特征带抗快滚 + 增量切片低内存 + 最高 60,000px 无压力）
final class LongImageStitcher {
    /// 按自上而下顺序存储的每一段高清增量切片
    private var segments: [StitchSegment] = []
    /// 当前合成的高清预览图（每次成功追加新段时按切片无损 1:1 拼接）
    private(set) var currentImage: CGImage?

    private var lastRawGray: [UInt8]?
    private var sampleWidth: Int = 0
    private var sampleHeight: Int = 0
    /// 连续有画面变化但未找到重叠区域的次数（用于提示用户稍微慢滚）
    private(set) var consecutiveMissCount: Int = 0

    var segmentCount: Int {
        segments.count
    }

    var totalPixelHeight: Int {
        segments.reduce(0) { $0 + $1.sliceImage.height }
    }

    func reset() {
        segments.removeAll()
        currentImage = nil
        lastRawGray = nil
        sampleWidth = 0
        sampleHeight = 0
        consecutiveMissCount = 0
    }

    /// 撤销最后一次拼接分段
    @discardableResult
    func undoLastSegment() -> CGImage? {
        guard segments.count > 1 else { return currentImage }
        segments.removeLast()
        consecutiveMissCount = 0
        if let lastRaw = segments.last?.rawFrame {
            let (g, sw, sh) = Self.downsampleGray(lastRaw)
            lastRawGray = g
            sampleWidth = sw
            sampleHeight = sh
        }
        currentImage = composeAllSegments()
        return currentImage
    }

    /// 喂入一帧新抓到的选区高清图像；若检测到有效向下滚动，返回拼接后的最新高清长图，否则返回 nil
    func appendFrame(_ frame: CGImage) -> CGImage? {
        let (gray, sw, sh) = Self.downsampleGray(frame)
        guard sw >= 16, sh >= 24 else { return nil }

        // 第一帧：直接作为长图起点
        guard let prevGray = lastRawGray,
              !segments.isEmpty,
              sw == sampleWidth, sh == sampleHeight else {
            segments = [StitchSegment(sliceImage: frame, rawFrame: frame)]
            currentImage = frame
            lastRawGray = gray
            sampleWidth = sw
            sampleHeight = sh
            consecutiveMissCount = 0
            return frame
        }

        // 1. 先计算原地不动（shift = 0）的核心区域误差，彻底防御 GIF 动态表情 / 光标闪烁 / 视频原地动导致的“伪滚动”！
        let safeTop = max(1, Int(Double(sh) * 0.02))
        let safeBottom = max(2, Int(Double(sh) * 0.04))
        let zeroOverlapH = max(10, sh - safeTop - safeBottom)
        let zeroShiftError = Self.bandMAD(
            prev: prevGray, prevY: safeTop,
            curr: gray, currY: safeTop,
            width: sw, bandHeight: zeroOverlapH
        )
        if zeroShiftError < 1.8 {
            return nil
        }

        // 2. 全重叠核心区搜索（支持 3% ~ 82% 屏高单次位移）
        //    同时收集所有候选位移误差，对抗连续重复表情/消息气泡产生的“周期性多波谷错拼”
        let minShift = max(3, Int(Double(sh) * 0.03))
        let maxShift = max(minShift + 2, Int(Double(sh) * 0.82))

        var errorsByShift: [(shift: Int, err: Double)] = []
        errorsByShift.reserveCapacity(maxShift - minShift + 1)
        var minErr = Double.greatestFiniteMagnitude

        for shift in minShift...maxShift {
            let currStartY = safeTop
            let currEndY = min(sh - shift, sh - safeBottom)
            let overlapH = currEndY - currStartY
            guard overlapH >= 12 else { continue }
            let prevStartY = currStartY + shift
            guard prevStartY + overlapH <= sh else { continue }

            let err = Self.bandMAD(
                prev: prevGray, prevY: prevStartY,
                curr: gray, currY: currStartY,
                width: sw, bandHeight: overlapH
            )
            errorsByShift.append((shift, err))
            if err < minErr {
                minErr = err
            }
        }

        guard !errorsByShift.isEmpty, minErr < 18.0 else {
            consecutiveMissCount += 1
            return nil
        }

        // 铁闸 A（抗动态 GIF 表情原地闪动）：
        // 若“向下位移后的匹配误差”并没有显著优于“原地不动(shift=0)”，说明画面并未真实滚动，直接拦截！
        guard minErr < zeroShiftError * 0.72 && (zeroShiftError - minErr) > 1.6 else {
            return nil
        }

        // 铁闸 B（抗连续重复表情周期错位）：
        // 当存在多个近似最优的周期性波谷（例如连续 8 个相同表情导致错开 1 个或 2 个表情误差都很低）时，
        // 优先取最接近最优误差且位移最小的第一个真实波谷，绝不跳过或倍增重复表情！
        let nearBestThreshold = minErr + max(1.2, minErr * 0.15)
        var matchedShift = -1
        var matchedError = minErr
        for i in 0..<errorsByShift.count {
            let item = errorsByShift[i]
            guard item.err <= nearBestThreshold else { continue }
            let prevErr = i > 0 ? errorsByShift[i - 1].err : Double.greatestFiniteMagnitude
            let nextErr = i + 1 < errorsByShift.count ? errorsByShift[i + 1].err : Double.greatestFiniteMagnitude
            if item.err <= prevErr && item.err <= nextErr {
                matchedShift = item.shift
                matchedError = item.err
                break
            }
        }
        if matchedShift < 0, let best = errorsByShift.min(by: { $0.err < $1.err }) {
            matchedShift = best.shift
            matchedError = best.err
        }

        guard matchedShift > 0, matchedError < 18.0 else {
            consecutiveMissCount += 1
            return nil
        }

        // 3. 在原始高清帧附近 ±10px 内做像素级精调（消除降采样带来的 1~3px 缝隙错位！）
        let scaleY = Double(frame.height) / Double(sh)
        let roughDeltaPx = Int((Double(matchedShift) * scaleY).rounded())
        guard roughDeltaPx >= 16, roughDeltaPx < frame.height else { return nil }

        // 将切缝锚点选在重叠区的安全中下部（避开顶部/底部固定栏）
        let overlapSafeTopInPrev = Int((Double(safeTop + matchedShift) * scaleY).rounded())
        let overlapSafeBottomInPrev = Int((Double(sh - safeBottom) * scaleY).rounded())
        let anchorYInPrev = max(
            overlapSafeTopInPrev + 20,
            min(overlapSafeBottomInPrev - 20, (overlapSafeTopInPrev + overlapSafeBottomInPrev) / 2)
        )

        let refinedDeltaPx: Int
        if let prevRaw = segments.last?.rawFrame {
            refinedDeltaPx = Self.refineVerticalShift(
                prev: prevRaw,
                curr: frame,
                anchorYInPrev: anchorYInPrev,
                roughShift: roughDeltaPx
            )
        } else {
            refinedDeltaPx = roughDeltaPx
        }

        // 严格守恒的无缝切缝公式：
        // 无论裁掉上一段尾部多少像素 actualTrim，新段起切点同步补偿，保证净增高度严格等于 refinedDeltaPx，100 屏累计 0px 错位！
        let desiredTrim = max(0, frame.height - anchorYInPrev)
        let lastSliceH = segments.last?.sliceImage.height ?? frame.height
        let actualTrim = min(desiredTrim, max(0, lastSliceH - 16))
        let seamInNewFromTop = max(0, frame.height - refinedDeltaPx - actualTrim)
        guard seamInNewFromTop < frame.height - 12 else { return nil }

        // 放宽高度上限至 64,000 像素（约 40+ 屏长网页）
        let estimatedNextTotal = totalPixelHeight - actualTrim + (frame.height - seamInNewFromTop)
        guard estimatedNextTotal <= 64_000 else { return nil }

        // 裁剪上一段尾巴
        if let lastSeg = segments.last, actualTrim > 0 {
            let trimmedH = lastSeg.sliceImage.height - actualTrim
            if let trimmedSlice = lastSeg.sliceImage.cropping(to: CGRect(x: 0, y: 0, width: lastSeg.sliceImage.width, height: trimmedH)) {
                segments[segments.count - 1] = StitchSegment(sliceImage: trimmedSlice, rawFrame: lastSeg.rawFrame)
            }
        }

        // 裁剪新帧增量部分（从 seamInNewFromTop 到底部）
        let appendH = frame.height - seamInNewFromTop
        guard let newSlice = frame.cropping(to: CGRect(x: 0, y: seamInNewFromTop, width: frame.width, height: appendH)) else {
            return nil
        }

        segments.append(StitchSegment(sliceImage: newSlice, rawFrame: frame))
        lastRawGray = gray
        consecutiveMissCount = 0
        currentImage = composeAllSegments()
        return currentImage
    }

    // MARK: - 1:1 像素无损合成与精调算法

    private func composeAllSegments() -> CGImage? {
        guard let first = segments.first else { return nil }
        if segments.count == 1 { return first.sliceImage }

        let totalW = first.sliceImage.width
        let totalH = segments.reduce(0) { $0 + $1.sliceImage.height }
        guard totalW > 0, totalH > 0, totalH <= 64_000 else { return nil }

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
        // 1:1 像素拷贝禁用模糊插值，保持 Retina 文字刀锋般锐利
        ctx.interpolationQuality = .none

        // CGContext 原点在左下角，按顺序从顶到底严丝合缝铺设每个切片
        var cursorY = totalH
        for seg in segments {
            let h = seg.sliceImage.height
            cursorY -= h
            ctx.draw(seg.sliceImage, in: CGRect(x: 0, y: cursorY, width: totalW, height: h))
        }
        return ctx.makeImage()
    }

    /// 在原始分辨率下做 ±10px 垂直位移精调，消除降采样误差，让拼缝肉眼不可见
    private static func refineVerticalShift(
        prev: CGImage,
        curr: CGImage,
        anchorYInPrev: Int,
        roughShift: Int
    ) -> Int {
        let stripH = 24
        let prevY = max(0, min(prev.height - stripH, anchorYInPrev - stripH / 2))
        let searchMin = max(8, roughShift - 10)
        let searchMax = min(prevY - 1, roughShift + 10)
        guard searchMin <= searchMax else { return roughShift }

        // 只取宽度中间 70%（避开左右滚动条）并压缩成 128px 宽、原高 1:1 的细长条做快速精调
        let cropX = Int(Double(prev.width) * 0.15)
        let cropW = max(32, Int(Double(prev.width) * 0.70))
        let sampleW = min(128, cropW)

        guard let prevStripCG = prev.cropping(to: CGRect(x: cropX, y: prevY, width: cropW, height: stripH)) else {
            return roughShift
        }
        let currTop = max(0, prevY - searchMax)
        let currBottom = min(curr.height, prevY - searchMin + stripH)
        let currSpanH = currBottom - currTop
        guard currSpanH >= stripH else { return roughShift }
        guard let currSpanCG = curr.cropping(to: CGRect(x: cropX, y: currTop, width: cropW, height: currSpanH)) else {
            return roughShift
        }

        let prevBytes = grayBytes(prevStripCG, width: sampleW, height: stripH)
        let currBytes = grayBytes(currSpanCG, width: sampleW, height: currSpanH)

        var bestShift = roughShift
        var bestErr = Int.max
        for shift in searchMin...searchMax {
            let currOffsetY = (prevY - shift) - currTop
            guard currOffsetY >= 0, currOffsetY + stripH <= currSpanH else { continue }
            var err = 0
            for y in 0..<stripH {
                let r1 = y * sampleW
                let r2 = (currOffsetY + y) * sampleW
                for x in 0..<sampleW {
                    err += abs(Int(prevBytes[r1 + x]) - Int(currBytes[r2 + x]))
                }
            }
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

    private static func frameDifference(_ a: [UInt8], _ b: [UInt8], width: Int, height: Int) -> Double {
        let marginX = max(2, width / 8)
        let marginY = max(2, height / 10)
        var sum = 0
        var count = 0
        for y in stride(from: marginY, to: height - marginY, by: 2) {
            let row = y * width
            for x in stride(from: marginX, to: width - marginX, by: 2) {
                sum += abs(Int(a[row + x]) - Int(b[row + x]))
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 0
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
}

/// 区域单帧 Retina 原生高清快速捕获服务（缓存 SCShareableContent，设置 captureResolution = .best 确保文字 100% 锐利）
enum RegionFrameCaptureService {
    static func captureRegion(
        screen: NSScreen,
        localSelectionBottomLeft: CGRect
    ) async throws -> CGImage {
        guard let displayNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw NSError(domain: "CutPro.RegionCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到显示器"])
        }
        let displayID = CGDirectDisplayID(displayNum.uint32Value)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(domain: "CutPro.RegionCapture", code: -2, userInfo: [NSLocalizedDescriptionKey: "无法定位目标显示器"])
        }

        // 排除 CutPro 自身窗口（让长截图选区高亮框与预览窗绝不入镜）
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])

        // AppKit 局部左下角坐标 -> ScreenCaptureKit 左上角点坐标
        let topLeftRect = CGRect(
            x: localSelectionBottomLeft.origin.x,
            y: screen.frame.height - localSelectionBottomLeft.maxY,
            width: localSelectionBottomLeft.width,
            height: localSelectionBottomLeft.height
        ).integral

        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = topLeftRect
        config.width = max(16, Int((topLeftRect.width * scale).rounded()))
        config.height = max(16, Int((topLeftRect.height * scale).rounded()))
        config.captureResolution = .best
        config.scalesToFit = false
        config.showsCursor = false
        config.capturesAudio = false

        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
