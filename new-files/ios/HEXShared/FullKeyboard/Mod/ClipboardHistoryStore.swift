import Foundation
import UIKit

// hex-mod route2 M6: 剪贴板历史（Quikk 式：历史 30 + 置顶 + 验证码卡）。
// 存储扩展侧 Library/ClipboardHistory.json，不依赖 App Group；
// 读取复用上游 KeyboardClipboardTracker.read（一次读、链接兜底），
// 仅完全访问时收集（无完全访问键盘读不到剪贴板）。

@MainActor
final class ClipboardHistoryStore {
    static let shared = ClipboardHistoryStore()

    struct Entry: Codable, Identifiable {
        var id: UUID
        var text: String
        var at: Date
        var pinned: Bool

        init(id: UUID = UUID(), text: String, at: Date = Date(), pinned: Bool = false) {
            self.id = id
            self.text = text
            self.at = at
            self.pinned = pinned
        }

        enum CodingKeys: String, CodingKey { case id, text, at, pinned }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            text = try container.decode(String.self, forKey: .text)
            at = try container.decode(Date.self, forKey: .at)
            pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        }
    }

    private struct File: Codable {
        var entries: [Entry] = []
        var lastChangeCount: Int = -1
    }

    private var file = File()
    private var loaded = false
    private let fileName = "ClipboardHistory.json"
    static let historyLimit = 30
    static let entryCharLimit = 10000

    var pinnedEntries: [Entry] {
        loadIfNeeded()
        return file.entries.filter(\.pinned).sorted { $0.at > $1.at }
    }

    var historyEntries: [Entry] {
        loadIfNeeded()
        return file.entries.filter { !$0.pinned }.sorted { $0.at > $1.at }
    }

    var isEmpty: Bool {
        loadIfNeeded()
        return file.entries.isEmpty
    }

    /// 键盘出现时收集：changeCount 变化才读（避免每次出现都触发 Allow Paste）。
    func collectIfNeeded(hasFullAccess: Bool) {
        guard ModSwitch.clipboard, hasFullAccess else { return }
        loadIfNeeded()
        let change = UIPasteboard.general.changeCount
        guard change != file.lastChangeCount else { return }
        file.lastChangeCount = change
        if let text = KeyboardClipboardTracker.read(), !text.isEmpty {
            add(text: text, pinned: false)
        }
        save()
    }

    /// 「+」保存当前剪贴板为置顶。
    @discardableResult
    func addPinnedFromPasteboard(hasFullAccess: Bool) -> Bool {
        guard ModSwitch.clipboard, hasFullAccess,
              let text = KeyboardClipboardTracker.read(), !text.isEmpty else { return false }
        loadIfNeeded()
        file.lastChangeCount = UIPasteboard.general.changeCount
        add(text: text, pinned: true)
        save()
        return true
    }

    func setPinned(_ pinned: Bool, id: UUID) {
        loadIfNeeded()
        guard let index = file.entries.firstIndex(where: { $0.id == id }) else { return }
        file.entries[index].pinned = pinned
        trimHistory()
        save()
    }

    func delete(id: UUID) {
        loadIfNeeded()
        file.entries.removeAll { $0.id == id }
        save()
    }

    /// 清空只清历史，置顶保留。
    func clearHistoryOnly() {
        loadIfNeeded()
        file.entries.removeAll { !$0.pinned }
        save()
    }

    /// 最新验证码（关键词后 4–8 位含数字码；整段即码兜底）。
    var latestCode: String? {
        loadIfNeeded()
        for entry in file.entries.sorted(by: { $0.at > $1.at }) {
            if let code = Self.extractCode(from: entry.text) { return code }
        }
        return nil
    }

    static func extractCode(from text: String) -> String? {
        let keywords = ["验证码", "校验码", "动态码", "code", "otp", "verification"]
        let lowered = text.lowercased()
        for keyword in keywords {
            guard let range = lowered.range(of: keyword) else { continue }
            let rest = text[range.upperBound...]
            if let code = firstCode(in: rest) { return code }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if (4...8).contains(trimmed.count),
           trimmed.allSatisfy({ $0.isLetter || $0.isNumber }),
           trimmed.contains(where: { $0.isNumber }) {
            return trimmed
        }
        return nil
    }

    private static func firstCode(in text: Substring) -> String? {
        var current = ""
        for ch in text {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else {
                if (4...8).contains(current.count), current.contains(where: { $0.isNumber }) {
                    return current
                }
                current = ""
            }
        }
        if (4...8).contains(current.count), current.contains(where: { $0.isNumber }) {
            return current
        }
        return nil
    }

    private func add(text: String, pinned: Bool) {
        let capped = String(text.prefix(Self.entryCharLimit))
        if let index = file.entries.firstIndex(where: { $0.text == capped }) {
            file.entries[index].at = Date()
            if pinned { file.entries[index].pinned = true }
        } else {
            file.entries.append(Entry(text: capped, pinned: pinned))
        }
        trimHistory()
    }

    private func trimHistory() {
        let history = file.entries.filter { !$0.pinned }.sorted { $0.at > $1.at }
        guard history.count > Self.historyLimit else { return }
        let dropIDs = Set(history.dropFirst(Self.historyLimit).map(\.id))
        file.entries.removeAll { dropIDs.contains($0.id) }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--mod-clipboard-reset") {
            file = File()
            save()
            return
        }
        if let data = ModFileStore.read(fileName),
           let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = decoded
        }
        if args.contains("--mod-clipboard-seed"), file.entries.isEmpty {
            file.entries = [
                Entry(text: "您的验证码是 482913，请勿泄露给他人", at: Date()),
                Entry(text: "hello clipboard", at: Date().addingTimeInterval(-60)),
                Entry(text: "置顶示例文本", at: Date().addingTimeInterval(-120), pinned: true),
            ]
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(file) {
            ModFileStore.write(data, to: fileName)
        }
    }
}
