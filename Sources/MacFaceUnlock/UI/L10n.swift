import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case ko
    case en

    var id: String { rawValue }
    var shortLabel: String {
        switch self {
        case .ko: return "한국어"
        case .en: return "EN"
        }
    }

    static var systemDefault: AppLanguage {
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.hasPrefix("ko") ? .ko : .en
    }
}

/// Lightweight zero-dependency localization helper for SwiftPM macOS apps.
/// Automatically follows macOS system language (`ko` -> Korean, otherwise English)
/// and supports live in-app switching via UserDefaults.
enum L10n {
    private static let defaultsKey = "com.macfaceunlock.language"

    static var current: AppLanguage {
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

    static var isKorean: Bool { current == .ko }

    static func t(_ ko: String, _ en: String) -> String {
        current == .ko ? ko : en
    }
}
