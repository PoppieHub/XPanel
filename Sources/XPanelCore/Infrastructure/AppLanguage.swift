import Foundation

/// Язык интерфейса, выбранный в настройках XPanel. Записывается в AppleLanguages приложения —
/// тот же механизм, что «Системные настройки → Язык и регион → Приложения»; применяется при следующем запуске.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, ru
    var id: String { rawValue }

    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    static var selected: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: "uiLanguage") ?? "") ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: "uiLanguage")
            if newValue == .system {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }

    /// Выбор на момент запуска: если он отличается от текущего, нужен перезапуск
    static let atLaunch = selected
}
