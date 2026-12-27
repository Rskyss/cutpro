import AppKit
import CoreImage

/// 截图标注矢量渲染与高分辨率合成导出引擎
enum AnnotationRenderer {
    private static let ciContext = CIContext(options: nil)
    /// 缓存当前截图源图对应的像素化马赛克底图，保证涂抹画笔 60~120Hz 零掉帧
    private static var cachedMosaicSourceID: ObjectIdentifier?
    private static var cachedMosaicBlockPx: Int = 0
    private static var cachedMosaicCGImage: CGImage?

    /// 在当前绘图上下文中绘制单个标注（坐标均以选区左下角为原点）
    static func draw(
        item: AnnotationItem,
        in rect: CGRect,
        sourceCGImage: CGImage?,
        selectionInScreenPoints: CGRect,
        screenSizePoints: CGSize,
        isSelected: Bool
    ) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        switch item.tool {
        case .select:
            break

        case .rect:
            let box = normalizedRect(from: item.startPoint, to: item.endPoint)
            let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
            path.lineWidth = item.lineWidth
            item.color.setStroke()
            path.stroke()

        case .circle:
            let box = normalizedRect(from: item.startPoint, to: item.endPoint)
            let path = NSBezierPath(ovalIn: box)
            path.lineWidth = item.lineWidth
            item.color.setStroke()
            path.stroke()

        case .arrow:
            drawArrow(from: item.startPoint, to: item.endPoint, color: item.color, lineWidth: item.lineWidth)

        case .pen:
            drawSmoothStroke(points: item.pathPoints, color: item.color, lineWidth: item.lineWidth, alpha: 1.0)

        case .mosaic:
            drawRealMosaicBrush(
                points: item.pathPoints,
                brushWidth: item.effectiveMosaicBrushWidth,
                sourceCGImage: sourceCGImage,
                selectionInScreenPoints: selectionInScreenPoints,
                screenSizePoints: screenSizePoints
            )

        case .text:
            let font = NSFont.systemFont(ofSize: item.effectiveTextFontSize, weight: .semibold)
            let display = item.text.isEmpty ? tr("双击编辑文字", "Double-click to edit") : item.text
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: item.color
            ]
            let textSize = (display as NSString).size(withAttributes: attrs)
            let bgRect = CGRect(x: item.startPoint.x - 4, y: item.startPoint.y - 3, width: textSize.width + 8, height: textSize.height + 6)
            // 轻微高对比衬底，保证任何浅/深背景文字都清晰
            let bgColor: NSColor = item.color == .white ? NSColor.black.withAlphaComponent(0.55) : NSColor.white.withAlphaComponent(0.86)
            bgColor.setFill()
            NSBezierPath(roundedRect: bgRect, xRadius: 5, yRadius: 5).fill()
            (display as NSString).draw(at: item.startPoint, withAttributes: attrs)

        case .step:
            let radius = item.effectiveStepRadius
            let circleRect = CGRect(x: item.startPoint.x - radius, y: item.startPoint.y - radius, width: radius * 2, height: radius * 2)
            item.color.setFill()
            NSBezierPath(ovalIn: circleRect).fill()
            NSColor.white.withAlphaComponent(0.92).setStroke()
            let ring = NSBezierPath(ovalIn: circleRect)
            ring.lineWidth = 1.5
            ring.stroke()

            let text = "\(item.stepNumber)" as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize: radius * 1.05, weight: .bold)
            let textColor: NSColor = item.color == .white ? .black : .white
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let size = text.size(withAttributes: attrs)
            let origin = CGPoint(x: item.startPoint.x - size.width / 2, y: item.startPoint.y - size.height / 2)
            text.draw(at: origin, withAttributes: attrs)
        }

        if isSelected {
            let brandColor = NSColor(srgbRed: 0x63/255, green: 0x66/255, blue: 0xF1/255, alpha: 0.95)
            // 箭头采用两端直连控点，不画冗余方框；其余图形/文字/笔迹画细虚线外框 + 圆形控点
            if item.tool != .arrow {
                let frameRect: CGRect
                switch item.tool {
                case .rect, .circle:
                    frameRect = item.shapeRect
                default:
                    frameRect = item.boundingRect
                }
                let dash = NSBezierPath(roundedRect: frameRect, xRadius: 3, yRadius: 3)
                dash.lineWidth = 1.2
                let pattern: [CGFloat] = [4, 3]
                dash.setLineDash(pattern, count: 2, phase: 0)
                brandColor.setStroke()
                dash.stroke()
            }

            // 绘制白色圆形缩放/方向控制手柄
            for (_, pt) in item.controlHandles() {
                let handleRect = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                NSColor.white.setFill()
                NSBezierPath(ovalIn: handleRect).fill()
                brandColor.setStroke()
                let ring = NSBezierPath(ovalIn: handleRect)
                ring.lineWidth = 2.0
                ring.stroke()
            }
        }
    }

    /// 导出最终高清 Retina 合成图（底层截图 + 可选原位覆盖层 + 全部标注）
    static func renderCompositeImage(
        sourceCGImage: CGImage,
        screenSizePoints: CGSize,
        selectionLocalRect: CGRect,
        annotations: [AnnotationItem],
        backingScale: CGFloat,
        overlayDrawer: ((CGSize) -> Void)? = nil
    ) -> NSImage {
        let scaleX = CGFloat(sourceCGImage.width) / max(screenSizePoints.width, 1)
        let scaleY = CGFloat(sourceCGImage.height) / max(screenSizePoints.height, 1)

        // CGImage 原点在左上角，selectionLocalRect 原点在左下角
        let cgCropRect = CGRect(
            x: selectionLocalRect.origin.x * scaleX,
            y: (screenSizePoints.height - selectionLocalRect.maxY) * scaleY,
            width: selectionLocalRect.width * scaleX,
            height: selectionLocalRect.height * scaleY
        ).integral

        let croppedCG = sourceCGImage.cropping(to: cgCropRect) ?? sourceCGImage
        let outputSize = selectionLocalRect.size
        let pixelW = max(1, Int(outputSize.width * backingScale))
        let pixelH = max(1, Int(outputSize.height * backingScale))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(cgImage: croppedCG, size: outputSize)
        }
        rep.size = outputSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        let baseImage = NSImage(cgImage: croppedCG, size: outputSize)
        baseImage.draw(in: CGRect(origin: .zero, size: outputSize))

        overlayDrawer?(outputSize)

        for item in annotations {
            draw(
                item: item,
                in: CGRect(origin: .zero, size: outputSize),
                sourceCGImage: sourceCGImage,
                selectionInScreenPoints: selectionLocalRect,
                screenSizePoints: screenSizePoints,
                isSelected: false
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let finalImage = NSImage(size: outputSize)
        finalImage.addRepresentation(rep)
        return finalImage
    }

    static func normalizedRect(from p1: CGPoint, to p2: CGPoint) -> CGRect {
        CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 4 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(max(lineWidth * 4.2, 14), length * 0.45)
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * (headLength * 0.65),
            y: end.y - sin(angle) * (headLength * 0.65)
        )

        let shaft = NSBezierPath()
        shaft.move(to: start)
        shaft.line(to: shaftEnd)
        shaft.lineWidth = lineWidth
        shaft.lineCapStyle = .round
        color.setStroke()
        shaft.stroke()

        let wing1 = CGPoint(x: end.x - headLength * cos(angle - headAngle), y: end.y - headLength * sin(angle - headAngle))
        let wing2 = CGPoint(x: end.x - headLength * cos(angle + headAngle), y: end.y - headLength * sin(angle + headAngle))

        let head = NSBezierPath()
        head.move(to: end)
        head.line(to: wing1)
        head.line(to: wing2)
        head.close()
        color.setFill()
        head.fill()
    }

    private static func drawSmoothStroke(points: [CGPoint], color: NSColor, lineWidth: CGFloat, alpha: CGFloat) {
        guard points.count >= 2 else { return }
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let mid = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
            path.curve(to: mid, controlPoint1: prev, controlPoint2: prev)
        }
        if let last = points.last {
            path.line(to: last)
        }
        color.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }

    private static func drawRealMosaicBrush(
        points: [CGPoint],
        brushWidth: CGFloat,
        sourceCGImage: CGImage?,
        selectionInScreenPoints: CGRect,
        screenSizePoints: CGSize
    ) {
        guard !points.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 构造圆头平滑涂抹路径（单点点击也会画出一个圆润马赛克圆斑）
        let strokePath = CGMutablePath()
        if points.count == 1 {
            let p = points[0]
            strokePath.move(to: p)
            strokePath.addLine(to: CGPoint(x: p.x + 0.5, y: p.y + 0.5))
        } else {
            strokePath.move(to: points[0])
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let mid = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
                strokePath.addQuadCurve(to: mid, control: prev)
            }
            if let last = points.last {
                strokePath.addLine(to: last)
            }
        }

        let clipPath = strokePath.copy(
            strokingWithWidth: brushWidth,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        )

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(clipPath)
        ctx.clip()

        guard let sourceCGImage,
              let mosaicFullCG = pixelatedScreenImage(from: sourceCGImage, screenSizePoints: screenSizePoints, brushWidth: brushWidth) else {
            NSColor.gray.withAlphaComponent(0.85).setFill()
            CGRect(origin: .zero, size: selectionInScreenPoints.size).fill()
            return
        }

        // 将整屏像素化底图按选区偏移精准对齐绘制，确保涂抹马赛克颗粒与原图位置严丝合缝
        let drawOrigin = CGPoint(x: -selectionInScreenPoints.origin.x, y: -selectionInScreenPoints.origin.y)
        let fullRect = CGRect(origin: drawOrigin, size: screenSizePoints)
        NSImage(cgImage: mosaicFullCG, size: screenSizePoints).draw(in: fullRect)
    }

    private static func pixelatedScreenImage(from sourceCG: CGImage, screenSizePoints: CGSize, brushWidth: CGFloat) -> CGImage? {
        let scaleX = CGFloat(sourceCG.width) / max(screenSizePoints.width, 1)
        // 颗粒大小随画笔略微联动，清晰柔和不模糊
        let blockPx = max(10, Int((max(9, brushWidth * 0.36) * scaleX).rounded()))
        let sourceID = ObjectIdentifier(sourceCG)

        if cachedMosaicSourceID == sourceID,
           cachedMosaicBlockPx == blockPx,
           let cached = cachedMosaicCGImage {
            return cached
        }

        let ciInput = CIImage(cgImage: sourceCG).clampedToExtent()
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(CGFloat(blockPx), forKey: kCIInputScaleKey)

        let extent = CGRect(x: 0, y: 0, width: sourceCG.width, height: sourceCG.height)
        guard let outputCI = filter.outputImage,
              let pixCG = ciContext.createCGImage(outputCI, from: extent) else {
            return nil
        }

        cachedMosaicSourceID = sourceID
        cachedMosaicBlockPx = blockPx
        cachedMosaicCGImage = pixCG
        return pixCG
    }
}
