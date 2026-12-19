import Foundation

// hex-mod route2 M4: 双语设置 + 翻译缓存（扩展侧 Library/BilingualCandidates.json）。
// 修 translate-offline R1：store() 落盘前物化当前有效设置并置 settingsVersion=1；
// 读到 version==0 且 cache 非空且 enabled==false 的旧污染文件按 enabled=true 迁移。
// 修 R9：save 500ms 合并防抖，keyboardWillDisappear 时 flush。
// 键盘侧为唯一真相（R2）：主 App 实验页不再双写（主 App 页保持原版，见审计）。

@MainActor
final class BilingualStore {
    static let shared = BilingualStore()

    struct File: Codable {
        var settingsVersion: Int = 0
        var enabled: Bool = true
        var targetLanguage: String = "en"
        var dictionaryVersion: Int = 0
        var cache: [String: String] = [:]
        var sentenceCache: [String: String] = [:]
        var cacheOrder: [String] = []
    }

    private var file = File()
    private var loaded = false
    private var saveWork: DispatchWorkItem?
    private let fileName = "BilingualCandidates.json"
    private let cacheLimit = 2000
    private let sentenceLimit = 500

    var enabled: Bool {
        loadIfNeeded()
        return file.enabled
    }

    var targetLanguage: String {
        loadIfNeeded()
        return file.targetLanguage
    }

    func setEnabled(_ enabled: Bool) {
        loadIfNeeded()
        file.enabled = enabled
        file.settingsVersion = 1
        saveNow()
    }

    func setTargetLanguage(_ language: String) {
        loadIfNeeded()
        file.targetLanguage = language
        file.settingsVersion = 1
        saveNow()
    }

    func cached(_ word: String, target: String) -> String? {
        loadIfNeeded()
        return file.cache["\(target)|\(word)"]
    }

    func store(_ translations: [String: String], target: String) {
        guard !translations.isEmpty else { return }
        loadIfNeeded()
        for (word, text) in translations {
            let key = "\(target)|\(word)"
            if file.cache[key] == nil { file.cacheOrder.append(key) }
            file.cache[key] = text
        }
        while file.cacheOrder.count > cacheLimit {
            let old = file.cacheOrder.removeFirst()
            file.cache[old] = nil
        }
        // R1 修：落盘前物化当前有效设置，缓存写入永不携带 enabled=false 默认值。
        file.settingsVersion = 1
        scheduleSave()
    }

    func cachedSentence(_ key: String) -> String? {
        loadIfNeeded()
        return file.sentenceCache[key]
    }

    func storeSentence(_ key: String, _ text: String) {
        loadIfNeeded()
        file.sentenceCache[key] = text
        if file.sentenceCache.count > sentenceLimit {
            file.sentenceCache.removeAll()
            file.sentenceCache[key] = text
        }
        scheduleSave()
    }

    func flush() {
        saveWork?.cancel()
        saveWork = nil
        saveNow()
    }

    /// 门 T8 访问器：以新实例重读文件后的 enabled（模拟扩展重启）。
    func reloadedEnabled() -> Bool {
        guard let data = ModFileStore.read(fileName),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else { return true }
        return Self.migrated(decoded).enabled
    }

    private static func migrated(_ decoded: File) -> File {
        var file = decoded
        // R1 迁移：version==0 且 cache 非空且 enabled==false = 旧污染文件
        // （真关过开关的文件 cache 必空：关时不翻译、不落缓存）。
        if file.settingsVersion == 0, !file.cache.isEmpty, !file.enabled {
            file.enabled = true
            file.settingsVersion = 1
        }
        if file.dictionaryVersion != BilingualDictionary.version {
            file.cache = [:]
            file.cacheOrder = []
            file.dictionaryVersion = BilingualDictionary.version
        }
        return file
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = ModFileStore.read(fileName),
           let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = Self.migrated(decoded)
        } else {
            file = File()
            file.dictionaryVersion = BilingualDictionary.version
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow() {
        guard loaded else { return }
        if let data = try? JSONEncoder().encode(file) {
            ModFileStore.write(data, to: fileName)
        }
    }
}
