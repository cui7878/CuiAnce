import Foundation
import UIKit

// hex-mod: 剪贴板历史。只存键盘扩展自己的容器（Library/ClipboardHistory.json），
// 不依赖 App Group——全能签企业签名下共享容器不可用，扩展容器仍然可用。
// 采集时机：键盘出现时与打开历史面板时；仅当 UIPasteboard.changeCount 变化才读，
// 把 iOS「允许粘贴」弹窗压到每份新复制最多一次（系统设置里把「从其他 App 粘贴」
// 改为「允许」后不再弹窗）。读取需要完全访问，无完全访问时静默跳过。
@MainActor
final class ClipboardHistoryStore {
    static let shared = ClipboardHistoryStore()
    static let maxEntries = 30
    static let maxEntryCharacters = 10_000

    struct Entry: Codable, Equatable {
        var text: String
        var at: TimeInterval
    }

    private struct File: Codable {
        var entries: [Entry] = []
        var lastChangeCount: Int = -1
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ClipboardHistory.json")
    }

    var entries: [Entry] {
        loadIfNeeded()
        return file.entries
    }

    /// 键盘出现/打开面板时调用：剪贴板有新内容才读一次并入历史（去重、置顶、上限 30）。
    func collect(hasFullAccess: Bool, pasteboard: UIPasteboard = .general) {
        guard hasFullAccess else { return }
        loadIfNeeded()
        guard pasteboard.changeCount != file.lastChangeCount else { return }
        file.lastChangeCount = pasteboard.changeCount
        guard let text = KeyboardClipboardTracker.read(pasteboard) else {
            save()
            return
        }
        add(text)
    }

    func add(_ raw: String) {
        loadIfNeeded()
        let text = String(raw.prefix(Self.maxEntryCharacters))
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        file.entries.removeAll { $0.text == text }
        file.entries.insert(Entry(text: text, at: Date().timeIntervalSince1970), at: 0)
        if file.entries.count > Self.maxEntries {
            file.entries.removeLast(file.entries.count - Self.maxEntries)
        }
        save()
    }

    func remove(_ entry: Entry) {
        loadIfNeeded()
        file.entries.removeAll { $0 == entry }
        save()
    }

    func clear() {
        loadIfNeeded()
        file.entries = []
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
