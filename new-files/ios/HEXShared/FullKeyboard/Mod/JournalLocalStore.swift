import Foundation

// hex-mod route2 ME D4: 打字日志（TypingJournal）本地目录。
// 上游三处 directory 默认参为 App Group containerURL，严格模式下为 nil
// → 日志文件不存在、学习永不落盘。本门面：containerURL 可用时逐字上游
// （同一目录）；不可用时用当前进程 Library/TypingJournal（键盘进程即
// 扩展容器，主 App 即主 App 容器，两边各学各的——严格模式下 App 的
// Typing insights 看不到键盘日志，审计黄项明示）。
nonisolated enum JournalLocalStore {
    static func defaultDirectory() -> URL? {
        if let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KeyboardBridge.appGroup) {
            return group
        }
        guard ExperimentStore.isMirrorActive else { return nil }
        guard let library = FileManager.default.urls(
            for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let directory = library.appendingPathComponent("TypingJournal", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

// hex-mod route2 ME D3: 键盘侧模型下载通道（HEXShared 注册表）。
// HEXKeyboard 的 KeyboardModelDownloader 在 VC 挂载时注册 handler；
// 实验设置页（HEXShared）经此请求下载，不直接依赖 HEXKeyboard 类型。
// handler 参数：multilingual=true 下载 Parakeet Ultra，false 下载 V2。
@MainActor
enum KeyboardModelChannel {
    private(set) static var handler: ((Bool) -> Void)?

    static func register(_ handler: @escaping (Bool) -> Void) {
        self.handler = handler
    }

    static var isRegistered: Bool { handler != nil }

    static func requestDownload(multilingual: Bool) {
        handler?(multilingual)
    }
}
