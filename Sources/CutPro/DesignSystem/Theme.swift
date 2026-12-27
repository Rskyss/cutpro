import AppKit
import CoreText
import SwiftUI

/// 线程安全的字体缓存与防崩溃属性字典构建器
/// 根治 macOS 27 下 AppKit `NSFont.monospacedSystemFont` 等接口违背 nonnull 契约返回空指针 (0x0) 引发 CoreText `NSDictionary` 崩溃的问题
enum SafeTypography {
    private enum FontStyle: Hashable {
        case system
        case monospacedDigit
        case monospaced
    }

    private struct CacheKey: Hashable {
        let style: FontStyle
        let sizeMilli: Int
        let weightRawMilli: Int
    }

    private static let cacheLock = NSLock()
    private static var fontCache: [CacheKey: NSFont] = [:]
    private static let maxCacheCount = 128

    /// 校验 Objective-C 对象引用既不为 Swift nil，也不为底层桥接的 0x0 空指针
    /// 使用 @inline(never) 防止 Release (-O) 优化针对 nonnull 头文件契约折叠掉二次判空
    @inline(never)
    static func nonNullObject<T: AnyObject>(_ obj: T?) -> T? {
        guard let obj else { return nil }
        return Unmanaged.passUnretained(obj).toOpaque() != UnsafeMutableRawPointer(bitPattern: 0) ? obj : nil
    }

    static func nonNullFont(_ rawFont: NSFont?) -> NSFont? {
        nonNullObject(rawFont)
    }

    static func sanitizeSize(_ size: CGFloat, fallback: CGFloat = 12.0) -> CGFloat {
        guard size.isFinite, size > 0 else { return fallback }
        return min(max(size, 1.0), 256.0)
    }

    /// 依次尝试候选字体并严格拦截空指针；全部落空时逐级降级至 CoreText 内置 Helvetica
    static func resolveFont(size: CGFloat, weight: NSFont.Weight, candidates: [() -> NSFont?]) -> NSFont {
        let safeSize = sanitizeSize(size)
        for candidate in candidates {
            if let valid = nonNullFont(candidate()) {
                return valid
            }
        }
        if let valid = nonNullFont(NSFont.systemFont(ofSize: safeSize, weight: weight)) {
            return valid
        }
        if let valid = nonNullFont(NSFont.systemFont(ofSize: safeSize)) {
            return valid
        }
        if let valid = nonNullFont(NSFont(name: "HelveticaNeue", size: safeSize)) {
            return valid
        }
        return CTFontCreateWithName("Helvetica" as CFString, safeSize, nil) as NSFont
    }

    private static func cachedFont(style: FontStyle, size: CGFloat, weight: NSFont.Weight, builder: (CGFloat, NSFont.Weight) -> NSFont) -> NSFont {
        let safeSize = sanitizeSize(size)
        let safeWeightRaw = weight.rawValue.isFinite ? min(max(weight.rawValue, -1.0), 1.0) : 0.0
        let key = CacheKey(
            style: style,
            sizeMilli: Int((safeSize * 1000).rounded()),
            weightRawMilli: Int((safeWeightRaw * 1000).rounded())
        )
        cacheLock.lock()
        if let hit = fontCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        // 在锁外构建字体，绝不在持锁期间调用系统字体 API，防止锁重入或阻塞其他线程
        let built = builder(safeSize, weight)

        cacheLock.lock()
        if fontCache.count >= maxCacheCount {
            fontCache.removeAll(keepingCapacity: true)
        }
        fontCache[key] = built
        cacheLock.unlock()
        return built
    }

    static func systemFont(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        cachedFont(style: .system, size: size, weight: weight) { s, w in
            resolveFont(size: s, weight: w, candidates: [
                { NSFont.systemFont(ofSize: s, weight: w) }
            ])
        }
    }

    static func monospacedDigitFont(ofSize size: CGFloat, weight: NSFont.Weight = .medium) -> NSFont {
        cachedFont(style: .monospacedDigit, size: size, weight: weight) { s, w in
            resolveFont(size: s, weight: w, candidates: [
                { NSFont.monospacedDigitSystemFont(ofSize: s, weight: w) },
                { NSFont(name: w >= .semibold ? "Menlo-Bold" : "Menlo-Regular", size: s) }
            ])
        }
    }

    /// 彻底绕开 macOS 27 下偶发返回空指针的系统等宽字体接口，改用系统内置 Menlo / Monaco 并多层兜底
    static func monospacedFont(ofSize size: CGFloat, weight: NSFont.Weight = .medium) -> NSFont {
        cachedFont(style: .monospaced, size: size, weight: weight) { s, w in
            let primaryName = w >= .semibold ? "Menlo-Bold" : "Menlo-Regular"
            return resolveFont(size: s, weight: w, candidates: [
                { NSFont(name: primaryName, size: s) },
                { NSFont(name: "Menlo-Regular", size: s) },
                { NSFont(name: "Monaco", size: s) },
                { NSFont.monospacedDigitSystemFont(ofSize: s, weight: w) }
            ])
        }
    }

    /// 构建绝不含 nil / 0x0 空指针的文字属性字典，防止 CoreText 在 NSDictionary 拷贝时触发 SIGABRT
    static func attributes(
        font: NSFont,
        foregroundColor: NSColor? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> [NSAttributedString.Key: Any] {
        let safeFont = nonNullFont(font) ?? resolveFont(size: 12.0, weight: .regular, candidates: [])
        var dict: [NSAttributedString.Key: Any] = [.font: safeFont]
        if let safeColor = nonNullObject(foregroundColor) {
            dict[.foregroundColor] = safeColor
        }
        if let safeParagraph = nonNullObject(paragraphStyle) {
            dict[.paragraphStyle] = safeParagraph
        }
        return dict
    }
}

/// CutPro 设计规范中心（正式定稿主题：极光靛紫）
enum BrandTheme: String, CaseIterable, Identifiable, Codable {
    case indigo = "indigo"   // 官方默认：极光靛紫
    case cobalt = "cobalt"   // 苹果钴蓝
    case teal = "teal"       // 青岚翡翠
    case coral = "coral"     // 炽焰暖橙
    case mono = "mono"       // 石墨极简

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .indigo: return tr("极光靛紫", "Aurora Indigo")
        case .cobalt: return tr("苹果钴蓝", "Cobalt Blue")
        case .teal: return tr("青岚翡翠", "Emerald Teal")
        case .coral: return tr("炽焰暖橙", "Warm Coral")
        case .mono: return tr("石墨极简", "Graphite Mono")
        }
    }

    var primaryColor: Color {
        switch self {
        case .indigo: return Color(nsColor: NSColor(srgbRed: 0x63/255, green: 0x66/255, blue: 0xF1/255, alpha: 1))
        case .cobalt: return Color(nsColor: NSColor(srgbRed: 0x25/255, green: 0x63/255, blue: 0xEB/255, alpha: 1))
        case .teal:   return Color(nsColor: NSColor(srgbRed: 0x0D/255, green: 0x94/255, blue: 0x88/255, alpha: 1))
        case .coral:  return Color(nsColor: NSColor(srgbRed: 0xEA/255, green: 0x58/255, blue: 0x0C/255, alpha: 1))
        case .mono:   return Color(nsColor: NSColor(srgbRed: 0xF8/255, green: 0xFA/255, blue: 0xFC/255, alpha: 1))
        }
    }

    var primaryNSColor: NSColor {
        switch self {
        case .indigo: return NSColor(srgbRed: 0x63/255, green: 0x66/255, blue: 0xF1/255, alpha: 1)
        case .cobalt: return NSColor(srgbRed: 0x25/255, green: 0x63/255, blue: 0xEB/255, alpha: 1)
        case .teal:   return NSColor(srgbRed: 0x0D/255, green: 0x94/255, blue: 0x88/255, alpha: 1)
        case .coral:  return NSColor(srgbRed: 0xEA/255, green: 0x58/255, blue: 0x0C/255, alpha: 1)
        case .mono:   return NSColor(srgbRed: 0xF8/255, green: 0xFA/255, blue: 0xFC/255, alpha: 1)
        }
    }

    var primaryHoverColor: Color {
        switch self {
        case .indigo: return Color(nsColor: NSColor(srgbRed: 0x4F/255, green: 0x46/255, blue: 0xE5/255, alpha: 1))
        case .cobalt: return Color(nsColor: NSColor(srgbRed: 0x1D/255, green: 0x4E/255, blue: 0xD8/255, alpha: 1))
        case .teal:   return Color(nsColor: NSColor(srgbRed: 0x0F/255, green: 0x76/255, blue: 0x6E/255, alpha: 1))
        case .coral:  return Color(nsColor: NSColor(srgbRed: 0xC2/255, green: 0x41/255, blue: 0x0C/255, alpha: 1))
        case .mono:   return Color(nsColor: NSColor(srgbRed: 0xE2/255, green: 0xE8/255, blue: 0xF0/255, alpha: 1))
        }
    }

    var primaryForegroundColor: Color {
        self == .mono ? Color(nsColor: NSColor(srgbRed: 0x0F/255, green: 0x17/255, blue: 0x2A/255, alpha: 1)) : .white
    }

    /// 在浅色系统窗口（如偏好设置页）中使用的主题主色，保证「石墨极简」也有高对比度
    var lightSurfacePrimaryColor: Color {
        self == .mono ? Color(nsColor: NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1B/255, alpha: 1)) : primaryColor
    }

    var lightSurfaceForegroundColor: Color {
        .white
    }

    var softBackgroundColor: Color {
        primaryColor.opacity(0.22)
    }

    var softTextColor: Color {
        switch self {
        case .indigo: return Color(nsColor: NSColor(srgbRed: 0xC7/255, green: 0xD2/255, blue: 0xFE/255, alpha: 1))
        case .cobalt: return Color(nsColor: NSColor(srgbRed: 0x93/255, green: 0xC5/255, blue: 0xFD/255, alpha: 1))
        case .teal:   return Color(nsColor: NSColor(srgbRed: 0x5E/255, green: 0xEA/255, blue: 0xD4/255, alpha: 1))
        case .coral:  return Color(nsColor: NSColor(srgbRed: 0xFD/255, green: 0xBA/255, blue: 0x74/255, alpha: 1))
        case .mono:   return .white
        }
    }
}

/// 统一深色毛玻璃与字体间距规范
enum DesignTokens {
    static let glassDarkBackground = Color(nsColor: NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.88))
    /// 阅读类悬浮窗专用沉稳深色底（97% 不透明，彻底隔绝背后桌面文字透底干扰）
    static let readingPanelBackground = Color(nsColor: NSColor(srgbRed: 0x16/255, green: 0x17/255, blue: 0x1B/255, alpha: 0.97))
    static let readingCardSurface = Color.white.opacity(0.065)
    static let glassDarkBorder = Color.white.opacity(0.15)
    static let secondarySurface = Color.white.opacity(0.08)
    static let secondaryHoverSurface = Color.white.opacity(0.15)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.72)
    static let textMuted = Color.white.opacity(0.48)

    /// 截图标注默认色板（克制精选 6 色）
    static let annotationPalette: [NSColor] = [
        NSColor(srgbRed: 0xF4/255, green: 0x3F/255, blue: 0x5E/255, alpha: 1), // 玫瑰红
        NSColor(srgbRed: 0x63/255, green: 0x66/255, blue: 0xF1/255, alpha: 1), // 极光靛紫
        NSColor(srgbRed: 0x10/255, green: 0xB9/255, blue: 0x81/255, alpha: 1), // 翡翠绿
        NSColor(srgbRed: 0xF5/255, green: 0x9E/255, blue: 0x0B/255, alpha: 1), // 琥珀橙
        NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1B/255, alpha: 1), // 深邃黑
        NSColor.white                                                           // 纯白
    ]
}

/// 全局小剪刀图标渲染器（供菜单栏常驻与设置窗口复用）
enum BrandIcons {
    /// 生成适用于 macOS 菜单栏的 Template 纯单色小剪刀图标
    static func menuBarScissorsImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            let scale = rect.width / 24.0
            let transform = NSAffineTransform()
            transform.scale(by: scale)
            transform.concat()

            let path = NSBezierPath()
            path.lineWidth = 2.0
            path.lineCapStyle = .round
            path.lineJoinStyle = .round

            // 两个圆环手柄
            path.appendOval(in: NSRect(x: 3, y: 15, width: 6, height: 6))
            path.appendOval(in: NSRect(x: 3, y: 3, width: 6, height: 6))

            // 剪刀刃交叉（因为 flipped: false 原点在左下角，视觉上与 SVG 等价对称）
            path.move(to: NSPoint(x: 20, y: 20))
            path.line(to: NSPoint(x: 8.12, y: 8.12))

            path.move(to: NSPoint(x: 14.47, y: 9.52))
            path.line(to: NSPoint(x: 20, y: 4))

            path.move(to: NSPoint(x: 8.12, y: 15.88))
            path.line(to: NSPoint(x: 12, y: 12))

            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
