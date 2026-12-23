import Foundation

enum AppLanguage: String, Codable, CaseIterable, Identifiable {
    case system = "system"
    case en = "en"
    case es = "es"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return L10n.isSpanish ? "Automático (macOS)" : "Auto (macOS)"
        case .en: return "English"
        case .es: return "Español"
        }
    }

    var shortCode: String {
        switch self {
        case .system: return L10n.isSpanish ? "ES" : "EN"
        case .en: return "EN"
        case .es: return "ES"
        }
    }
}

enum L10n {
    private static var currentPreference: AppLanguage = .system

    static func setLanguage(_ language: AppLanguage) {
        currentPreference = language
    }

    static var preference: AppLanguage { currentPreference }

    static var isSpanish: Bool {
        switch currentPreference {
        case .es: return true
        case .en: return false
        case .system:
            #if ORDIVO_TESTS
            return true
            #else
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("es") == true
            #endif
        }
    }

    static var locale: Locale {
        isSpanish ? Locale(identifier: "es_CO") : Locale(identifier: "en_US")
    }

    static func t(_ en: String, _ es: String) -> String {
        isSpanish ? es : en
    }
}
