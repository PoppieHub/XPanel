import AppKit
import UniformTypeIdentifiers

/// Окна сохранения всегда начинаются в «Загрузках»: без явной папки AppKit открывает последнюю
/// использованную во всём приложении, а это часто ~/.ssh после выбора ключа.
@MainActor
enum FilePanels {
    static var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }

    static func save(name: String, types: [UTType] = []) -> URL? {
        let p = NSSavePanel()
        p.directoryURL = downloads
        p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "_")
        if !types.isEmpty { p.allowedContentTypes = types }
        return p.runModal() == .OK ? p.url : nil
    }

    /// Выбор файла (например, ключа SSH): скрытые файлы видны, начинаем в указанной папке
    static func chooseFile(in directory: URL) -> URL? {
        let p = NSOpenPanel()
        p.directoryURL = directory
        p.showsHiddenFiles = true
        p.canChooseFiles = true
        p.canChooseDirectories = false
        return p.runModal() == .OK ? p.url : nil
    }

    static func chooseFolder(prompt: String) -> URL? {
        let p = NSOpenPanel()
        p.directoryURL = downloads
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = prompt
        return p.runModal() == .OK ? p.url : nil
    }
}
