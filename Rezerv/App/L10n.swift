import Foundation

/// Язык интерфейса. Переключается в настройках без перезапуска.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, ru, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return tr("Как в системе", "System")
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
}

enum Lang {
    static let key = "language"

    /// true — английский интерфейс. Читается из любого потока, меняется только из AppModel.
    static var isEnglish: Bool = resolve()

    static var choice: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    static func resolve() -> Bool {
        switch choice {
        case .ru: return false
        case .en: return true
        case .system: return !(Locale.preferredLanguages.first ?? "ru").lowercased().hasPrefix("ru")
        }
    }
}

/// Строка интерфейса на двух языках: сначала русский, потом английский.
@inline(__always) func tr(_ ru: String, _ en: String) -> String { Lang.isEnglish ? en : ru }
