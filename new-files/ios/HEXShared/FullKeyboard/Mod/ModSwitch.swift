import Foundation

// hex-mod route2: 全模块开关中枢（M1 首建，M-TB 批次扩至全部模块）。
//
// 纪律（route2-module-map §纪律总则 1/3）：
// - 每个触碰原版文件的钩子必须被这里的一个开关守卫；开关关时行为与纯上游一致。
// - 存储一律进程容器侧 `Library/ModSwitch.json`，不依赖 App Group：
//   主 App 读主 App 容器的那份（管 duoSplit），键盘扩展读扩展容器的那份
//   （管键盘侧开关）。两份互不共享是全能签环境下的既定事实，不假装同步。
// - 无记录时按各模块 defaultValue（多数默认开；emojiChinese /
//   extendedThemes / calcCandidate 默认关，见 Module.defaultValue）。
// - 模拟器门禁可用启动参数覆盖：`--mod-switch <name>=off|on`（可重复），
//   供 gates39 的开关关回归门逐模块验证「关=上游」。
nonisolated enum ModSwitch {
    /// 全部模块（rawValue 即存储键与 --mod-switch 参数名）。
    enum Module: String, CaseIterable {
        case duoSplit
        case foldForms
        case pinyinDefaults
        case idleStrip
        case toolbar
        case bilingual
        case translatePanel
        case clipboard
        case crossDevice
        case keyboardAdjust
        case emojiChinese
        case themeMirror
        case extendedThemes
        case experimentMirror
        case returnSend
        case calculator
        case calcCandidate

        var defaultValue: Bool {
            switch self {
            case .emojiChinese, .extendedThemes, .calcCandidate:
                return false
            default:
                return true
            }
        }

        var title: String {
            switch self {
            case .duoSplit: return "Duo 双栏布局"
            case .foldForms: return "折叠/展开键盘类型"
            case .pinyinDefaults: return "拼音默认开启"
            case .idleStrip: return "空闲条带工具栏"
            case .toolbar: return "工具栏"
            case .bilingual: return "双语候选"
            case .translatePanel: return "离线翻译面板"
            case .clipboard: return "剪贴板"
            case .crossDevice: return "跨设备传输"
            case .keyboardAdjust: return "键盘调节"
            case .emojiChinese: return "表情中文搜索"
            case .themeMirror: return "键盘内主题选择"
            case .extendedThemes: return "扩展主题"
            case .experimentMirror: return "实验功能键盘内开关"
            case .returnSend: return "回车发送"
            case .calculator: return "计算器"
            case .calcCandidate: return "输入内计算候选"
            }
        }
    }

    static func isEnabled(_ module: Module) -> Bool { value(module.rawValue) }

    static func setEnabled(_ enabled: Bool, for module: Module) {
        set(module.rawValue, enabled)
    }

    /// M1：主 App regular 态双列容器（DuoSplitContainer）。
    static var duoSplit: Bool { value("duoSplit") }
    /// M2：折叠/展开键盘类型分别选（FoldFormStore + T9 面板）。
    static var foldForms: Bool { value("foldForms") }
    /// M3：简体拼音默认值（默认开/语言默认/userdir 回退）。
    static var pinyinDefaults: Bool { value("pinyinDefaults") }
    /// M3：空闲态隐藏预测词（与 M-TB 空闲条带配套）。
    static var idleStrip: Bool { value("idleStrip") }
    /// M-TB：工具栏地基（工具行/设置面板/lift 面板宿主）。
    static var toolbar: Bool { value("toolbar") }
    /// M4：双语候选 + 空格滑动选候选。
    static var bilingual: Bool { value("bilingual") }
    /// M5：离线翻译面板。
    static var translatePanel: Bool { value("translatePanel") }
    /// M6：剪贴板历史面板。
    static var clipboard: Bool { value("clipboard") }
    /// M8：跨设备传输。
    static var crossDevice: Bool { value("crossDevice") }
    /// M9：键盘调节。
    static var keyboardAdjust: Bool { value("keyboardAdjust") }
    /// M-T：表情中文搜索。
    static var emojiChinese: Bool { value("emojiChinese") }
    /// M-T：键盘内主题选择。
    static var themeMirror: Bool { value("themeMirror") }
    /// M-T：扩展主题。
    static var extendedThemes: Bool { value("extendedThemes") }
    /// M-E：实验功能键盘内开关。
    static var experimentMirror: Bool { value("experimentMirror") }
    /// M10：回车发送。
    static var returnSend: Bool { value("returnSend") }
    /// M11：计算器。
    static var calculator: Bool { value("calculator") }
    /// M11：输入内计算候选。
    static var calcCandidate: Bool { value("calcCandidate") }

    /// 写入一个开关（键盘内设置面板 M-TB 落地后由其调用；本模块先提供存储面）。
    static func set(_ name: String, _ on: Bool) {
        var file = load()
        file[name] = on
        save(file)
        cacheBox.set(file)
    }

    /// Swift 6 并发安全缓存盒：开关会被 nonisolated 读路径（语言/实验判定）与
    /// MainActor 读路径（视图布局）共同访问，用锁保护而非裸 static var。
    private final class CacheBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String: Bool]?
        func get() -> [String: Bool]? {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func set(_ newValue: [String: Bool]) {
            lock.lock(); defer { lock.unlock() }
            value = newValue
        }
    }

    private static let cacheBox = CacheBox()

    private static func value(_ name: String) -> Bool {
        if let override = argumentOverrides[name] { return override }
        let fallback = Module(rawValue: name)?.defaultValue ?? true
        if let cached = cacheBox.get() { return cached[name] ?? fallback }
        let loaded = load()
        cacheBox.set(loaded)
        return loaded[name] ?? fallback
    }

    private static var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ModSwitch.json")
    }

    private static func load() -> [String: Bool] {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func save(_ file: [String: Bool]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// 模拟器门禁覆盖：`--mod-switch foldForms=off`。真机无此参数，恒为空。
    private static let argumentOverrides: [String: Bool] = {
        #if targetEnvironment(simulator)
        var out: [String: Bool] = [:]
        let args = ProcessInfo.processInfo.arguments
        for (index, arg) in args.enumerated() where arg == "--mod-switch" && index + 1 < args.count {
            let pair = args[index + 1].split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            out[String(pair[0])] = pair[1] != "off" && pair[1] != "false" && pair[1] != "0"
        }
        return out
        #else
        return [:]
        #endif
    }()
}

/// hex-mod route2: 扩展侧 JSON 文件存取（Library/Mod*.json 等）。
/// 键盘扩展容器内可写；主 App 容器同名路径互不相通，模块设计不依赖共享。
enum ModFileStore {
    static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent(name)
    }

    static func read(_ name: String) -> Data? {
        guard let url = url(name) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func write(_ data: Data, to name: String) {
        guard let url = url(name) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func remove(_ name: String) {
        guard let url = url(name) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
