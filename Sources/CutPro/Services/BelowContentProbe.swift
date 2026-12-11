import CoreGraphics
import Foundation

/// 长截图「已到底部」时，判断框选区域正下方是否还有同一块内容没截进来（纯计算，便于独立测试）。
///
/// 传入一条图：上部 insideRows 行在框内（最底部一小段），其余是框外紧挨着的一段。
/// 判为"还有内容"需同时满足：
/// - 框外紧挨着的一段里有文字 / 图片这类内容（有纹理的行）；
/// - 框外背景与框内背景一致（同一块内容区），不是输入框、页脚色块或别的窗口。
/// 这只用于提示文字，误判不会改动截图。
enum BelowContentProbe {
    static func hasMoreContent(strip: CGImage, insideRows: Int) -> Bool {
        let w = strip.width, h = strip.height
        let belowRows = h - insideRows
        guard w >= 32, insideRows >= 8, belowRows >= 24 else { return false }
        let px = gray(strip)

        // 背景：取最左、最右各 4% 的列的灰度中位数（内容一般不贴边）
        let edge = max(2, w * 4 / 100)
        func background(_ y0: Int, _ y1: Int) -> Int {
            var values: [Int] = []
            for y in y0..<y1 {
                for x in 0..<edge { values.append(Int(px[y * w + x])) }
                for x in (w - edge)..<w { values.append(Int(px[y * w + x])) }
            }
            values.sort()
            return values[values.count / 2]
        }
        let insideBg = background(0, insideRows)
        // 只看框外紧挨着的前 160 行：内容区应当从框的下沿连续延伸下去
        let probeEnd = insideRows + min(belowRows, 160)
        let belowBg = background(insideRows, probeEnd)
        guard abs(insideBg - belowBg) <= 4 else { return false }

        // 有纹理的行：中间区域内最亮与最暗相差明显
        var texturedRows = 0
        for y in insideRows..<probeEnd {
            var lo = 255, hi = 0
            for x in edge..<(w - edge) {
                let v = Int(px[y * w + x])
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
            if hi - lo >= 40 { texturedRows += 1 }
        }
        return texturedRows >= 6
    }

    private static func gray(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { buf in
            if let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) {
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        return pixels
    }
}
