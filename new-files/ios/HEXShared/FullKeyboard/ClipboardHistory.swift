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

    // hex-mod v2: 验证码置顶。复制验证码后工具栏显示验证码，点按填入；
    // 点关闭后同一份剪贴板不再重复提示（按 changeCount 记）。
    func currentVerificationCode(pasteboard: UIPasteboard = .general) -> String? {
        guard KeyboardLocalSettings.bool(forKey: KeyboardLocalSettings.Key.verificationCodeChip) ?? true else { return nil }
        collect(hasFullAccess: true, pasteboard: pasteboard)
        let dismissed = KeyboardLocalSettings.string(forKey: KeyboardLocalSettings.Key.dismissedCodeChangeCount)
            .flatMap(Int.init) ?? -1
        guard pasteboard.changeCount != dismissed else { return nil }
        guard let text = entries.first?.text else { return nil }
        return Self.extractVerificationCode(from: text)
    }

    func dismissVerificationCode(pasteboard: UIPasteboard = .general) {
        KeyboardLocalSettings.setString(
            String(pasteboard.changeCount),
            forKey: KeyboardLocalSettings.Key.dismissedCodeChangeCount
        )
    }

    static func extractVerificationCode(from raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // 关键词后的数字码（短信验证码最常见）。
        if let code = firstMatch(
            pattern: "(?:验证码|校验码|动态码|验证代码|code|otp|pin|passcode)[^0-9A-Za-z]{0,12}([0-9]{4,8})",
            in: text
        ) { return code }
        // 关键词后的字母数字混合码（须含数字与字母）。
        if let code = firstMatch(
            pattern: "(?:验证码|校验码|动态码|验证代码|code|otp|pin|passcode)[^0-9A-Za-z]{0,12}([A-Za-z0-9]{4,10})",
            in: text
        ), code.contains(where: \.isNumber), code.contains(where: \.isLetter) { return code }
        // 整段就是码（从短信里只复制了码本身）。
        if text.range(of: "^[0-9]{4,8}$", options: .regularExpression) != nil { return text }
        if text.range(of: "^[A-Za-z0-9]{4,10}$", options: .regularExpression) != nil,
           text.contains(where: \.isNumber), text.contains(where: \.isLetter) { return text }
        // 含验证码关键词的整段短信：取第一个独立数字串兜底。
        let hasKeyword = ["验证码", "校验码", "动态码", "验证代码"].contains { text.contains($0) }
        if hasKeyword, let code = firstMatch(pattern: "(?:^|[^0-9])([0-9]{4,8})(?:[^0-9]|$)", in: text) {
            return code
        }
        return nil
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let codeRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[codeRange])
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
