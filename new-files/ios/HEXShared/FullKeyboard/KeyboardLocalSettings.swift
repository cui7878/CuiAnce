import Foundation
import UIKit

// hex-mod v2: 键盘扩展侧设置存储。企业签名（全能签）下主 App 与键盘扩展的
// App Group 不通，主 App 里的开关进不了键盘；因此主题、合并键盘、实验室
// 开关、震动、语音翻译等设置改存键盘扩展自己的容器（Library 下的 JSON），
// 键盘内设置面板直接读写这里，改动即时生效，不再依赖 App Group 共享。
nonisolated enum KeyboardLocalSettings {
    enum Key {
        static let joinsKeyboard = "joinsKeyboard"
        static let keyboardThemes = "keyboardThemes"
        static let haptics = "haptics"
        static let hapticStrength = "hapticStrength"
        static let swipeTyping = "swipeTyping"
        static let twoThumbSelection = "twoThumbSelection"
        static let quickAccents = "quickAccents"
        static let commaPeriodKeys = "commaPeriodKeys"
        static let dvorakPunctuation = "dvorakPunctuation"
        static let emojiShortcodes = "emojiShortcodes"
        static let hideWordSuggestions = "hideWordSuggestions"
        static let numberRow = "numberRow"
        static let dictationTranslate = "dictationTranslate"
        static let dictationTranslateTarget = "dictationTranslateTarget"
        static let verificationCodeChip = "verificationCodeChip"
        static let dismissedCodeChangeCount = "dismissedCodeChangeCount"
        static let heightScale = "heightScale" // hex-mod v4: 键盘高度系数
        static let liveDictationTyping = "liveDictationTyping" // hex-mod v4
        static let liveDictationPreview = "liveDictationPreview" // hex-mod v4
        static let returnSend = "returnSend" // hex-mod v4: 回车发送
        // hex-mod v4 patch29: 实验功能键盘侧存储（全能签下 App Group 不通，
        // 键盘消费的实验开关一律存扩展容器，键盘设置面板可调即时生效）。
        static let koreanKeyboard = "exp.koreanKeyboard"
        static let pinyinKeyboard = "exp.pinyinKeyboard"
        static let swipeMoreLanguages = "exp.swipeMoreLanguages"
        static let germanSpatialAutocorrect = "exp.germanSpatialAutocorrect"
        static let spatialAutocorrect = "exp.spatialAutocorrect"
        static let emojiLetters = "exp.emojiLetters"
        static let deletesSwipedLetterByLetter = "exp.deletesSwipedLetterByLetter"
        static let bilingualCandidates = "exp.bilingualCandidates"
        static let bilingualTargetLanguage = "exp.bilingualTargetLanguage"
        static let adaptiveTouch = "exp.adaptiveTouch"
        static let adaptiveTouchResetAt = "exp.adaptiveTouchResetAt"
        static let learnsPerLanguage = "exp.learnsPerLanguage"
        static let twoLanguageDictation = "exp.twoLanguageDictation"
        static let voiceIsolation = "exp.voiceIsolation"
        static let hinglish = "exp.hinglish"
        static let greeklish = "exp.greeklish"
        static let multilingualParakeet = "exp.multilingualParakeet"
        static let aiCleanup = "exp.aiCleanup"
    }

    /// 当前进程是否为键盘扩展（.appex）。键盘侧设置只在扩展里读写，
    /// 主 App 进程不读这里，避免两边容器混淆。
    static var isExtensionProcess: Bool {
        Bundle.main.bundleURL.pathExtension == "appex"
    }

    private struct File: Codable {
        var bools: [String: Bool] = [:]
        var strings: [String: String] = [:]
        var doubles: [String: Double] = [:] // hex-mod v4

        enum CodingKeys: String, CodingKey { case bools, strings, doubles }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            bools = try container.decodeIfPresent([String: Bool].self, forKey: .bools) ?? [:]
            strings = try container.decodeIfPresent([String: String].self, forKey: .strings) ?? [:]
            doubles = try container.decodeIfPresent([String: Double].self, forKey: .doubles) ?? [:]
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: File?

    private static var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("KeyboardLocalSettings.json")
    }

    private static func loadLocked() -> File {
        if let cache { return cache }
        var file = File()
        if let url = fileURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = decoded
        }
        cache = file
        return file
    }

    private static func saveLocked(_ file: File) {
        cache = file
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func bool(forKey key: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().bools[key]
    }

    static func setBool(_ value: Bool, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        var file = loadLocked()
        file.bools[key] = value
        saveLocked(file)
    }

    static func string(forKey key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().strings[key]
    }

    static func setString(_ value: String, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        var file = loadLocked()
        file.strings[key] = value
        saveLocked(file)
    }

    // hex-mod v4: 键盘高度系数（0.7–1.3，默认 1.0）。
    static func double(forKey key: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().doubles[key]
    }

    static func setDouble(_ value: Double, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        var file = loadLocked()
        file.doubles[key] = value
        saveLocked(file)
    }

    static var heightScale: CGFloat {
        let value = double(forKey: Key.heightScale) ?? 1.0
        return CGFloat(min(1.3, max(0.7, value)))
    }

    // hex-mod v4: 回车发送（默认开）——开启时回车键跟随宿主 App 的
    // returnKeyType 显示发送/搜索/前往/完成等文案，关闭时恒为换行箭头。
    static var returnSendEnabled: Bool {
        bool(forKey: Key.returnSend) ?? true
    }

    // hex-mod v4 patch29: 清除拼音学习词（Rime userdb）。全能签下扩展的
    // userdb 可能落在扩展自己的 Library/Rime，App 侧清除够不着；键盘内
    // 清除同时扫 App Group 与扩展本地两个目录。调用方须先释放 Rime
    // 会话（KeyboardViewController 的 onPinyinClearRequested）。
    @discardableResult
    static func clearPinyinLearnedData() -> Int {
        let files = FileManager.default
        var removed = 0
        var directories: [URL] = []
        if let group = files.containerURL(forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup) {
            directories.append(group.appendingPathComponent("Library/Rime", isDirectory: true))
        }
        if let local = files.urls(for: .libraryDirectory, in: .userDomainMask).first {
            directories.append(local.appendingPathComponent("Rime", isDirectory: true))
        }
        for directory in directories {
            removed += removePinyinUserData(in: directory, using: files)
        }
        return removed
    }

    private static func removePinyinUserData(in directory: URL, using files: FileManager) -> Int {
        var removed = 0
        guard let entries = try? files.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ) else { return 0 }
        for entry in entries {
            let name = entry.lastPathComponent
            if name == "build" { continue }
            let properties = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDirectory = properties?.isDirectory == true
            if name.hasSuffix(".userdb.old") || name.hasSuffix(".userdb.txt") ||
                (name.hasSuffix(".userdb") && isDirectory) {
                if (try? files.removeItem(at: entry)) != nil { removed += 1 }
            } else if isDirectory && properties?.isSymbolicLink != true {
                removed += removePinyinUserData(in: entry, using: files)
            }
        }
        return removed
    }
}

// hex-mod v3: 新增功能面板（计算器/剪贴板/翻译/设置/展开面板）的配色与
// 原版键盘一致——背景跟随系统外观（浅色浅灰、深色深灰，禁止主题色/纯黑
// 铺底），主题色只染按键与强调色；非 mod 主题沿用其自身配色。
@MainActor
struct PanelStyle {
    var background: UIColor
    var card: UIColor
    var key: UIColor
    /// hex-mod v3: 按键底色上的字色（mod 主题按键为深色，字色恒为浅色）。
    var keyText: UIColor = .label
    var text: UIColor
    var secondaryText: UIColor
    var separator: UIColor
    var accent: UIColor

    /// hex-mod v3: 由 FullKeyboardView.applyAppearance 同步的键盘外观
    /// （键盘扩展里 UITraitCollection.current 不可靠）。
    static var appearanceIsDark: Bool?

    static func current() -> PanelStyle {
        // hex-mod v4 patch27: 设置面板恒系统外观；按键颜色只影响 key/keyText
        // （色块与按键预览），背景/卡片/强调色不随按键颜色染色。
        let choice = KeyColorStore.shared.effective
        return PanelStyle(
            background: .systemBackground,
            card: .secondarySystemBackground,
            key: choice?.fill ?? .secondarySystemBackground,
            keyText: choice.map { $0.isLightKey ? .black : .white } ?? .label,
            text: .label,
            secondaryText: .secondaryLabel,
            separator: .separator,
            accent: UIColor(red: 0, green: 0.478, blue: 1, alpha: 1)
        )
    }
}
