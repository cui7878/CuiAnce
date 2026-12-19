import Foundation

// hex-mod route2 M8: 跨设备传输配置存储。纪律：只存当前进程容器
// Library/CrossDevice.json——键盘进程写扩展容器（键盘侧事实源），主 App
// 进程写主 App 容器（文件传输页独立一份）。不读不写 App Group：全能签
// 下两边各填一次，文案明示，不假装同步（旧 11 的 suite 双写已删除）。
final class CrossDeviceStore: @unchecked Sendable {
    // nonisolated + lock: read from settings structs and SwiftUI state inits alike.
    private let lock = NSLock()
    static let shared = CrossDeviceStore()

    enum Mode: String, CaseIterable, Sendable {
        case lan
        case relay

        var title: String {
            switch self {
            case .lan: String(localized: "局域网直连")
            case .relay: String(localized: "远程中继")
            }
        }
    }

    private struct File: Codable {
        var mode: String = Mode.lan.rawValue
        var pcAddress: String = ""
        var token: String = ""
        var relayURL: String = "https://sr.xolny.com/relay-hexpinyin"
        var autoSend: Bool = false
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CrossDevice.json")
    }

    var mode: Mode {
        lock.lock(); defer { lock.unlock() }; loadIfNeeded()
        return Mode(rawValue: file.mode) ?? .lan
    }

    var pcAddress: String { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.pcAddress }
    var token: String { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.token }
    var relayURL: String { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.relayURL }
    var autoSend: Bool { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.autoSend }

    /// 配置是否够用（局域网要地址+令牌，中继要令牌+中继地址）。
    var isConfigured: Bool {
        switch mode {
        case .lan:
            !pcAddress.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty
        case .relay:
            !token.isEmpty && !relayURL.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// 未配置时缺什么（面板明示，不静默无响应）。
    var missingDescription: String? {
        switch mode {
        case .lan:
            if pcAddress.trimmingCharacters(in: .whitespaces).isEmpty {
                return String(localized: "还差电脑地址（局域网 IP，端口可省略，默认 8765）")
            }
            if token.isEmpty { return String(localized: "还差令牌（与电脑端程序里的一致）") }
            return nil
        case .relay:
            if token.isEmpty { return String(localized: "还差令牌（与电脑端程序里的一致）") }
            if relayURL.trimmingCharacters(in: .whitespaces).isEmpty {
                return String(localized: "还差中继地址")
            }
            return nil
        }
    }

    func setMode(_ mode: Mode) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.mode = mode.rawValue; save() }
    func setPCAddress(_ value: String) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.pcAddress = value; save() }
    func setToken(_ value: String) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.token = value; save() }
    func setRelayURL(_ value: String) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.relayURL = value; save() }
    func setAutoSend(_ value: Bool) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.autoSend = value; save() }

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
