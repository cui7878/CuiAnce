import Foundation

// hex-mod route2 ME: 实验存储门面。所有实验开关的读写经此分流：
//
// 读优先级（镜像开时）
// - 键盘进程：suite 有值 → suite；否则镜像文件；否则上游默认值。
//   （真 App Group 场景 suite 恒有值，行为与上游一致；严格模式 suite
//   恒空，镜像生效。舞台 fixture 注入的 defaults 亦走 suite 位，优先。)
// - 主 App 进程：App Group 可用 → suite；不可用 → standard 命名空间
//   （同键名）；永不读镜像文件。
//
// 写目标（镜像开时）：App Group 可用 → suite；否则键盘进程写镜像文件、
// 主 App 写 standard。一处事实源，不双写。
//
// 镜像关（ModSwitch.experimentMirror == false）时逐字上游 suite 表达式。
//
// App Group 可用探针：containerURL 非 nil。模拟器舞台可用启动参数
// --simulate-no-app-group 强制探针为假，复现严格模式三相位门禁。
nonisolated enum ExperimentStore {
    static let simulateNoAppGroupArgument = "--simulate-no-app-group"

    static var isMirrorActive: Bool { ModSwitch.experimentMirror }

    static var isExtensionProcess: Bool {
        Bundle.main.bundlePath.hasSuffix(".appex")
    }

    static var appGroupAvailable: Bool {
        if ProcessInfo.processInfo.arguments.contains(simulateNoAppGroupArgument) { return false }
        return FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup) != nil
    }

    /// 严格模式：镜像开且 App Group 不可用（全能签/剥离签名场景）。
    static var isStrictMode: Bool { isMirrorActive && !appGroupAvailable }

    // MARK: 读

    private static func suiteObject(_ key: String, _ defaults: UserDefaults?) -> Any? {
        defaults?.object(forKey: key)
    }

    private static func mirrorValue(_ key: String) -> ExperimentMirrorStore.Value? {
        guard isExtensionProcess else { return nil }
        return ExperimentMirrorStore.shared.value(forKey: key)
    }

    private static func standardObject(_ key: String) -> Any? {
        UserDefaults.standard.object(forKey: key)
    }

    /// 镜像开时按进程角色取原始值：键盘 suite→镜像；App suite→standard。
    private static func rawValue(_ key: String, _ defaults: UserDefaults?) -> Any? {
        if let suite = suiteObject(key, defaults) { return suite }
        if isExtensionProcess {
            switch mirrorValue(key) {
            case .bool(let value): return value
            case .string(let value): return value
            case .double(let value): return value
            case .int(let value): return value
            case .strings(let value): return value
            case .data(let value): return value
            case nil: return nil
            }
        }
        return standardObject(key)
    }

    static func bool(key: String, defaults: UserDefaults?, fallback: Bool) -> Bool {
        guard isMirrorActive else { return defaults?.object(forKey: key) as? Bool ?? fallback }
        return rawValue(key, defaults) as? Bool ?? fallback
    }

    /// 「明确存过 true/false」的三态读（isTurnedOff/isTurnedOnByHand 语义）。
    static func objectBool(key: String, defaults: UserDefaults?) -> Bool? {
        guard isMirrorActive else { return defaults?.object(forKey: key) as? Bool }
        return rawValue(key, defaults) as? Bool
    }

    static func string(key: String, defaults: UserDefaults?) -> String? {
        guard isMirrorActive else { return defaults?.string(forKey: key) }
        return rawValue(key, defaults) as? String
    }

    static func double(key: String, defaults: UserDefaults?, fallback: Double = 0) -> Double {
        guard isMirrorActive else { return defaults?.double(forKey: key) ?? fallback }
        if let number = rawValue(key, defaults) as? NSNumber { return number.doubleValue }
        return fallback
    }

    static func int(key: String, defaults: UserDefaults?) -> Int? {
        guard isMirrorActive else { return defaults?.object(forKey: key) as? Int }
        return (rawValue(key, defaults) as? NSNumber)?.intValue
    }

    static func stringArray(key: String, defaults: UserDefaults?) -> [String]? {
        guard isMirrorActive else { return defaults?.stringArray(forKey: key) }
        return rawValue(key, defaults) as? [String]
    }

    static func data(key: String, defaults: UserDefaults?) -> Data? {
        guard isMirrorActive else { return defaults?.data(forKey: key) }
        return rawValue(key, defaults) as? Data
    }

    // MARK: 写

    private static func write(_ value: ExperimentMirrorStore.Value?, key: String, defaults: UserDefaults?) {
        guard isMirrorActive else {
            applyToDefaults(value, key: key, defaults: defaults)
            return
        }
        if appGroupAvailable {
            applyToDefaults(value, key: key, defaults: defaults)
        } else if isExtensionProcess {
            ExperimentMirrorStore.shared.set(value, forKey: key)
        } else {
            applyToDefaults(value, key: key, defaults: .standard)
        }
    }

    private static func applyToDefaults(_ value: ExperimentMirrorStore.Value?, key: String, defaults: UserDefaults?) {
        switch value {
        case .bool(let v): defaults?.set(v, forKey: key)
        case .string(let v): defaults?.set(v, forKey: key)
        case .double(let v): defaults?.set(v, forKey: key)
        case .int(let v): defaults?.set(v, forKey: key)
        case .strings(let v): defaults?.set(v, forKey: key)
        case .data(let v): defaults?.set(v, forKey: key)
        case nil: defaults?.removeObject(forKey: key)
        }
    }

    static func setBool(_ value: Bool, key: String, defaults: UserDefaults?) {
        write(.bool(value), key: key, defaults: defaults)
    }

    static func setString(_ value: String?, key: String, defaults: UserDefaults?) {
        write(value.map(ExperimentMirrorStore.Value.string), key: key, defaults: defaults)
    }

    static func setDouble(_ value: Double, key: String, defaults: UserDefaults?) {
        write(.double(value), key: key, defaults: defaults)
    }

    static func setInt(_ value: Int, key: String, defaults: UserDefaults?) {
        write(.int(value), key: key, defaults: defaults)
    }

    static func setStringArray(_ value: [String], key: String, defaults: UserDefaults?) {
        write(.strings(value), key: key, defaults: defaults)
    }

    static func setData(_ value: Data, key: String, defaults: UserDefaults?) {
        write(.data(value), key: key, defaults: defaults)
    }

    static func remove(key: String, defaults: UserDefaults?) {
        write(nil, key: key, defaults: defaults)
    }

    /// 删除某前缀下的全部键（学习词分语言列表清扫）。
    static func removeKeys(withPrefix prefix: String, defaults: UserDefaults?) {
        guard isMirrorActive else {
            guard let defaults else { return }
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
                defaults.removeObject(forKey: key)
            }
            return
        }
        if appGroupAvailable {
            guard let defaults else { return }
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
                defaults.removeObject(forKey: key)
            }
        } else if isExtensionProcess {
            ExperimentMirrorStore.shared.removeKeys(withPrefix: prefix)
        } else {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
