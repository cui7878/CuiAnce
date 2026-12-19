import Foundation

// hex-mod route2 ME: 实验镜像存储（当前进程容器 Library/ExperimentMirror.json）。
// 键与上游 suite 键 1:1（experiments.* / settings.keyboardTheme /
// adaptiveTouch.* / typingJournal.* / keyboard.learnedWords*），值类型
// 覆盖 Bool/String/Double/Int/[String]/Data（Data 以 base64 存）。
// 只有键盘进程在严格模式（App Group 不可用）下读写它；主 App 永不读
// 本文件（ExperimentStore 按进程角色分流，SUS-13 优先级层修复）。
final class ExperimentMirrorStore: @unchecked Sendable {
    static let shared = ExperimentMirrorStore()

    enum Value: Codable, Equatable {
        case bool(Bool)
        case string(String)
        case double(Double)
        case int(Int)
        case strings([String])
        case data(Data)
    }

    private let lock = NSLock()
    private var values: [String: Value] = [:]
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ExperimentMirror.json")
    }

    func value(forKey key: String) -> Value? {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return values[key]
    }

    func set(_ value: Value?, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        values[key] = value
        save()
    }

    func remove(forKey key: String) { set(nil, forKey: key) }

    func removeKeys(withPrefix prefix: String) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        values = values.filter { !$0.key.hasPrefix(prefix) }
        save()
    }

    var allKeys: [String] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return Array(values.keys)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Value].self, from: data) else { return }
        values = decoded
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
