import Foundation
import NaturalLanguage
import Translation

// hex-mod route2 M5: 整句离线翻译（微信面板式）。
// 语言包已安装走 Apple Translation 整句；未安装时中→英走内置词典拼译
// （未命中词成组保留并计数，诚实标注），英→中走反向词典；其他语言对
// 无包时返回 notDownloaded 由面板提示下载。

@MainActor
final class SentenceTranslator {
    static let shared = SentenceTranslator()

    enum Direction {
        case fromChinese
        case toChinese
    }

    enum PackState {
        case installed
        case notDownloaded
        case unsupported
        case dictionaryOnly
    }

    struct Result {
        var text: String
        var state: PackState
        var untranslated: Int
        var direction: Direction
    }

    static let pairs: [(code: String, name: String)] = [
        ("en", "English"), ("ja", "日本語"), ("ko", "한국어"),
        ("fr", "Français"), ("de", "Deutsch"), ("es", "Español"),
    ]

    static func detectDirection(_ text: String) -> Direction {
        BilingualCoordinator.containsCJK(text) ? .fromChinese : .toChinese
    }

    func translate(text: String, target: String, forcedDirection: Direction? = nil) async -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let direction = forcedDirection ?? Self.detectDirection(trimmed)
        guard !trimmed.isEmpty else {
            return Result(text: "", state: .dictionaryOnly, untranslated: 0, direction: direction)
        }
        let cacheKey = "\(target)|\(direction == .fromChinese ? "zh>" : ">zh")|\(trimmed)"
        if let cached = BilingualStore.shared.cachedSentence(cacheKey) {
            return Result(text: cached, state: .installed, untranslated: 0, direction: direction)
        }
        if #available(iOS 26.0, *), !BilingualTranslator.forcesOffline {
            let source = direction == .fromChinese
                ? Locale.Language(identifier: "zh-Hans") : Locale.Language(identifier: target)
            let dest = direction == .fromChinese
                ? Locale.Language(identifier: target) : Locale.Language(identifier: "zh-Hans")
            switch await LanguageAvailability().status(from: source, to: dest) {
            case .installed:
                if let translated = await frameworkTranslate(trimmed, source: source, target: dest) {
                    BilingualStore.shared.storeSentence(cacheKey, translated)
                    return Result(text: translated, state: .installed, untranslated: 0, direction: direction)
                }
                return dictionaryResult(trimmed, target: target, direction: direction, state: .notDownloaded)
            case .supported:
                return dictionaryResult(trimmed, target: target, direction: direction, state: .notDownloaded)
            case .unsupported:
                // Offered pairs are framework-supported on device; an
                // .unsupported answer here means the translation service
                // is unavailable in this environment (simulator), which
                // reads honestly as pack-not-downloaded, not unsupported.
                let offered = Self.pairs.contains { $0.code == target }
                return dictionaryResult(trimmed, target: target, direction: direction, state: offered ? .notDownloaded : .unsupported)
            @unknown default:
                return dictionaryResult(trimmed, target: target, direction: direction, state: .dictionaryOnly)
            }
        }
        return dictionaryResult(trimmed, target: target, direction: direction, state: .dictionaryOnly)
    }

    static func statusText(for result: Result) -> String {
        switch result.state {
        case .installed:
            return "已下载语言包 · 离线整句翻译"
        case .notDownloaded:
            return result.untranslated > 0
                ? "未下载语言包 · 词典译文（\(result.untranslated) 词未译）"
                : "未下载语言包 · 词典译文"
        case .unsupported:
            return "此语言对不支持离线翻译"
        case .dictionaryOnly:
            return result.untranslated > 0
                ? "词典译文（\(result.untranslated) 词未译）"
                : "词典译文"
        }
    }

    // MARK: - 框架整句

    @available(iOS 26.0, *)
    private func frameworkTranslate(_ text: String, source: Locale.Language, target: Locale.Language) async -> String? {
        let sentences = Self.splitSentences(text)
        for _ in 0..<2 {
            do {
                let session = TranslationSession(installedSource: source, target: target)
                var parts: [String] = []
                for sentence in sentences {
                    if sentence.trimmingCharacters(in: .whitespaces).isEmpty {
                        parts.append(sentence)
                        continue
                    }
                    let response = try await session.translate(sentence)
                    parts.append(response.targetText)
                }
                let joined = parts.joined()
                return joined.isEmpty ? nil : joined
            } catch {
                continue
            }
        }
        return nil
    }

    /// 按句末标点切分，标点随句保留。
    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if "。！？.!?；;".contains(ch) {
                sentences.append(current)
                current = ""
            }
        }
        if !current.isEmpty { sentences.append(current) }
        return sentences
    }

    // MARK: - 词典拼译

    private func dictionaryResult(_ text: String, target: String, direction: Direction, state: PackState) -> Result {
        switch direction {
        case .fromChinese:
            guard target == "en" else {
                return Result(text: "", state: state, untranslated: Self.wordCount(text), direction: direction)
            }
            let (translated, missing) = Self.dictionaryZhToEn(text)
            return Result(text: translated, state: state, untranslated: missing, direction: direction)
        case .toChinese:
            guard target == "en" else {
                return Result(text: "", state: state, untranslated: Self.wordCount(text), direction: direction)
            }
            let (translated, missing) = Self.dictionaryEnToZh(text)
            return Result(text: translated, state: state, untranslated: missing, direction: direction)
        }
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private static let punctuationMap: [Character: String] = [
        "，": ",", "。": ".", "！": "!", "？": "?", "；": ";", "：": ":",
        "、": ",", "“": "\"", "”": "\"", "‘": "'", "’": "'",
        "（": "(", "）": ")", "《": "<", "》": ">", "…": "...",
    ]

    /// 中→英：贪心最长匹配；未命中汉字成组保留并计数；标点映射；首字母大写。
    static func dictionaryZhToEn(_ text: String) -> (String, Int) {
        var tokens: [String] = []
        var missing = 0
        var pendingUnmatched = ""
        func flushUnmatched() {
            if !pendingUnmatched.isEmpty {
                tokens.append(pendingUnmatched)
                missing += 1
                pendingUnmatched = ""
            }
        }
        var pos = text.startIndex
        while pos < text.endIndex {
            let ch = text[pos]
            if let mapped = punctuationMap[ch] {
                flushUnmatched()
                tokens.append(mapped)
                pos = text.index(after: pos)
                continue
            }
            if ch.isWhitespace {
                flushUnmatched()
                pos = text.index(after: pos)
                continue
            }
            if let match = BilingualDictionary.longestMatch(in: text, at: pos) {
                flushUnmatched()
                tokens.append(match.translation)
                pos = text.index(pos, offsetBy: match.word.count)
                continue
            }
            pendingUnmatched.append(ch)
            pos = text.index(after: pos)
        }
        flushUnmatched()
        var joined = tokens.joined(separator: " ")
        for punct in [",", ".", "!", "?", ";", ":", ")", ">"] {
            joined = joined.replacingOccurrences(of: " \(punct)", with: punct)
        }
        joined = joined.replacingOccurrences(of: "( ", with: "(")
        // 126: 单词译文不首字母大写（面板上屏须与候选词典义一致，
        // 你好→hello 而非 Hello）；多词整句仍句首大写。
        let wordTokenCount = tokens.filter { $0.first?.isLetter == true }.count
        if wordTokenCount >= 2, let first = joined.first, first.isLetter {
            joined = first.uppercased() + joined.dropFirst()
        }
        return (joined, missing)
    }

    /// 英→中：NLTokenizer 分词 + 三元组到单词反向最长匹配。
    static func dictionaryEnToZh(_ text: String) -> (String, Int) {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var words: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            words.append(String(text[range]))
            return true
        }
        var tokens: [String] = []
        var missing = 0
        var index = 0
        while index < words.count {
            var matched: String?
            var consumed = 0
            for length in stride(from: min(3, words.count - index), through: 1, by: -1) {
                let phrase = words[index..<(index + length)].joined(separator: " ")
                if let zh = BilingualDictionary.reverseLookup(phrase) {
                    matched = zh
                    consumed = length
                    break
                }
            }
            if let matched {
                tokens.append(matched)
                index += consumed
            } else {
                tokens.append(words[index])
                if words[index].contains(where: { $0.isLetter }) { missing += 1 }
                index += 1
            }
        }
        return (tokens.joined(), missing)
    }
}
