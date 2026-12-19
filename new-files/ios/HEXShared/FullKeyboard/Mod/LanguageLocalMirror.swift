import Foundation

// hex-mod route2 ME D1: 语言选择本地镜像（扩展侧 Library/LanguageMirror.json）。
// 严格模式下键盘读不到主 App 的语言选择；键盘自己的语言切换（空格长按/
// 快捷切换）写镜像并在重启后恢复。只镜像键盘可写的三件套 + 听写语言与
// 最近列表；supported 列表由主 App 向 Speech 查询后写入 suite，键盘侧
// 无从镜像（严格模式下快捷切换退化为系统偏好语言，见审计黄项）。
final class LanguageLocalMirror: @unchecked Sendable {
    static let shared = LanguageLocalMirror()

    private struct File: Codable {
        var keyboardLanguages: [String]?
        var keyboardLayout: String?
        var letterLayouts: [String: String]?
        var currentKeyboardLanguage: String?
        var dictationLanguage: String?
        var recentDictationLanguages: [String]?
    }

    private let lock = NSLock()
    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LanguageMirror.json")
    }

    /// 镜像是否参与：仅键盘进程 + 严格模式 + ME 开关开。
    private var active: Bool {
        ExperimentStore.isStrictMode && ExperimentStore.isExtensionProcess
    }

    func keyboardLanguages() -> [String]? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.keyboardLanguages
    }

    func keyboardLayout() -> String? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.keyboardLayout
    }

    func setKeyboardLanguages(_ languages: [String], layout: String?) {
        guard active else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.keyboardLanguages = languages
        file.keyboardLayout = layout
        save()
    }

    func letterLayouts() -> [String: String]? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.letterLayouts
    }

    func setLetterLayouts(_ layouts: [String: String]) {
        guard active else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.letterLayouts = layouts
        save()
    }

    func currentKeyboardLanguage() -> String? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.currentKeyboardLanguage
    }

    func setCurrentKeyboardLanguage(_ language: String?) {
        guard active else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.currentKeyboardLanguage = language
        save()
    }

    func dictationLanguage() -> String? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.dictationLanguage
    }

    func setDictationLanguage(_ language: String?) {
        guard active else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.dictationLanguage = language
        save()
    }

    func recentDictationLanguages() -> [String]? {
        guard active else { return nil }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.recentDictationLanguages
    }

    func setRecentDictationLanguages(_ languages: [String]) {
        guard active else { return }
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.recentDictationLanguages = languages
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = decoded
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
