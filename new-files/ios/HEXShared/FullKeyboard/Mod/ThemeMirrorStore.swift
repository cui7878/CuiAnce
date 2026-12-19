import Foundation

// hex-mod route2 M-T: 主题镜像存储（扩展侧 Library/ThemeMirror.json）。
// 全能签下 suite 读不到主 App 的主题选择，键盘在自有存储里镜像一份：
// enabled（实验开关镜像）+ themeRaw（主题原始值）。优先级（与 ME 一致）：
// suite 有值时 suite 优先（真 App Group 场景回上游行为），suite 无值时
// 镜像生效。写入只发生在键盘侧设置行与 ME 实验页键盘侧路径。
final class ThemeMirrorStore: @unchecked Sendable {
    // nonisolated + lock: read from settings structs and SwiftUI state inits alike.
    private let lock = NSLock()
    static let shared = ThemeMirrorStore()

    private struct File: Codable {
        var enabled: Bool = false
        var themeRaw: String = KeyboardTheme.automatic.rawValue
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ThemeMirror.json")
    }

    var enabled: Bool { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.enabled }

    var theme: KeyboardTheme {
        lock.lock(); defer { lock.unlock() }; loadIfNeeded()
        return KeyboardTheme(rawValue: file.themeRaw) ?? .automatic
    }

    func setEnabled(_ value: Bool) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.enabled = value; save() }
    func setTheme(_ theme: KeyboardTheme) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.themeRaw = theme.rawValue; save() }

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
