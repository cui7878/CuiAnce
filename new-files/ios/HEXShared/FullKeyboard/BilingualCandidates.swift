import Foundation
import Translation

// hex-mod: 双语候选。中文组字时候选词下显示目标语言译文（第二层），
// 点译文直接把译文上屏，边打字边学外语。
// 开关与目标语言：键盘侧存扩展自己的容器（Library/BilingualCandidates.json，
// 全能签环境实际生效）；扩展侧无文件时回退 App Group 的 FullKeyboardSettings
// （主 App「实验」页同名开关，正规签名时可用）。
// 翻译走 iOS 原生 Translation 框架端侧语言包，结果按「语言|词」缓存落盘。
@MainActor
final class BilingualSettingsStore {
    static let shared = BilingualSettingsStore()

    struct LanguageOption: Identifiable, Sendable {
        let code: String
        let name: String
        var id: String { code }
    }

    nonisolated static let languages: [LanguageOption] = [
        LanguageOption(code: "en", name: "English"),
        LanguageOption(code: "ja", name: "日本語"),
        LanguageOption(code: "ko", name: "한국어"),
        LanguageOption(code: "fr", name: "Français"),
        LanguageOption(code: "de", name: "Deutsch"),
        LanguageOption(code: "es", name: "Español"),
    ]

    private struct File: Codable {
        var enabled: Bool = false
        var targetLanguage: String = "en"
        var packNoticeDismissed: Bool = false
        var cache: [String: String] = [:]
        var cacheOrder: [String] = []
    }

    private var file = File()
    private var loaded = false
    private var fileExisted = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("BilingualCandidates.json")
    }

    var enabled: Bool {
        loadIfNeeded()
        if fileExisted { return file.enabled }
        return FullKeyboardSettings().bilingualCandidates
    }

    var targetLanguage: String {
        loadIfNeeded()
        if fileExisted { return file.targetLanguage }
        return FullKeyboardSettings().bilingualTargetLanguage
    }

    var packNoticeDismissed: Bool {
        loadIfNeeded()
        return file.packNoticeDismissed
    }

    func setEnabled(_ enabled: Bool) {
        loadIfNeeded()
        file.enabled = enabled
        fileExisted = true
        save()
    }

    func setTargetLanguage(_ code: String) {
        loadIfNeeded()
        file.targetLanguage = code
        fileExisted = true
        save()
    }

    func dismissPackNotice() {
        loadIfNeeded()
        file.packNoticeDismissed = true
        fileExisted = true
        save()
    }

    func cached(_ word: String, language: String) -> String? {
        loadIfNeeded()
        return file.cache["\(language)|\(word)"]
    }

    func store(_ translations: [String: String], language: String) {
        loadIfNeeded()
        for (word, text) in translations {
            let key = "\(language)|\(word)"
            if file.cache[key] == nil { file.cacheOrder.append(key) }
            file.cache[key] = text
        }
        while file.cacheOrder.count > 2000 {
            let old = file.cacheOrder.removeFirst()
            file.cache.removeValue(forKey: old)
        }
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = decoded
        fileExisted = true
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

@MainActor
final class BilingualTranslator {
    enum Outcome {
        case translated([String: String])
        case packMissing
        case unavailable
    }

    /// 批量翻译候选词（中文→目标语言）。先查缓存，缺的走端侧语言包。
    func translate(words: [String], targetLanguage: String) async -> Outcome {
        let store = BilingualSettingsStore.shared
        var result: [String: String] = [:]
        var missing: [String] = []
        for word in words {
            if let hit = store.cached(word, language: targetLanguage) {
                result[word] = hit
            } else {
                missing.append(word)
            }
        }
        guard !missing.isEmpty else { return .translated(result) }
        let source = Locale.Language(identifier: "zh-Hans")
        let target = Locale.Language(identifier: targetLanguage)
        let status = await LanguageAvailability().status(from: source, to: target)
        switch status {
        case .installed:
            break
        case .supported:
            return .packMissing
        default:
            return .unavailable
        }
        // hex-mod: TranslationSession(installedSource:) 需 iOS 26+。
        guard #available(iOS 26.0, *) else { return .unavailable }
        do {
            let session = TranslationSession(installedSource: source, target: target)
            let requests = missing.map { TranslationSession.Request(sourceText: $0) }
            var fresh: [String: String] = [:]
            for try await response in try await session.translate(batch: requests) {
                let word = response.sourceText
                let text = response.targetText.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                fresh[word] = text
                result[word] = text
            }
            if !fresh.isEmpty { store.store(fresh, language: targetLanguage) }
            return .translated(result)
        } catch {
            return .unavailable
        }
    }
}
