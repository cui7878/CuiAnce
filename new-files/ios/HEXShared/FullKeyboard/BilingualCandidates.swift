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
        // hex-mod v3: 默认开启双行候选。旧逻辑回退主 App 的实验开关，全能签
        // 环境下键盘读不到 App Group，导致真机永远关闭；现在以键盘侧文件为
        // 准，未设置过时默认开，用户可在键盘设置里关闭。
        return true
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

    // hex-mod v4（发热修复）：语言包状态与 TranslationSession 按目标语言缓存复用。
    // 此前每次候选修订都新建会话并查询语言可用性——每键stroke 的会话 churn
    // 是键盘发热的主热源。常用词先查内置词典，词典全覆盖时不碰框架。
    private var statusCache: [String: LanguageAvailability.Status] = [:]
    private var sessions: [String: TranslationSession] = [:]

    /// 词典即时命中（同步）：缓存 + 内置常用词词典。供打字时先显示。
    static func immediateHits(words: [String], targetLanguage: String) -> [String: String] {
        let store = BilingualSettingsStore.shared
        var result: [String: String] = [:]
        for word in words {
            if let hit = store.cached(word, language: targetLanguage) {
                result[word] = hit
            } else if targetLanguage == "en", let hit = Self.commonDictionary[word] {
                result[word] = hit
            }
        }
        return result
    }

    /// 批量翻译候选词（中文→目标语言）。先查缓存与词典，缺的走端侧语言包。
    func translate(words: [String], targetLanguage: String) async -> Outcome {
        let store = BilingualSettingsStore.shared
        var result: [String: String] = [:]
        var missing: [String] = []
        for word in words {
            if let hit = store.cached(word, language: targetLanguage) {
                result[word] = hit
            } else if targetLanguage == "en", let hit = Self.commonDictionary[word] {
                // hex-mod v4: 词典优先——常用词永不触发框架状态查询。
                result[word] = hit
            } else {
                missing.append(word)
            }
        }
        guard !missing.isEmpty else { return .translated(result) }
        let source = Locale.Language(identifier: "zh-Hans")
        let target = Locale.Language(identifier: targetLanguage)
        let status: LanguageAvailability.Status
        if let cached = statusCache[targetLanguage] {
            status = cached
        } else {
            status = await LanguageAvailability().status(from: source, to: target)
            statusCache[targetLanguage] = status
        }
        switch status {
        case .installed:
            break
        case .supported:
            // hex-mod v3: 语言包未下载时用内置常用词词典兜底，第二行不静默消失；
            // 词典未命中的词仍按 packMissing 提示下载语言包。
            return Self.dictionaryFallback(words: missing, into: result, targetLanguage: targetLanguage)
        default:
            return Self.dictionaryFallback(words: missing, into: result, targetLanguage: targetLanguage)
        }
        // hex-mod: TranslationSession(installedSource:) 需 iOS 26+。
        guard #available(iOS 26.0, *) else { return .unavailable }
        do {
            // hex-mod v4: 会话按语言复用，不再每批新建。
            let session: TranslationSession
            if let existing = sessions[targetLanguage] {
                session = existing
            } else {
                session = TranslationSession(installedSource: source, target: target)
                sessions[targetLanguage] = session
            }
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
            return Self.dictionaryFallback(words: missing, into: result, targetLanguage: targetLanguage)
        }
    }

    /// hex-mod v3: 内置常用词中英词典兜底（仅英文目标）。语言包可用时以
    /// 系统翻译为准；兜底结果同样缓存，避免重复查表。
    private static func dictionaryFallback(words: [String], into result: [String: String], targetLanguage: String) -> Outcome {
        var merged = result
        if targetLanguage == "en" {
            for word in words {
                if let hit = Self.commonDictionary[word] { merged[word] = hit }
            }
        }
        if merged.count > result.count {
            BilingualSettingsStore.shared.store(merged, language: targetLanguage)
            return .translated(merged)
        }
        return .packMissing
    }

    private static let commonDictionary: [String: String] = [
        "你好": "hello", "谢谢": "thank you", "请": "please", "对不起": "sorry", "没关系": "it's okay",
        "是": "yes", "不": "no", "好": "good", "好的": "okay", "可以": "can", "需要": "need",
        "我": "I", "你": "you", "他": "he", "她": "she", "我们": "we", "他们": "they", "这": "this", "那": "that",
        "什么": "what", "为什么": "why", "怎么": "how", "哪里": "where", "谁": "who", "多少": "how much",
        "今天": "today", "明天": "tomorrow", "昨天": "yesterday", "现在": "now", "早上": "morning", "晚上": "evening",
        "时间": "time", "朋友": "friend", "家人": "family", "老师": "teacher", "学生": "student", "医生": "doctor",
        "工作": "work", "学校": "school", "公司": "company", "家": "home", "中国": "China", "美国": "America",
        "喜欢": "like", "爱": "love", "想": "want", "知道": "know", "觉得": "think", "希望": "hope",
        "吃": "eat", "喝": "drink", "去": "go", "来": "come", "看": "look", "听": "listen", "说": "say", "买": "buy",
        "水": "water", "茶": "tea", "咖啡": "coffee", "饭": "rice", "面": "noodles", "水果": "fruit", "苹果": "apple",
        "手机": "phone", "电脑": "computer", "车": "car", "钱": "money", "书": "book", "电影": "movie", "音乐": "music",
        "大": "big", "小": "small", "新": "new", "旧": "old", "快": "fast", "慢": "slow", "高兴": "happy", "难过": "sad",
        "漂亮": "beautiful", "便宜": "cheap", "贵": "expensive", "多": "many", "少": "few", "忙": "busy", "累": "tired",
        "天气": "weather", "下雨": "rain", "太阳": "sun", "冷": "cold", "热": "hot",
        "早安": "good morning", "晚安": "good night", "再见": "goodbye", "欢迎": "welcome", "恭喜": "congratulations",
        "生日": "birthday", "快乐": "happy", "健康": "healthy", "成功": "success", "努力": "hard work",
        "问题": "question", "回答": "answer", "意思": "meaning", "名字": "name", "地址": "address", "电话": "telephone",
        "明天见": "see you tomorrow", "没问题": "no problem", "等一下": "wait a moment", "马上": "right away",
        "已经": "already", "还": "still", "也": "also", "都": "all", "很": "very", "非常": "very", "真": "really",
        "学习": "study", "中文": "Chinese", "英文": "English", "汉语": "Chinese language", "拼音": "pinyin",
        "键盘": "keyboard", "输入": "input", "翻译": "translate", "候选": "candidate", "设置": "settings",
        "打开": "open", "关闭": "close", "开始": "start", "结束": "end", "完成": "done", "发送": "send",
        "图片": "picture", "视频": "video", "文件": "file", "消息": "message", "邮件": "email",
        "价格": "price", "产品": "product", "订单": "order", "客户": "customer", "工厂": "factory",
        "质量": "quality", "样品": "sample", "包装": "packaging", "发货": "shipping", "付款": "payment",
        "颜色": "color", "红色": "red", "蓝色": "blue", "绿色": "green", "黑色": "black", "白色": "white",
        "粉色": "pink", "黄色": "yellow", "紫色": "purple", "棕色": "brown",
        "口红": "lipstick", "唇釉": "lip glaze", "粉底": "foundation", "眼影": "eyeshadow", "腮红": "blush",
        "化妆": "makeup", "美容": "beauty", "护肤": "skincare", "面膜": "face mask",
    ]
}
