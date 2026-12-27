import AppKit
import Foundation

/// 翻译目标语言选项
enum TranslationTargetLanguage: String, CaseIterable, Identifiable, Codable {
    case auto = "auto"
    case zh   = "zh"
    case en   = "en"
    case ja   = "ja"
    case ko   = "ko"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return tr("自动中英互译", "Auto (ZH ↔ EN)")
        case .zh:   return tr("简体中文", "Simplified Chinese")
        case .en:   return tr("英文", "English")
        case .ja:   return tr("日文", "Japanese")
        case .ko:   return tr("韩文", "Korean")
        }
    }

    var promptInstruction: String {
        switch self {
        case .auto:
            return "若原文主要是中文则准确流畅地翻译成英文；若原文主要是外文（英文/日文/韩文等）则准确流畅地翻译成自然地道的简体中文。"
        case .zh:
            return "将所有内容准确流畅地翻译成自然地道的简体中文。"
        case .en:
            return "Translate all content accurately and naturally into concise English."
        case .ja:
            return "すべての内容を自然で正確な日本語に翻訳してください。"
        case .ko:
            return "모든 내용을 자연스럽고 정확한 한국어로 번역해 주세요."
        }
    }
}

/// AI 对话单条消息模型
struct AIChatMessage: Identifiable, Equatable {
    enum Role: String {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var content: String
    var isStreaming: Bool

    init(id: UUID = UUID(), role: Role, content: String, isStreaming: Bool = false) {
        self.id = id
        self.role = role
        self.content = content
        self.isStreaming = isStreaming
    }
}

enum AIServiceError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint
    case invalidImage
    case invalidResponse
    case httpError(Int, String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return tr("请先在「CutPro 设置 → AI 助手」填写 API 密钥", "Enter an API Key in CutPro Settings → AI Assistant")
        case .invalidEndpoint:
            return tr("AI 接口地址格式无效，请检查设置", "Invalid AI Base URL — please check Settings")
        case .invalidImage:
            return tr("截图图像编码失败", "Failed to encode screenshot image")
        case .invalidResponse:
            return tr("模型返回格式异常", "Unexpected response format from model")
        case .httpError(_, let msg):
            return msg
        }
    }
}

/// 兼容 OpenAI 格式的视觉与翻译 AI 服务（优先读取用户在设置中填写的密钥，支持本机 .env.local 打包注入）
enum AIService {
    struct ResolvedConfig {
        let completionsURL: URL
        let apiKey: String
        let translateModel: String
        let visionModel: String
    }

    static let defaultBaseURL = "https://dashscope.aliyuncs.com/compatible-mode/v1"
    static let defaultTranslateModel = "qwen-turbo"
    static let defaultVisionModel = "qwen-vl-plus"

    /// 当前本机打包产物是否已内置私有默认密钥
    static var hasBundledLocalKey: Bool {
        let envKey = ProcessInfo.processInfo.environment["CUTPRO_AI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plistKey = (Bundle.main.object(forInfoDictionaryKey: "CutProAIAPIKey") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !envKey.isEmpty || !plistKey.isEmpty
    }

    /// 是否已完成 AI 密钥配置（支持设置页填写、环境变量或本机打包内置）
    static var isConfigured: Bool {
        let savedKey = (UserDefaults.standard.string(forKey: "cutpro.ai_key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !savedKey.isEmpty || hasBundledLocalKey
    }

    /// 返回当前生效配置（地址 + 密钥 + 模型）的唯一指纹；未填密钥时返回空串
    static func currentConfigFingerprint() -> String {
        guard let config = try? resolveConfig() else { return "" }
        return "\(config.completionsURL.absoluteString)|\(config.apiKey)|\(config.translateModel)|\(config.visionModel)"
    }

    /// 轻量连通性检测：真实请求一次 1-token 对话，校验密钥、接口地址与模型是否全部畅通
    static func testConnection() async throws -> String {
        let config = try resolveConfig()
        var payload: [String: Any] = [
            "model": config.translateModel,
            "max_tokens": 1,
            "temperature": 0,
            "messages": [
                ["role": "user", "content": "hi"]
            ]
        ]
        if shouldDisableThinking(for: config, model: config.translateModel) {
            payload["enable_thinking"] = false
        }

        var request = URLRequest(url: config.completionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, friendlyErrorMessage(statusCode: http.statusCode, rawBody: msg))
        }
        return "\(config.completionsURL.absoluteString)|\(config.apiKey)|\(config.translateModel)|\(config.visionModel)"
    }

    /// 将常见 API 报错转换为普通用户一眼能看懂的提示
    static func friendlyErrorMessage(statusCode: Int, rawBody: String) -> String {
        let lower = rawBody.lowercased()
        switch statusCode {
        case 401:
            return tr("API 密钥无效或已过期，请检查后重试", "Invalid or expired API Key — please check and retry")
        case 403:
            return tr("当前密钥没有调用权限或额度不足", "API Key lacks permission or quota")
        case 404:
            if lower.contains("model") {
                return tr("指定的模型名称不存在，请检查模型设置", "Model not found — please check model settings")
            }
            return tr("接口地址有误，请检查接口地址格式", "Invalid Base URL — please check endpoint format")
        case 429:
            return tr("请求过于频繁或账号余额不足", "Rate limit exceeded or insufficient balance")
        case 500...599:
            return tr("AI 服务端暂时不可用，请稍后重试", "AI service temporarily unavailable — try again later")
        default:
            if lower.contains("invalid_api_key") || lower.contains("incorrect api key") {
                return tr("API 密钥无效，请检查后重试", "Invalid API Key — please check and retry")
            }
            if lower.contains("model") && (lower.contains("not found") || lower.contains("not exist")) {
                return tr("模型名称不可用，请检查模型设置", "Model unavailable — please check model settings")
            }
            return tr("连接失败（状态码 \(statusCode)），请检查密钥与地址", "Connection failed (HTTP \(statusCode)) — check key and URL")
        }
    }

    /// 供设置页展示的默认占位值
    static var effectiveDefaultBaseURL: String {
        firstNonEmpty(
            ProcessInfo.processInfo.environment["CUTPRO_AI_BASE_URL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAIBaseURL") as? String,
            defaultBaseURL
        )
    }

    static var effectiveDefaultTranslateModel: String {
        firstNonEmpty(
            ProcessInfo.processInfo.environment["CUTPRO_AI_TRANSLATE_MODEL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAITranslateModel") as? String,
            defaultTranslateModel
        )
    }

    static var effectiveDefaultVisionModel: String {
        firstNonEmpty(
            ProcessInfo.processInfo.environment["CUTPRO_AI_VISION_MODEL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAIVisionModel") as? String,
            defaultVisionModel
        )
    }

    private static func resolveConfig() throws -> ResolvedConfig {
        let defaults = UserDefaults.standard
        let apiKey = firstNonEmpty(
            defaults.string(forKey: "cutpro.ai_key"),
            ProcessInfo.processInfo.environment["CUTPRO_AI_API_KEY"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAIAPIKey") as? String
        )
        guard !apiKey.isEmpty else {
            throw AIServiceError.missingAPIKey
        }

        let rawBaseURL = firstNonEmpty(
            defaults.string(forKey: "cutpro.ai_base_url"),
            ProcessInfo.processInfo.environment["CUTPRO_AI_BASE_URL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAIBaseURL") as? String,
            defaultBaseURL
        )
        guard let completionsURL = normalizeCompletionsURL(rawBaseURL) else {
            throw AIServiceError.invalidEndpoint
        }

        let tModel = firstNonEmpty(
            defaults.string(forKey: "cutpro.translate_model"),
            ProcessInfo.processInfo.environment["CUTPRO_AI_TRANSLATE_MODEL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAITranslateModel") as? String,
            defaultTranslateModel
        )
        let vModel = firstNonEmpty(
            defaults.string(forKey: "cutpro.vision_model"),
            ProcessInfo.processInfo.environment["CUTPRO_AI_VISION_MODEL"],
            Bundle.main.object(forInfoDictionaryKey: "CutProAIVisionModel") as? String,
            defaultVisionModel
        )

        return ResolvedConfig(
            completionsURL: completionsURL,
            apiKey: apiKey,
            translateModel: tModel,
            visionModel: vModel
        )
    }

    private static func firstNonEmpty(_ candidates: String?...) -> String {
        for item in candidates {
            let trimmed = (item ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return ""
    }

    /// 自动兼容用户填写的 Base URL（是否带 /chat/completions 或结尾斜杠均可正常工作）
    private static func normalizeCompletionsURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.hasSuffix("/chat/completions") {
            trimmed += "/chat/completions"
        }
        return URL(string: trimmed)
    }

    // MARK: - 1. 批量文本块极速翻译（供对照模式与原图覆盖模式共享）

    static func translateBlocks(
        texts: [String],
        targetLanguage: TranslationTargetLanguage
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        let config = try resolveConfig()

        let numbered = texts.enumerated().map { idx, text in
            "\(idx + 1). \(text)"
        }.joined(separator: "\n")

        let systemPrompt = """
        你是一位专业翻译专家。\(targetLanguage.promptInstruction)
        严格遵守以下输出规则：
        1. 用户会给你一个带编号的文本列表（共 \(texts.count) 条）。
        2. 你必须仅返回一个合法的 JSON 字符串数组，数组长度必须严格等于 \(texts.count)，按原编号顺序逐条对应。
        3. 不要输出任何 Markdown 代码块标记（不要 ```json），不要任何额外解释，只输出纯 JSON 数组。
        4. 保持专业术语准确、译文简洁紧凑，适合直接排版在屏幕界面中。
        """

        var payload: [String: Any] = [
            "model": config.translateModel,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": numbered]
            ]
        ]
        if shouldDisableThinking(for: config, model: config.translateModel) {
            payload["enable_thinking"] = false
        }

        let rawContent = try await sendChatCompletion(payload: payload, config: config, timeout: 25)
        if let parsed = parseJSONStringArray(from: rawContent), parsed.count == texts.count {
            return parsed
        }

        // 兜底：按行拆解并清洗编号前缀，保证与原块一一对应
        let fallbackLines = rawContent
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { line -> String in
                if let range = line.range(of: #"^\d+[\.\)、]\s*"#, options: .regularExpression) {
                    return String(line[range.upperBound...])
                }
                return line
            }

        if fallbackLines.count == texts.count {
            return fallbackLines
        }
        // 若行数仍不一致，单段兜底直接返回合并译文，避免报错空白
        if texts.count == 1 {
            return [rawContent.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        var aligned: [String] = []
        for i in 0..<texts.count {
            aligned.append(i < fallbackLines.count ? fallbackLines[i] : texts[i])
        }
        return aligned
    }

    // MARK: - 2. 视觉直接看图翻译（当离线 OCR 未检出文字时的智能兜底）

    static func translateImageDirectly(
        image: NSImage,
        targetLanguage: TranslationTargetLanguage
    ) async throws -> (sourceText: String, translatedText: String) {
        let config = try resolveConfig()
        guard let dataURL = encodeImageToJPEGDataURL(image, maxDimension: 1400, quality: 0.80) else {
            throw AIServiceError.invalidImage
        }

        let prompt = """
        请识别这张图片中的所有主要文字内容，并完成翻译。\(targetLanguage.promptInstruction)
        若图片中没有任何文字，请返回 {"source":"","translation":""}。
        严格返回 JSON 对象格式（不要 Markdown 代码块）：{"source":"识别出的原文","translation":"对应译文"}
        """

        var payload: [String: Any] = [
            "model": config.visionModel,
            "temperature": 0.2,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        ["type": "image_url", "image_url": ["url": dataURL]]
                    ]
                ]
            ]
        ]
        if shouldDisableThinking(for: config, model: config.visionModel) {
            payload["enable_thinking"] = false
        }

        let raw = try await sendChatCompletion(payload: payload, config: config, timeout: 30)
        if let data = extractJSONObjectString(from: raw)?.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let src = (dict["source"] as? String) ?? ""
            let dst = (dict["translation"] as? String) ?? raw
            return (src.trimmingCharacters(in: .whitespacesAndNewlines), dst.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return ("", raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - 3. 截图问 AI 流式多轮视觉对话（qwen3.7-plus 高性价比视觉理解）

    static func streamVisionChat(
        image: NSImage,
        history: [AIChatMessage],
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws {
        let config = try resolveConfig()
        guard let dataURL = encodeImageToJPEGDataURL(image, maxDimension: 1600, quality: 0.82) else {
            throw AIServiceError.invalidImage
        }

        let systemContent = tr(
            "你是集成在 Mac 截图效率工具 CutPro 中的视觉 AI 助手。请始终用清晰、简洁、结构化的简体中文回答用户关于截图的问题；如果截图上有用户手绘的箭头、红框或文字标注，请重点关注标注指向的位置。直接给出高价值结论，不要寒暄废话。",
            "You are the visual AI assistant built into CutPro for macOS. Respond in clear, concise, well-structured English unless the user explicitly asks in another language. If the screenshot contains user-drawn arrows, boxes, or text callouts, focus on the highlighted areas. Deliver high-value answers directly without filler."
        )
        var apiMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": systemContent
            ]
        ]

        var attachedImage = false
        for msg in history where !msg.content.isEmpty {
            if msg.role == .user && !attachedImage {
                attachedImage = true
                apiMessages.append([
                    "role": "user",
                    "content": [
                        ["type": "text", "text": msg.content],
                        ["type": "image_url", "image_url": ["url": dataURL]]
                    ]
                ])
            } else {
                apiMessages.append([
                    "role": msg.role.rawValue,
                    "content": msg.content
                ])
            }
        }

        var payload: [String: Any] = [
            "model": config.visionModel,
            "stream": true,
            "temperature": 0.4,
            "messages": apiMessages
        ]
        if shouldDisableThinking(for: config, model: config.visionModel) {
            payload["enable_thinking"] = false
        }

        var request = URLRequest(url: config.completionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            var errBody = ""
            for try await line in bytes.lines {
                errBody += line
                if errBody.count > 260 { break }
            }
            throw AIServiceError.httpError(http.statusCode, friendlyErrorMessage(statusCode: http.statusCode, rawBody: errBody))
        }

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let jsonPart = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonPart == "[DONE]" { break }
            guard let data = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let content = delta["content"] as? String,
                  !content.isEmpty else {
                continue
            }
            await onDelta(content)
        }
    }

    // MARK: - 底层网络与编码辅助

    private static func shouldDisableThinking(for config: ResolvedConfig, model: String) -> Bool {
        let host = config.completionsURL.host?.lowercased() ?? ""
        return host.contains("aliyuncs.com") || model.lowercased().hasPrefix("qwen")
    }

    private static func sendChatCompletion(payload: [String: Any], config: ResolvedConfig, timeout: TimeInterval) async throws -> String {
        var request = URLRequest(url: config.completionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, friendlyErrorMessage(statusCode: http.statusCode, rawBody: msg))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse
        }
        return content
    }

    /// 将截图按最长边压缩并编码为 JPEG Data URL，兼顾清晰度、极速传输与省 Token
    static func encodeImageToJPEGDataURL(_ image: NSImage, maxDimension: CGFloat = 1600, quality: CGFloat = 0.82) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 0, srcH > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(srcW, srcH))
        let dstW = max(16, Int((srcW * scale).rounded()))
        let dstH = max(16, Int((srcH * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: dstW,
            pixelsHigh: dstH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.white.setFill()
        CGRect(x: 0, y: 0, width: dstW, height: dstH).fill()
        NSImage(cgImage: cgImage, size: NSSize(width: dstW, height: dstH)).draw(in: NSRect(x: 0, y: 0, width: dstW, height: dstH))
        NSGraphicsContext.restoreGraphicsState()

        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }
        return "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
    }

    private static func parseJSONStringArray(from raw: String) -> [String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "["),
              let end = trimmed.lastIndex(of: "]"),
              start < end else {
            return nil
        }
        let slice = String(trimmed[start...end])
        guard let data = slice.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return nil
        }
        return arr
    }

    private static func extractJSONObjectString(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start < end else {
            return nil
        }
        return String(trimmed[start...end])
    }
}
