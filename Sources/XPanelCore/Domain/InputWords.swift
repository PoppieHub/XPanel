import Foundation

/// Слова, которые человек вводит сам («2 мес», «без лимита», «1 тб») или которые печатает ssh/PAM.
/// Это не тексты интерфейса: оба языка понимаются при любом языке интерфейса, поэтому они здесь, а не в каталоге.
enum InputWords {
    static let unlimited = ["без", "беск", "бессроч", "∞", "unlim", "no limit", "no expiry", "never", "forever"]
    static let terabytes = ["тб", "tb"]
    static let years = ["год", "лет", "year", "yr"]
    static let months = ["мес", "month"]
    static let weeks = ["нед", "week"]
    /// Запрос пароля от ssh: на английском или в русской локали PAM
    static let passwordPrompt = ["password", "пароль"]
}
