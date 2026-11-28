import Foundation

/// Переводы интерфейса (Resources/Localizable.xcstrings, ключи смысловые: «clients.renew.title»).
/// В приложении — из Bundle.main; тесты подставляют скомпилированный ru.lproj через XPANEL_L10N.
enum L10n {
    nonisolated(unsafe) static var bundle: Bundle = {
        if let p = ProcessInfo.processInfo.environment["XPANEL_L10N"], let b = Bundle(path: p) { return b }
        return .main
    }()

    /// Язык интерфейса: у подставленного ru.lproj — из имени папки, иначе — какой выбрала macOS
    static var language: String {
        let url = bundle.bundleURL
        if url.pathExtension == "lproj" { return url.deletingPathExtension().lastPathComponent }
        return bundle.preferredLocalizations.first ?? "en"
    }

    /// Локаль языка интерфейса (для дат и чисел), а не региона системы
    static var locale: Locale { Locale(identifier: language) }
}

/// Строка для мест вне SwiftUI `Text`: тосты, ошибки, журнал событий.
/// Интерполяция даёт ключ с форматом: L("clients.renewed \(name)") → «clients.renewed %@».
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: L10n.bundle, locale: L10n.locale)
}
