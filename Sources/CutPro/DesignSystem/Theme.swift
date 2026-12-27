import AppKit
import SwiftUI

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
