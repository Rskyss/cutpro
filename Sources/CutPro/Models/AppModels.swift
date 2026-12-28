import AppKit
import Carbon
import Foundation

/// 全局快捷键功能标识（对应三大高频核心模式）
enum ShortcutAction: String, CaseIterable, Identifiable, Codable {
    case capture
    case longScreenshot
    case screenRecord

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture:        return tr("截图", "Screenshot")
        case .longScreenshot: return tr("滚动长截图", "Scrolling Capture")
        case .screenRecord:   return tr("区域录屏 / GIF", "Screen Record / GIF")
        }
    }
}

/// 可持久化、支持录制与展示的快捷键组合模型
struct ShortcutCombo: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultCapture = ShortcutCombo(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(controlKey | optionKey))
    static let defaultLongScreenshot = ShortcutCombo(keyCode: UInt32(kVK_ANSI_L), carbonModifiers: UInt32(controlKey | optionKey))
    static let defaultScreenRecord = ShortcutCombo(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(controlKey | optionKey))
    static let defaultPin = ShortcutCombo(keyCode: UInt32(kVK_ANSI_T), carbonModifiers: UInt32(optionKey))
    static let defaultPassthrough = ShortcutCombo(keyCode: UInt32(kVK_ANSI_P), carbonModifiers: UInt32(cmdKey | shiftKey))

    static let pixpinCapture = ShortcutCombo(keyCode: UInt32(kVK_ANSI_1), carbonModifiers: UInt32(controlKey))
    static let pixpinPin = ShortcutCombo(keyCode: UInt32(kVK_ANSI_2), carbonModifiers: UInt32(controlKey))

    static let cmdShiftCapture = ShortcutCombo(keyCode: UInt32(kVK_ANSI_1), carbonModifiers: UInt32(cmdKey | shiftKey))
    static let cmdShiftPin = ShortcutCombo(keyCode: UInt32(kVK_ANSI_2), carbonModifiers: UInt32(cmdKey | shiftKey))

    /// 紧凑符号（用于菜单栏卡片胶囊，例如 "⌥A"、"⌃1"）
    var compactDisplayString: String {
        modifierSymbols + keyDisplayName
    }

    /// Mac 原生标准键帽格式（用于设置页，例如 "⌃ ⌥ A"、"⌥ T"、"⇧ ⌘ P"）
    var keycapDisplayString: String {
        var parts: [String] = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (carbonModifiers & UInt32(optionKey)) != 0  { parts.append("⌥") }
        if (carbonModifiers & UInt32(shiftKey)) != 0   { parts.append("⇧") }
        if (carbonModifiers & UInt32(cmdKey)) != 0     { parts.append("⌘") }
        parts.append(keyDisplayName)
        return parts.joined(separator: " ")
    }

    /// 完整阅读格式
    var readableDisplayString: String {
        keycapDisplayString
    }

    private var modifierSymbols: String {
        var s = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { s += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0  { s += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0   { s += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0     { s += "⌘" }
        return s
    }

    var keyDisplayName: String {
        Self.keyCodeNames[Int(keyCode)] ?? "Key\(keyCode)"
    }

    /// 从 NSEvent 修饰键转换成 Carbon 修饰键掩码
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mod: UInt32 = 0
        if flags.contains(.command) { mod |= UInt32(cmdKey) }
        if flags.contains(.option)  { mod |= UInt32(optionKey) }
        if flags.contains(.control) { mod |= UInt32(controlKey) }
        if flags.contains(.shift)   { mod |= UInt32(shiftKey) }
        return mod
    }

    func matches(event: NSEvent) -> Bool {
        UInt32(event.keyCode) == keyCode &&
        Self.carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask)) == carbonModifiers
    }

    /// 从用户录制按键事件构建组合键（允许带修饰键或 F1~F12 功能键）
    static func from(recordingEvent event: NSEvent) -> ShortcutCombo? {
        let code = Int(event.keyCode)
        // 忽略单独按下修饰键或 Esc/回车
        let ignoredCodes: Set<Int> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 53, 36, 76]
        if ignoredCodes.contains(code) { return nil }

        let mod = carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        let isFunctionKey = Self.functionKeyCodes.contains(code)
        let hasPrimaryModifier = (mod & UInt32(cmdKey | optionKey | controlKey)) != 0
        guard hasPrimaryModifier || isFunctionKey else { return nil }
        return ShortcutCombo(keyCode: UInt32(code), carbonModifiers: mod)
    }

    private static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
        kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12
    ]

    private static let keyCodeNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Tab: "Tab", kVK_Delete: "Delete",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]
}

/// 快捷键注册状态
enum ShortcutRegisterStatus: Equatable {
    case active
    case fallbackOnly   // Carbon 冲突，依靠辅助功能监听兜底
    case conflict(String)

    var label: String {
        switch self {
        case .active: return tr("已生效", "Active")
        case .fallbackOnly: return tr("已兜底生效", "Active (Fallback)")
        case .conflict(let msg): return msg
        }
    }

    var isHealthy: Bool {
        switch self {
        case .active, .fallbackOnly: return true
        case .conflict: return false
        }
    }
}

/// 截图历史条目（用于菜单栏快速回溯与重新贴图）
struct CaptureHistoryItem: Identifiable {
    let id: UUID
    let image: NSImage
    let createdAt: Date
    let pixelWidth: Int
    let pixelHeight: Int
    let summaryText: String

    var sizeText: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    var timeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: createdAt)
    }
}

/// 识别出的单条文本块（供贴图上直接划词选字与点击复制）
struct OCRTextBlock: Identifiable {
    let id = UUID()
    let text: String
    /// 标准化坐标（左上角为原点，0...1 范围）
    let normalizedTopLeftRect: CGRect
}

/// 标注工具类型（7 大高频核心工具）
enum AnnotationTool: String, CaseIterable, Identifiable {
    case select   // 移动/二次调整
    case rect     // 矩形
    case circle   // 圆形
    case arrow    // 箭头
    case pen      // 画笔
    case mosaic   // 马赛克
    case text     // 文字标注
    case step     // 序号笔

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return tr("选择调整", "Select")
        case .rect:   return tr("矩形 R", "Rectangle R")
        case .circle: return tr("圆形 O", "Ellipse O")
        case .arrow:  return tr("箭头 A", "Arrow A")
        case .pen:    return tr("画笔 P", "Pen P")
        case .mosaic: return tr("马赛克 M", "Mosaic M")
        case .text:   return tr("文字 T", "Text T")
        case .step:   return tr("序号笔 N", "Step N")
        }
    }
}

/// 标注线条粗细档位
enum StrokeWeight: Int, CaseIterable {
    case thin = 2
    case medium = 4
    case bold = 7

    var label: String {
        switch self {
        case .thin: return tr("细", "Thin")
        case .medium: return tr("中", "Medium")
        case .bold: return tr("粗", "Bold")
        }
    }
}

/// 标注二次编辑控制手柄类型
enum AnnotationHandle: Equatable {
    case arrowStart, arrowEnd
    case topLeft, topCenter, topRight
    case middleLeft, middleRight
    case bottomLeft, bottomCenter, bottomRight
    case scaleBottomRight
}

/// 矢量标注数据模型（支持二次点选、拖动手柄缩放/旋转、改色粗细、撤销、文字修改）
final class AnnotationItem: Identifiable {
    let id = UUID()
    var tool: AnnotationTool
    /// 均使用选区本地坐标（左下角原点，方便直接绘制和导出合成）
    var startPoint: CGPoint
    var endPoint: CGPoint
    var pathPoints: [CGPoint]
    var color: NSColor
    var lineWidth: CGFloat
    var text: String
    var stepNumber: Int
    /// 文字与序号笔的无级缩放倍率
    var scaleFactor: CGFloat

    init(
        tool: AnnotationTool,
        startPoint: CGPoint,
        endPoint: CGPoint,
        pathPoints: [CGPoint] = [],
        color: NSColor,
        lineWidth: CGFloat,
        text: String = "",
        stepNumber: Int = 1,
        scaleFactor: CGFloat = 1.0
    ) {
        self.tool = tool
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.pathPoints = pathPoints
        self.color = color
        self.lineWidth = lineWidth
        self.text = text
        self.stepNumber = stepNumber
        self.scaleFactor = scaleFactor
    }

    /// 矩形/圆形/马赛克的标准外框（不含额外 padding）
    var shapeRect: CGRect {
        let minX = min(startPoint.x, endPoint.x)
        let minY = min(startPoint.y, endPoint.y)
        return CGRect(x: minX, y: minY, width: abs(endPoint.x - startPoint.x), height: abs(endPoint.y - startPoint.y))
    }

    /// 画笔的原始笔迹外框
    var strokeBounds: CGRect {
        guard let first = pathPoints.first else {
            return CGRect(origin: startPoint, size: .zero)
        }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in pathPoints {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 8), height: max(maxY - minY, 8))
    }

    var effectiveTextFontSize: CGFloat {
        max(14, lineWidth * 4.2) * scaleFactor
    }

    var effectiveStepRadius: CGFloat {
        (13 + lineWidth * 0.6) * scaleFactor
    }

    /// 马赛克涂抹画笔宽度（细 16pt / 中 26pt / 粗 42pt）
    var effectiveMosaicBrushWidth: CGFloat {
        switch lineWidth {
        case ..<3: return 16
        case ..<6: return 26
        default:   return 42
        }
    }

    var boundingRect: CGRect {
        switch tool {
        case .pen:
            let sb = strokeBounds
            let pad = max(lineWidth * 1.5, 8)
            return sb.insetBy(dx: -pad, dy: -pad)
        case .mosaic:
            let sb = strokeBounds
            let pad = effectiveMosaicBrushWidth * 0.5 + 3
            return sb.insetBy(dx: -pad, dy: -pad)
        case .step:
            let radius = effectiveStepRadius + 3
            return CGRect(x: startPoint.x - radius, y: startPoint.y - radius, width: radius * 2, height: radius * 2)
        case .text:
            let font = SafeTypography.systemFont(ofSize: effectiveTextFontSize, weight: .semibold)
            let display = text.isEmpty ? tr("批注文本", "Text") : text
            let size = (display as NSString).size(withAttributes: SafeTypography.attributes(font: font))
            return CGRect(x: startPoint.x - 5, y: startPoint.y - 4, width: size.width + 12, height: size.height + 8)
        default:
            return shapeRect.insetBy(dx: -5, dy: -5)
        }
    }

    /// 返回当前标注选中后可拖拽缩放的控制手柄坐标列表
    func controlHandles() -> [(AnnotationHandle, CGPoint)] {
        switch tool {
        case .arrow:
            return [
                (.arrowStart, startPoint),
                (.arrowEnd, endPoint)
            ]
        case .rect, .circle:
            let r = shapeRect
            return [
                (.topLeft,      CGPoint(x: r.minX, y: r.maxY)),
                (.topCenter,    CGPoint(x: r.midX, y: r.maxY)),
                (.topRight,     CGPoint(x: r.maxX, y: r.maxY)),
                (.middleLeft,   CGPoint(x: r.minX, y: r.midY)),
                (.middleRight,  CGPoint(x: r.maxX, y: r.midY)),
                (.bottomLeft,   CGPoint(x: r.minX, y: r.minY)),
                (.bottomCenter, CGPoint(x: r.midX, y: r.minY)),
                (.bottomRight,  CGPoint(x: r.maxX, y: r.minY))
            ]
        case .pen, .mosaic:
            let r = boundingRect
            return [
                (.topLeft,     CGPoint(x: r.minX, y: r.maxY)),
                (.topRight,    CGPoint(x: r.maxX, y: r.maxY)),
                (.bottomLeft,  CGPoint(x: r.minX, y: r.minY)),
                (.bottomRight, CGPoint(x: r.maxX, y: r.minY))
            ]
        case .text, .step:
            let r = boundingRect
            return [
                (.scaleBottomRight, CGPoint(x: r.maxX, y: r.minY))
            ]
        case .select:
            return []
        }
    }

    func hitTestHandle(_ point: CGPoint, radius: CGFloat = 11) -> AnnotationHandle? {
        for (handle, pt) in controlHandles() {
            if hypot(point.x - pt.x, point.y - pt.y) <= radius {
                return handle
            }
        }
        return nil
    }

    func hitTest(_ point: CGPoint) -> Bool {
        if tool == .arrow {
            if hitTestHandle(point, radius: 12) != nil { return true }
            return Self.distanceFromPoint(point, toSegmentStart: startPoint, end: endPoint) <= max(11, lineWidth * 2.4)
        }
        if tool == .pen {
            if hitTestHandle(point, radius: 12) != nil { return true }
            let threshold = max(10, lineWidth * 2.2)
            if pathPoints.count == 1 {
                return hypot(point.x - pathPoints[0].x, point.y - pathPoints[0].y) <= threshold
            }
            for i in 1..<pathPoints.count {
                if Self.distanceFromPoint(point, toSegmentStart: pathPoints[i - 1], end: pathPoints[i]) <= threshold {
                    return true
                }
            }
            return false
        }
        if tool == .mosaic {
            if hitTestHandle(point, radius: 12) != nil { return true }
            let threshold = effectiveMosaicBrushWidth * 0.55
            if pathPoints.count == 1 {
                return hypot(point.x - pathPoints[0].x, point.y - pathPoints[0].y) <= threshold
            }
            for i in 1..<pathPoints.count {
                if Self.distanceFromPoint(point, toSegmentStart: pathPoints[i - 1], end: pathPoints[i]) <= threshold {
                    return true
                }
            }
            return false
        }
        return boundingRect.insetBy(dx: -6, dy: -6).contains(point)
    }

    func translate(by delta: CGSize) {
        startPoint = CGPoint(x: startPoint.x + delta.width, y: startPoint.y + delta.height)
        endPoint = CGPoint(x: endPoint.x + delta.width, y: endPoint.y + delta.height)
        pathPoints = pathPoints.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0.001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}

/// 贴图内容类型（支持图片与纯文本贴图）
enum PinContent {
    case image(NSImage)
    case text(String)
}

/// 设置页屏幕录制权限单行引导阶段（未授权初始态 / 等待用户重启生效态）
enum ScreenPermissionGuideStage: Equatable {
    case initial
    case awaitingRestart
}

/// AI 接口连通性检测状态
enum AIConnectionStatus: Equatable {
    case unconfigured
    case unverified
    case checking
    case verified
    case failed(String)
}

/// 全局应用状态与偏好配置中心
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var languagePreference: AppLanguagePreference = L10n.preference {
        didSet {
            guard languagePreference != oldValue else { return }
            let resolved = L10n.setPreference(languagePreference)
            if appLanguage != resolved {
                appLanguage = resolved
            }
            if !GlobalHotkeyService.shared.isRecordingShortcut {
                GlobalHotkeyService.shared.reloadFromAppState()
            }
            MenuBarManager.shared.refreshPopoverContent()
            SettingsWindowManager.shared.refreshWindowTitle()
            NotificationCenter.default.post(name: .cutProLanguageDidChange, object: nil)
        }
    }
    @Published private(set) var appLanguage: AppLanguage = L10n.current
    @Published var theme: BrandTheme = .indigo {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "cutpro.theme") }
    }
    @Published var translationTargetLanguage: TranslationTargetLanguage = .auto {
        didSet { UserDefaults.standard.set(translationTargetLanguage.rawValue, forKey: "cutpro.translate_lang") }
    }
    @Published var selectedAIEngine: String = "Qwen Token Plan" {
        didSet { UserDefaults.standard.set(selectedAIEngine, forKey: "cutpro.ai_engine") }
    }
    @Published var aiBaseURL: String = "" {
        didSet {
            UserDefaults.standard.set(aiBaseURL, forKey: "cutpro.ai_base_url")
            syncAIConnectionStatusWithFingerprint()
        }
    }
    @Published var aiAPIKey: String = "" {
        didSet {
            UserDefaults.standard.set(aiAPIKey, forKey: "cutpro.ai_key")
            syncAIConnectionStatusWithFingerprint()
        }
    }
    @Published var translateModel: String = "" {
        didSet {
            UserDefaults.standard.set(translateModel, forKey: "cutpro.translate_model")
            syncAIConnectionStatusWithFingerprint()
        }
    }
    @Published var visionModel: String = "" {
        didSet {
            UserDefaults.standard.set(visionModel, forKey: "cutpro.vision_model")
            syncAIConnectionStatusWithFingerprint()
        }
    }
    @Published var verifiedAIConfigFingerprint: String = "" {
        didSet { UserDefaults.standard.set(verifiedAIConfigFingerprint, forKey: "cutpro.ai_verified_fp") }
    }
    @Published var aiConnectionStatus: AIConnectionStatus = .unconfigured

    /// 只有当前配置已真实检测通过，截图工具栏里的 AI 入口才会点亮
    var isAIReady: Bool {
        let current = AIService.currentConfigFingerprint()
        return !current.isEmpty && current == verifiedAIConfigFingerprint
    }
    @Published var saveDirectoryPath: String = {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        return desktop?.path ?? NSHomeDirectory()
    }() {
        didSet { UserDefaults.standard.set(saveDirectoryPath, forKey: "cutpro.save_dir") }
    }
    /// 区域录屏声音偏好：默认开启电脑声音、关闭麦克风（首次使用不弹授权也不误录杂音）
    @Published var recordSystemAudio: Bool = true {
        didSet { UserDefaults.standard.set(recordSystemAudio, forKey: "cutpro.recorder.system_audio") }
    }
    @Published var recordMicrophone: Bool = false {
        didSet { UserDefaults.standard.set(recordMicrophone, forKey: "cutpro.recorder.mic_audio") }
    }

    @Published var historyItems: [CaptureHistoryItem] = []
    @Published var activePinCount: Int = 0
    @Published var arePinsHidden: Bool = false
    @Published var toastMessage: String?

    @Published var hasScreenPermission: Bool = false
    @Published var hasAccessibilityPermission: Bool = false
    @Published var isRunningFromInstaller: Bool = PermissionService.isRunningFromInstaller
    @Published var screenPermissionGuideStage: ScreenPermissionGuideStage = .initial
    @Published var isResettingScreenPermission: Bool = false
    @Published var accessibilityPermissionGuide = AccessibilityPermissionGuideState(hasPermission: false)
    /// 当实际抓屏被系统拒绝时锁存，防止 CGPreflightScreenCaptureAccess 假阳性把状态刷回已开启
    private var isScreenPermissionDeniedConfirmed: Bool = false
    private var activeObserver: NSObjectProtocol?
    private var localeObserver: NSObjectProtocol?

    @Published var captureShortcut: ShortcutCombo = .defaultCapture {
        didSet { saveShortcut(captureShortcut, forKey: "cutpro.shortcut.capture") }
    }
    @Published var longScreenshotShortcut: ShortcutCombo = .defaultLongScreenshot {
        didSet { saveShortcut(longScreenshotShortcut, forKey: "cutpro.shortcut.long_screenshot") }
    }
    @Published var screenRecordShortcut: ShortcutCombo = .defaultScreenRecord {
        didSet { saveShortcut(screenRecordShortcut, forKey: "cutpro.shortcut.screen_record") }
    }
    @Published var pinShortcut: ShortcutCombo = .defaultPin {
        didSet { saveShortcut(pinShortcut, forKey: "cutpro.shortcut.pin") }
    }
    @Published var passthroughShortcut: ShortcutCombo = .defaultPassthrough {
        didSet { saveShortcut(passthroughShortcut, forKey: "cutpro.shortcut.passthrough") }
    }
    @Published var shortcutStatuses: [ShortcutAction: ShortcutRegisterStatus] = [:]

    private init() {
        if let rawTheme = UserDefaults.standard.string(forKey: "cutpro.theme"),
           let savedTheme = BrandTheme(rawValue: rawTheme) {
            self.theme = savedTheme
        }
        if let rawLang = UserDefaults.standard.string(forKey: "cutpro.translate_lang"),
           let savedLang = TranslationTargetLanguage(rawValue: rawLang) {
            self.translationTargetLanguage = savedLang
        }
        if let engine = UserDefaults.standard.string(forKey: "cutpro.ai_engine") {
            self.selectedAIEngine = engine
        }
        if let key = UserDefaults.standard.string(forKey: "cutpro.ai_key") {
            self.aiAPIKey = key
        }
        if let url = UserDefaults.standard.string(forKey: "cutpro.ai_base_url") {
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || (self.aiAPIKey.isEmpty && trimmed == "https://api.deepseek.com/v1") {
                self.aiBaseURL = AIService.effectiveDefaultBaseURL
            } else {
                self.aiBaseURL = trimmed
            }
        } else {
            self.aiBaseURL = AIService.effectiveDefaultBaseURL
        }
        if let tModel = UserDefaults.standard.string(forKey: "cutpro.translate_model") {
            let trimmed = tModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || (self.aiAPIKey.isEmpty && trimmed == "deepseek-chat") {
                self.translateModel = AIService.effectiveDefaultTranslateModel
            } else {
                self.translateModel = trimmed
            }
        } else {
            self.translateModel = AIService.effectiveDefaultTranslateModel
        }
        if let vModel = UserDefaults.standard.string(forKey: "cutpro.vision_model") {
            let trimmed = vModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || (self.aiAPIKey.isEmpty && trimmed == "gemini-2.5-pro") {
                self.visionModel = AIService.effectiveDefaultVisionModel
            } else {
                self.visionModel = trimmed
            }
        } else {
            self.visionModel = AIService.effectiveDefaultVisionModel
        }
        if let savedFP = UserDefaults.standard.string(forKey: "cutpro.ai_verified_fp") {
            self.verifiedAIConfigFingerprint = savedFP
        }
        if let dir = UserDefaults.standard.string(forKey: "cutpro.save_dir") {
            self.saveDirectoryPath = dir
        }
        if UserDefaults.standard.object(forKey: "cutpro.recorder.system_audio") != nil {
            self.recordSystemAudio = UserDefaults.standard.bool(forKey: "cutpro.recorder.system_audio")
        }
        if UserDefaults.standard.object(forKey: "cutpro.recorder.mic_audio") != nil {
            self.recordMicrophone = UserDefaults.standard.bool(forKey: "cutpro.recorder.mic_audio")
        }
        if let cap = Self.loadShortcut(forKey: "cutpro.shortcut.capture") {
            self.captureShortcut = cap
        }
        if let longShot = Self.loadShortcut(forKey: "cutpro.shortcut.long_screenshot") {
            self.longScreenshotShortcut = longShot
        }
        if let rec = Self.loadShortcut(forKey: "cutpro.shortcut.screen_record") {
            self.screenRecordShortcut = rec
        }
        if let pin = Self.loadShortcut(forKey: "cutpro.shortcut.pin") {
            self.pinShortcut = pin
        }
        if let pass = Self.loadShortcut(forKey: "cutpro.shortcut.passthrough") {
            self.passthroughShortcut = pass
        }
        syncAIConnectionStatusWithFingerprint()
        // 若本机存在打包内置的私有密钥且尚未自动校验，启动后静默检测一次确保真实可用
        if aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && AIService.hasBundledLocalKey && !isAIReady {
            verifyAIConnection()
        }
        let initialAX = PermissionService.hasAccessibilityPermission()
        self.hasAccessibilityPermission = initialAX
        self.accessibilityPermissionGuide = AccessibilityPermissionGuideState(hasPermission: initialAX)
        refreshPermissions(notifyHotkeyIfNeeded: false)
        // 应用切回前台时自动静默核对权限与安装路径状态（不触发系统弹窗）
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions()
            }
        }
        // 系统语言变化时，若当前为「跟随系统」则自动同步刷新全软件界面语言
        localeObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.languagePreference == .system else { return }
                let resolved = L10n.refreshFromSystemLocale()
                guard self.appLanguage != resolved else { return }
                self.appLanguage = resolved
                if !GlobalHotkeyService.shared.isRecordingShortcut {
                    GlobalHotkeyService.shared.reloadFromAppState()
                }
                MenuBarManager.shared.refreshPopoverContent()
                SettingsWindowManager.shared.refreshWindowTitle()
                NotificationCenter.default.post(name: .cutProLanguageDidChange, object: nil)
            }
        }
    }

    func syncAIConnectionStatusWithFingerprint() {
        let fp = AIService.currentConfigFingerprint()
        if fp.isEmpty {
            aiConnectionStatus = .unconfigured
        } else if fp == verifiedAIConfigFingerprint {
            aiConnectionStatus = .verified
        } else {
            aiConnectionStatus = .unverified
        }
    }

    func verifyAIConnection() {
        let fp = AIService.currentConfigFingerprint()
        guard !fp.isEmpty else {
            aiConnectionStatus = .unconfigured
            return
        }
        aiConnectionStatus = .checking
        Task { [weak self] in
            do {
                let verifiedFP = try await AIService.testConnection()
                await MainActor.run {
                    guard let self else { return }
                    // 仅当检测返回时配置未被用户再次改写，才记为已通过
                    if AIService.currentConfigFingerprint() == verifiedFP {
                        self.verifiedAIConfigFingerprint = verifiedFP
                        self.aiConnectionStatus = .verified
                    } else {
                        self.syncAIConnectionStatusWithFingerprint()
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    if self.verifiedAIConfigFingerprint == fp {
                        self.verifiedAIConfigFingerprint = ""
                    }
                    let msg: String
                    if let urlErr = error as? URLError {
                        switch urlErr.code {
                        case .notConnectedToInternet: msg = tr("网络未连接，请检查网络", "No internet connection")
                        case .timedOut: msg = tr("连接超时，请检查接口地址或网络", "Connection timed out — check Base URL or network")
                        case .cannotFindHost, .cannotConnectToHost: msg = tr("无法连接到接口地址，请检查配置", "Cannot connect to Base URL — check settings")
                        default: msg = tr("网络请求失败，请检查接口地址", "Network request failed — check Base URL")
                        }
                    } else {
                        msg = error.localizedDescription
                    }
                    self.aiConnectionStatus = .failed(msg)
                }
            }
        }
    }

    func shortcut(for action: ShortcutAction) -> ShortcutCombo {
        switch action {
        case .capture:        return captureShortcut
        case .longScreenshot: return longScreenshotShortcut
        case .screenRecord:   return screenRecordShortcut
        }
    }

    func setShortcut(_ combo: ShortcutCombo, for action: ShortcutAction) {
        switch action {
        case .capture:        captureShortcut = combo
        case .longScreenshot: longScreenshotShortcut = combo
        case .screenRecord:   screenRecordShortcut = combo
        }
    }

    private func saveShortcut(_ combo: ShortcutCombo, forKey key: String) {
        if let data = try? JSONEncoder().encode(combo) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func loadShortcut(forKey key: String) -> ShortcutCombo? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ShortcutCombo.self, from: data)
    }

    func refreshPermissions(notifyHotkeyIfNeeded: Bool = true) {
        let nextScreenPerm: Bool
        if isScreenPermissionDeniedConfirmed {
            nextScreenPerm = false
        } else {
            nextScreenPerm = PermissionService.hasScreenRecordingPermission()
            if nextScreenPerm && !isResettingScreenPermission && screenPermissionGuideStage != .initial {
                screenPermissionGuideStage = .initial
            }
        }
        if hasScreenPermission != nextScreenPerm {
            hasScreenPermission = nextScreenPerm
        }

        let axGranted = PermissionService.hasAccessibilityPermission()
        if hasAccessibilityPermission != axGranted {
            hasAccessibilityPermission = axGranted
        }
        var nextGuide = accessibilityPermissionGuide
        let axBecameGranted = nextGuide.syncPermission(axGranted)
        if accessibilityPermissionGuide != nextGuide {
            accessibilityPermissionGuide = nextGuide
        }
        if notifyHotkeyIfNeeded && axBecameGranted && !GlobalHotkeyService.shared.isRecordingShortcut {
            GlobalHotkeyService.shared.reloadFromAppState()
        }

        let runningFromInstaller = PermissionService.isRunningFromInstaller
        if isRunningFromInstaller != runningFromInstaller {
            isRunningFromInstaller = runningFromInstaller
        }
    }

    /// 引导用户开启「辅助功能 / 设备控制」权限（供设置页与长截图统一复用）
    func requestAccessibilityPermissionFromGuide() {
        // 首次触发时向系统发起一次登记，确保 CutPro 出现在系统开关列表里；后续再次点「系统设置」直接直达页面不再重复弹窗
        if accessibilityPermissionGuide.stage == .initial {
            PermissionService.requestAccessibilityPermission()
        }
        PermissionService.openAccessibilitySettings()
        refreshPermissions()
        if !hasAccessibilityPermission {
            accessibilityPermissionGuide.markRequestedOpen()
        }
    }

    /// 一键清理「辅助功能 / 设备控制」旧签名残留记录并引导重开（绝不影响屏幕录制权限）
    func resetStaleAccessibilityPermissionFromGuide() {
        guard !accessibilityPermissionGuide.isResetting else { return }
        accessibilityPermissionGuide.beginReset()
        PermissionService.resetStaleAccessibilityPermissionAndPrompt { [weak self] succeeded in
            guard let self else { return }
            let grantedNow = PermissionService.hasAccessibilityPermission()
            if self.hasAccessibilityPermission != grantedNow {
                self.hasAccessibilityPermission = grantedNow
            }
            self.accessibilityPermissionGuide.finishReset(grantedNow: grantedNow)
            if grantedNow {
                if !GlobalHotkeyService.shared.isRecordingShortcut {
                    GlobalHotkeyService.shared.reloadFromAppState()
                }
                let short = PermissionService.accessibilityShortName()
                self.showToast(tr("已开启\(short)权限", "\(short) permission enabled"))
            } else {
                let settingName = PermissionService.accessibilitySettingDisplayName()
                self.showToast(
                    succeeded
                    ? tr("已清理旧记录，请在「\(settingName)」重开开关", "Cleared stale entry — re-enable in \(settingName)")
                    : tr("已打开「\(settingName)」，请删除旧项并重开开关", "Opened \(settingName) — remove old entry and re-enable")
                )
            }
        }
    }

    /// 当实际抓屏被系统拒绝时，锁存未生效状态以便在设置页展示引导与修复入口
    func markScreenPermissionDenied() {
        isScreenPermissionDeniedConfirmed = true
        hasScreenPermission = false
    }

    /// 当真实抓屏成功时解除拒绝锁存并同步为已开启
    func markScreenPermissionVerified() {
        isScreenPermissionDeniedConfirmed = false
        hasScreenPermission = true
        if !isResettingScreenPermission {
            screenPermissionGuideStage = .initial
        }
    }

    func addHistory(image: NSImage, summaryText: String? = nil) {
        let finalSummary = summaryText ?? tr("桌面截图", "Screenshot")
        let rep = image.representations.first
        let rawW = max(rep?.pixelsWide ?? 0, Int(image.size.width))
        let rawH = max(rep?.pixelsHigh ?? 0, Int(image.size.height))

        // 超长图入历史库时仅保留最长边 <= 4,096px 的轻量副本，避免数百 MB 巨图常驻内存
        var storedImage = image
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           max(cg.width, cg.height) > 4_096 {
            let downscaled = LosslessPNGEncoder.downscale(cg, maxPixelDimension: 4_096)
            let exactScale = 4_096.0 / CGFloat(max(cg.width, cg.height))
            let ptSize = NSSize(
                width: max(1, image.size.width * exactScale),
                height: max(1, image.size.height * exactScale)
            )
            storedImage = NSImage(cgImage: downscaled, size: ptSize)
        }

        let item = CaptureHistoryItem(
            id: UUID(),
            image: storedImage,
            createdAt: Date(),
            pixelWidth: rawW,
            pixelHeight: rawH,
            summaryText: finalSummary
        )
        historyItems.insert(item, at: 0)
        if historyItems.count > 12 {
            historyItems = Array(historyItems.prefix(12))
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        ToastHUD.shared.show(message: message, theme: theme)
    }
}

/// 轻量化系统级悬浮轻提示（替代冗长弹窗，不抢焦点）
@MainActor
final class ToastHUD {
    static let shared = ToastHUD()
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    private init() {}

    func show(message: String, theme: BrandTheme) {
        hideWorkItem?.cancel()
        panel?.close()

        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let targetScreen = screen else { return }

        let label = NSTextField(labelWithString: message)
        label.font = SafeTypography.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.sizeToFit()

        let width = min(max(label.frame.width + 44, 180), 460)
        let height: CGFloat = 36
        let originX = targetScreen.frame.midX - width / 2
        let originY = targetScreen.frame.maxY - 90

        let hud = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.level = .screenSaver
        hud.hidesOnDeactivate = false
        hud.ignoresMouseEvents = true
        hud.hasShadow = true

        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.backgroundColor = NSColor(srgbRed: 0x18/255, green: 0x18/255, blue: 0x1C/255, alpha: 0.92).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = theme.primaryNSColor.withAlphaComponent(0.55).cgColor

        let dot = NSView(frame: NSRect(x: 14, y: (height - 8) / 2, width: 8, height: 8))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = theme.primaryNSColor.cgColor
        container.addSubview(dot)

        label.frame = NSRect(x: 30, y: (height - label.frame.height) / 2, width: width - 42, height: label.frame.height)
        container.addSubview(label)

        hud.contentView = container
        hud.orderFrontRegardless()
        self.panel = hud

        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
        self.hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}
