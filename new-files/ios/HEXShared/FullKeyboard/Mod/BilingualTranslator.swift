import Foundation
import Translation

// hex-mod route2 M4: 双行译文引擎（缓存 + 词典 + Apple Translation 端侧语言包）。
// 修 R3：status 缓存带 TTL（packMissing 类 60s 重查），会话每次新建、抛错重试一次
// （照 DictationTranslation 的 attempt 模式，会话服务消失后不可复用）。
// 修 R5：Outcome.partial 诚实返回已译部分 + 缺失数，不再整体 packMissing。
// 修 R8：语言包已安装时框架优先（词典只作即时占位，异步结果覆盖词典义）。
// 修 R4：packMissing 后 5s 定时重试（下载语言包后可恢复），不忙循环。

@MainActor
final class BilingualTranslator {
    static let shared = BilingualTranslator()

    enum Outcome {
        case translated([String: String])
        case partial([String: String], missing: Int)
        case packMissing([String: String])
        case unsupported
        case unavailable
    }

    private struct StatusEntry {
        var status: LanguageAvailability.Status
        var at: Date
    }

    private var statusCache: [String: StatusEntry] = [:]
    private let statusTTL: TimeInterval = 60

    /// fixture 注入离线标志（门确定性断言词典模式）：--mod-translate-offline。
    static var forcesOffline: Bool {
        ProcessInfo.processInfo.arguments.contains("--mod-translate-offline")
    }

    /// 同步即时层：缓存 + 词典（英文目标），停顿前先出译文。
    func immediateHits(words: [String], target: String) -> [String: String] {
        var hits: [String: String] = [:]
        for word in words {
            if let cached = BilingualStore.shared.cached(word, target: target) {
                hits[word] = cached
            } else if let dict = BilingualDictionary.lookup(word, targetLanguage: target) {
                hits[word] = dict
            }
        }
        return hits
    }

    func invalidateStatus() {
        statusCache.removeAll()
    }

    func translate(words: [String], target: String) async -> Outcome {
        let immediate = immediateHits(words: words, target: target)
        let missing = words.filter { immediate[$0] == nil }
        guard !missing.isEmpty else { return .translated(immediate) }
        guard #available(iOS 26.0, *), !Self.forcesOffline else {
            return missing.count == words.count && immediate.isEmpty
                ? .packMissing(immediate)
                : .partial(immediate, missing: missing.count)
        }
        let source = Locale.Language(identifier: "zh-Hans")
        let targetLanguage = Locale.Language(identifier: target)
        switch await status(from: source, to: targetLanguage) {
        case .unsupported:
            // 126: 与 SentenceTranslator 同规——已提供语言对在真机受
            // 框架支持，.unsupported 只表示本环境翻译服务不可用
            // （模拟器 zh→ja 实测），诚实读作语言包未下载而非不支持。
            if SentenceTranslator.pairs.contains(where: { $0.code == target }) {
                return immediate.isEmpty ? .packMissing(immediate) : .partial(immediate, missing: missing.count)
            }
            return .unsupported
        case .supported:
            return immediate.isEmpty ? .packMissing(immediate) : .partial(immediate, missing: missing.count)
        case .installed:
            break
        @unknown default:
            return .unavailable
        }
        // 框架优先：全部词送译（词典义只作占位，框架结果覆盖，修 R8）。
        if let framework = await frameworkTranslate(words: words, source: source, target: targetLanguage),
           !framework.isEmpty {
            BilingualStore.shared.store(framework, target: target)
            var merged = immediate
            for (word, text) in framework { merged[word] = text }
            let stillMissing = words.filter { merged[$0] == nil }
            return stillMissing.isEmpty
                ? .translated(merged)
                : .partial(merged, missing: stillMissing.count)
        }
        invalidateStatus()
        return immediate.isEmpty ? .packMissing(immediate) : .partial(immediate, missing: missing.count)
    }

    @available(iOS 26.0, *)
    private func status(from source: Locale.Language, to target: Locale.Language) async -> LanguageAvailability.Status {
        let key = "\(source.minimalIdentifier)|\(target.minimalIdentifier)"
        if let entry = statusCache[key] {
            if entry.status == .installed { return entry.status }
            if Date().timeIntervalSince(entry.at) < statusTTL { return entry.status }
        }
        let status = await LanguageAvailability().status(from: source, to: target)
        statusCache[key] = StatusEntry(status: status, at: Date())
        return status
    }

    /// 新会话批量逐词翻译；抛错换新会话重试一次（R3）。
    @available(iOS 26.0, *)
    private func frameworkTranslate(words: [String], source: Locale.Language, target: Locale.Language) async -> [String: String]? {
        for _ in 0..<2 {
            do {
                let session = TranslationSession(installedSource: source, target: target)
                var result: [String: String] = [:]
                for word in words {
                    let response = try await session.translate(word)
                    let text = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { result[word] = text }
                }
                return result
            } catch {
                continue
            }
        }
        return nil
    }
}

// MARK: - 协调器（调度/去重/防抖/重试，FullKeyboardView 只留一行钩子）

@MainActor
final class BilingualCoordinator {
    /// 译文更新回调（词 -> 译文全表）。
    var onTranslations: (([String: String]) -> Void)?
    /// 包状态提示回调（nil = 无提示）。
    var onNotice: ((String?) -> Void)?
    /// packMissing 定时重试回调（视图 refreshStrip 后协调器重走调度）。
    var onRetryRequested: (() -> Void)?

    private(set) var translations: [String: String] = [:]
    private var wordsKey = ""
    private var debounceWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var noticeDismissed = false
    /// 最近一次提示文案（组字结束时保留：条带组字态不显示提示，
    /// 组字结束后提示须仍可见可关，本会话关闭后才清）。
    private var lastNoticeText: String?

    /// 取词窗口：前 30 个转换候选（修 R6 前 12），翻页后新词增量补译。
    static let windowSize = 30

    static func translatableWords(from candidates: PinyinCandidates?) -> [String] {
        guard let candidates else { return [] }
        var words: [String] = []
        let limit = min(candidates.itemCount, windowSize + 1)
        for position in 0..<limit {
            let item = candidates.item(at: position)
            if case .raw = item.action { continue }
            if containsCJK(item.text) { words.append(item.text) }
        }
        return words
    }

    /// CJK 判定扩到扩展 A 区与 B 区（修 R6 的 U+4E00–9FFF 窄范围）。
    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x20000...0x2A6DF).contains(scalar.value)
        }
    }

    func update(candidates: PinyinCandidates?) {
        guard ModSwitch.bilingual, BilingualStore.shared.enabled else {
            clear()
            return
        }
        let words = Self.translatableWords(from: candidates)
        guard !words.isEmpty else {
            clearTranslations()
            return
        }
        let target = BilingualStore.shared.targetLanguage
        let key = "\(candidates?.revision ?? 0)|\(target)|\(words.joined(separator: ","))"
        guard key != wordsKey else { return }
        wordsKey = key
        generation &+= 1
        let gen = generation
        // 即时层同步出译文（缓存+词典），异步层 250ms 防抖后框架补译。
        let immediate = BilingualTranslator.shared.immediateHits(words: words, target: target)
        translations = immediate
        onTranslations?(translations)
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == gen else { return }
                let outcome = await BilingualTranslator.shared.translate(words: words, target: target)
                guard self.generation == gen else { return }
                self.apply(outcome)
            }
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func apply(_ outcome: BilingualTranslator.Outcome) {
        switch outcome {
        case .translated(let map):
            translations = map
            retryWork?.cancel()
            lastNoticeText = nil
            onNotice?(nil)
        case .partial(let map, let missing):
            translations = map
            // R4 修：5s 后定时重试一次（下载语言包后可恢复）；不立即清键，
            // 避免提示触发的 refresh 与调度互相驱动成忙循环。
            scheduleRetry()
            lastNoticeText = noticeDismissed ? nil : "部分译文 · 下载语言包看全部（缺 \(missing) 词）"
            onNotice?(lastNoticeText)
        case .packMissing(let map):
            translations = map
            scheduleRetry()
            lastNoticeText = noticeDismissed ? nil : "未下载语言包 · 词典译文有限"
            onNotice?(lastNoticeText)
        case .unsupported:
            lastNoticeText = noticeDismissed ? nil : "此语言对不支持离线翻译"
            onNotice?(lastNoticeText)
        case .unavailable:
            scheduleRetry()
            lastNoticeText = nil
            onNotice?(nil)
        }
        onTranslations?(translations)
    }

    private func scheduleRetry() {
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            wordsKey = ""
            onRetryRequested?()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    func dismissNotice() {
        noticeDismissed = true
        lastNoticeText = nil
        onNotice?(nil)
    }

    /// 键盘重新出现：清状态缓存与提示关闭标记，主动重试（R3/R4/R10）。
    func keyboardDidAppear() {
        noticeDismissed = false
        lastNoticeText = nil
        BilingualTranslator.shared.invalidateStatus()
        wordsKey = ""
    }

    /// 组字结束（无候选词）：只清译文，提示保留待用户关闭
    /// （条带组字态不显示提示，组字结束即清提示会使 ✕ 永不可达）。
    func clearTranslations() {
        debounceWork?.cancel()
        generation &+= 1
        wordsKey = ""
        if !translations.isEmpty {
            translations = [:]
            onTranslations?(translations)
        }
        onNotice?(lastNoticeText)
    }

    func clear() {
        debounceWork?.cancel()
        retryWork?.cancel()
        generation &+= 1
        wordsKey = ""
        lastNoticeText = nil
        if !translations.isEmpty {
            translations = [:]
            onTranslations?(translations)
        }
        onNotice?(nil)
    }
}

// MARK: - FullKeyboardView 装配（新文件扩展，原版文件只留一行钩子）

@MainActor
extension FullKeyboardView {
    func modSetUpBilingual() {
        bilingualCoordinator.onTranslations = { [weak self] map in
            guard let self else { return }
            stripView.candidateTranslations = map
            engine.pinyinCandidateTranslations = map
        }
        bilingualCoordinator.onNotice = { [weak self] text in
            guard let self else { return }
            if bilingualNoticeText != text {
                bilingualNoticeText = text
                refreshStrip()
            }
        }
        bilingualCoordinator.onRetryRequested = { [weak self] in
            self?.refreshStrip()
        }
        stripView.onTranslationTap = { [weak self] action, revision, text in
            guard let self else { return }
            if engine.commitPinyinTranslation(text, action: action, revision: revision) {
                plane.swipe?.pinyinWork.cancel()
                keyFeedback()
            }
        }
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "bilingual", title: "双语候选") {
            [
                .moduleToggle(.bilingual),
                .action(
                    id: "bilingual-language", title: "译文语言",
                    detail: "当前：\(Self.modLanguageName(BilingualStore.shared.targetLanguage))",
                    buttonTitle: "切换"
                ) {
                    let order = ["en", "ja", "ko", "fr", "de", "es"]
                    let current = BilingualStore.shared.targetLanguage
                    let next = order[((order.firstIndex(of: current) ?? 0) + 1) % order.count]
                    BilingualStore.shared.setTargetLanguage(next)
                },
                .info(title: "离线说明", detail: "语言包下载后整句离线翻译；未下载时词典译文（部分词未译会标注）"),
            ]
        })
    }

    static func modLanguageName(_ code: String) -> String {
        switch code {
        case "en": return "English"
        case "ja": return "日本語"
        case "ko": return "한국어"
        case "fr": return "Français"
        case "de": return "Deutsch"
        case "es": return "Español"
        default: return code
        }
    }

    var bilingualNotice: KeyboardStripNotice? {
        guard ModSwitch.bilingual, let bilingualNoticeText else { return nil }
        return KeyboardStripNotice(
            title: "离线翻译", detail: bilingualNoticeText,
            button: "去下载", dismissible: true
        )
    }
}
