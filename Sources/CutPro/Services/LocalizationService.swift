import Foundation

/// 当前实际生效的应用界面语言（可扩展：未来新增 .ja / .ko / .zhHant 即可）
enum AppLanguage: String, CaseIterable, Codable, Equatable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"
}

/// 用户可选的界面语言偏好（默认跟随系统，非中文系统自动兜底英文）
enum AppLanguagePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    var id: String { rawValue }

    /// 展示名：系统默认随当前界面语言变化；具体语言恒用各自母语展示，防止误切后找不到切回入口
    func displayName(in language: AppLanguage = L10n.current) -> String {
        switch self {
        case .system:
            return language == .zhHans ? "跟随系统" : "System Default"
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

extension Notification.Name {
    static let cutProLanguageDidChange = Notification.Name("com.cutpro.languageDidChange")
}

/// 中央线程安全多语言服务（无资源 Bundle 依赖，兼容 swift build、独立断言测试与 .app 包）
enum L10n {
    static let storageKey = "cutpro.app_language"

    private static let lock = NSLock()
    private static var cachedPreference: AppLanguagePreference = {
        if let raw = UserDefaults.standard.string(forKey: storageKey),
           let pref = AppLanguagePreference(rawValue: raw) {
            return pref
        }
        return .system
    }()
    private static var cachedLanguage: AppLanguage = resolve(
        preference: cachedPreference,
        preferredLanguages: Locale.preferredLanguages
    )

    nonisolated static var preference: AppLanguagePreference {
        lock.lock()
        defer { lock.unlock() }
        return cachedPreference
    }

    nonisolated static var current: AppLanguage {
        lock.lock()
        defer { lock.unlock() }
        return cachedLanguage
    }

    /// 纯函数：根据用户偏好与系统首选语言列表解析最终生效界面语言
    /// 规则：中文（含简/繁区域标识）归入 .zhHans；其他所有非中文语种或空列表一律兜底 .en
    nonisolated static func resolve(
        preference: AppLanguagePreference,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        switch preference {
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        case .system:
            guard let primary = preferredLanguages.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !primary.isEmpty else {
                return .en
            }
            if primary.hasPrefix("zh") {
                return .zhHans
            }
            return .en
        }
    }

    @discardableResult
    nonisolated static func setPreference(_ pref: AppLanguagePreference, persist: Bool = true) -> AppLanguage {
        let resolved = resolve(preference: pref, preferredLanguages: Locale.preferredLanguages)
        lock.lock()
        cachedPreference = pref
        cachedLanguage = resolved
        lock.unlock()
        if persist {
            UserDefaults.standard.set(pref.rawValue, forKey: storageKey)
        }
        return resolved
    }

    @discardableResult
    nonisolated static func refreshFromSystemLocale() -> AppLanguage {
        lock.lock()
        let pref = cachedPreference
        let resolved = resolve(preference: pref, preferredLanguages: Locale.preferredLanguages)
        cachedLanguage = resolved
        lock.unlock()
        return resolved
    }
}

/// 全局轻量双语文案函数（线程安全）
nonisolated func tr(_ zh: String, _ en: String) -> String {
    L10n.current == .zhHans ? zh : en
}
