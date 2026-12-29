import Foundation

/// App language. `current` is kept up to date by the settings.
enum Language: String, Codable, CaseIterable {
    case system, pt, en
    static var current = Language.system

    static var isPortuguese: Bool {
        switch current {
        case .pt: true
        case .en: false
        case .system: Locale.preferredLanguages.first?.hasPrefix("pt") ?? false
        }
    }
}

extension Language {
    /// For dates and times: the Mac's own format, unless the user chose another language.
    static var locale: Locale {
        let mac = Locale.preferredLanguages.first?.hasPrefix("pt") ?? false
        return isPortuguese == mac ? .current : Locale(identifier: isPortuguese ? "pt_PT" : "en_US")
    }
}

/// Text in both languages, side by side where it is used.
func L(_ pt: String, _ en: String) -> String { Language.isPortuguese ? pt : en }
