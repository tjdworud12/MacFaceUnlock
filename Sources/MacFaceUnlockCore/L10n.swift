import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case ko
    case en

    public var id: String { rawValue }
    public var shortLabel: String {
        switch self {
        case .ko: return "한국어"
        case .en: return "EN"
        }
    }

    public static var systemDefault: AppLanguage {
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.hasPrefix("ko") ? .ko : .en
    }
}

/// Lightweight zero-dependency localization helper for SwiftPM macOS apps.
/// Automatically follows macOS system language (`ko` -> Korean, otherwise English)
/// and supports live in-app switching via UserDefaults.
public enum L10n {
    private static let defaultsKey = "com.macfaceunlock.language"

    public static var current: AppLanguage {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let lang = AppLanguage(rawValue: raw) {
                return lang
            }
            return .systemDefault
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    public static var isKorean: Bool { current == .ko }

    public static func t(_ ko: String, _ en: String) -> String {
        current == .ko ? ko : en
    }
}
