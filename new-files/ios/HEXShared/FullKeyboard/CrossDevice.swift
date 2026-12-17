import Foundation

// hex-mod: 跨屏输入与跨设备传输（文本/剪贴板/文件）。
// 通道两种：
// - 局域网直连（默认）：手机直连电脑端接收程序（pc-receiver），零服务器；
//   手机与电脑须在同一 Wi-Fi。
// - 远程中继（可选，手动开启才用）：经哨兵中继（relay/）转发，文本只存
//   最新一条，文件暂存、取后即删。
// 两端都用令牌鉴权（X-Hex-Token）。令牌与地址存键盘扩展自己的容器
// （Library/CrossDevice.json，全能签环境实际生效），同时写 App Group
// （正规签名时主 App 与键盘互通；全能签下两边各填一次）。
// 键盘内网络请求需要完全访问；失败静默，绝不阻塞打字。
@MainActor
final class CrossDeviceSettingsStore {
    static let shared = CrossDeviceSettingsStore()

    enum Mode: String, CaseIterable {
        case lan
        case relay

        var title: String {
            switch self {
            case .lan: return String(localized: "局域网直连")
            case .relay: return String(localized: "远程中继")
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
    private var fileExisted = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CrossDevice.json")
    }

    private var groupDefaults: UserDefaults? {
        UserDefaults(suiteName: KeyboardBridge.appGroup)
    }

    var mode: Mode {
        loadIfNeeded()
        return Mode(rawValue: file.mode) ?? .lan
    }

    var pcAddress: String { loadIfNeeded(); return file.pcAddress }
    var token: String { loadIfNeeded(); return file.token }
    var relayURL: String { loadIfNeeded(); return file.relayURL }
    var autoSend: Bool { loadIfNeeded(); return file.autoSend }

    /// 配置是否够用（局域网要地址+令牌，中继要令牌）。
    var isConfigured: Bool {
        switch mode {
        case .lan: return !pcAddress.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty
        case .relay: return !token.isEmpty && !relayURL.isEmpty
        }
    }

    func setMode(_ mode: Mode) { loadIfNeeded(); file.mode = mode.rawValue; save() }
    func setPCAddress(_ value: String) { loadIfNeeded(); file.pcAddress = value; save() }
    func setToken(_ value: String) { loadIfNeeded(); file.token = value; save() }
    func setRelayURL(_ value: String) { loadIfNeeded(); file.relayURL = value; save() }
    func setAutoSend(_ value: Bool) { loadIfNeeded(); file.autoSend = value; save() }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let url = fileURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = decoded
            fileExisted = true
            return
        }
        // 扩展侧无配置文件时回退 App Group（主 App 填的设置，正规签名时可用）。
        if let defaults = groupDefaults {
            if let mode = defaults.string(forKey: "crossdevice.mode") { file.mode = mode }
            if let address = defaults.string(forKey: "crossdevice.pcAddress") { file.pcAddress = address }
            if let token = defaults.string(forKey: "crossdevice.token") { file.token = token }
            if let relay = defaults.string(forKey: "crossdevice.relayURL") { file.relayURL = relay }
            file.autoSend = defaults.bool(forKey: "crossdevice.autoSend")
        }
    }

    private func save() {
        fileExisted = true
        if let url = fileURL, let data = try? JSONEncoder().encode(file) {
            try? data.write(to: url, options: .atomic)
        }
        if let defaults = groupDefaults {
            defaults.set(file.mode, forKey: "crossdevice.mode")
            defaults.set(file.pcAddress, forKey: "crossdevice.pcAddress")
            defaults.set(file.token, forKey: "crossdevice.token")
            defaults.set(file.relayURL, forKey: "crossdevice.relayURL")
            defaults.set(file.autoSend, forKey: "crossdevice.autoSend")
        }
    }
}

struct CrossDeviceRemoteFile: Identifiable, Equatable {
    let id: String
    let name: String
    let size: Int
}

@MainActor
final class CrossDeviceClient {
    static let maxFileBytes = 50 * 1024 * 1024
    private static let chunkBytes = 1024 * 1024

    private var settings: CrossDeviceSettingsStore { CrossDeviceSettingsStore.shared }

    private var lanBase: String {
        var address = settings.pcAddress.trimmingCharacters(in: .whitespaces)
        if !address.hasPrefix("http://"), !address.hasPrefix("https://") {
            address = "http://" + address
        }
        if let url = URL(string: address), url.port == nil {
            address += ":8765"
        }
        return address.hasSuffix("/") ? String(address.dropLast()) : address
    }

    private var relayBase: String {
        let url = settings.relayURL.trimmingCharacters(in: .whitespaces)
        return url.hasSuffix("/") ? String(url.dropLast()) : url
    }

    private func request(_ urlString: String, method: String = "GET", timeout: TimeInterval = 10) -> URLRequest? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(settings.token, forHTTPHeaderField: "X-Hex-Token")
        return request
    }

    private func perform(_ request: URLRequest) async -> (Data, Int)? {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, code)
        } catch {
            return nil
        }
    }

    // MARK: 文本

    /// 把文本发到电脑（kind: input=跨屏输入，clipboard=剪贴板同步）。
    @discardableResult
    func sendText(_ text: String, kind: String = "input") async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, settings.isConfigured else { return false }
        let body = (try? JSONSerialization.data(withJSONObject: ["text": text, "kind": kind])) ?? Data()
        let path = settings.mode == .lan ? "\(lanBase)/send" : "\(relayBase)/phone"
        guard var request = request(path, method: "POST") else { return false }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (_, code) = await perform(request) else { return false }
        return (200..<300).contains(code)
    }

    /// 拉取电脑剪贴板文本。
    func fetchPCClipboard() async -> String? {
        guard settings.isConfigured else { return nil }
        let path = settings.mode == .lan ? "\(lanBase)/clipboard" : "\(relayBase)/pc"
        guard let request = request(path) else { return nil }
        guard let (data, code) = await perform(request), (200..<300).contains(code),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? String, !text.isEmpty else { return nil }
        return text
    }

    // MARK: 文件

    /// 发文件到电脑。局域网单次上传带进度；中继 1MB 分片、逐片报进度。
    @discardableResult
    func sendFile(data: Data, name: String, progress: @escaping @MainActor (Double) -> Void) async -> Bool {
        guard settings.isConfigured, data.count <= Self.maxFileBytes else { return false }
        switch settings.mode {
        case .lan:
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "file"
            guard var request = request("\(lanBase)/file?name=\(encoded)", method: "POST", timeout: 120) else {
                return false
            }
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            return await upload(request: request, data: data, progress: progress)
        case .relay:
            let id = UUID().uuidString
            let total = max(1, (data.count + Self.chunkBytes - 1) / Self.chunkBytes)
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "file"
            for index in 0..<total {
                let start = index * Self.chunkBytes
                let chunk = data.subdata(in: start..<min(start + Self.chunkBytes, data.count))
                let path = "\(relayBase)/file-chunk?dir=phone&id=\(id)&index=\(index)&total=\(total)&name=\(encoded)"
                guard var request = request(path, method: "POST", timeout: 60) else { return false }
                request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                guard await upload(request: request, data: chunk, progress: { _ in }) else { return false }
                progress(Double(index + 1) / Double(total))
            }
            guard let done = request("\(relayBase)/file-done?dir=phone&id=\(id)", method: "POST") else {
                return false
            }
            guard let (_, code) = await perform(done) else { return false }
            return (200..<300).contains(code)
        }
    }

    /// 电脑发来的文件列表（主 App 接收页用）。
    func listPCFiles() async -> [CrossDeviceRemoteFile] {
        guard settings.isConfigured else { return [] }
        let path = settings.mode == .lan ? "\(lanBase)/files" : "\(relayBase)/file-list?dir=pc"
        guard let request = request(path) else { return [] }
        guard let (data, code) = await perform(request), (200..<300).contains(code),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = object["files"] as? [[String: Any]] else { return [] }
        return files.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let id = (item["id"] as? String) ?? name
            let size = (item["size"] as? NSNumber)?.intValue ?? 0
            return CrossDeviceRemoteFile(id: id, name: name, size: size)
        }
    }

    /// 下载电脑发来的文件（中继模式取后即删）。
    func downloadPCFile(_ file: CrossDeviceRemoteFile) async -> Data? {
        guard settings.isConfigured else { return nil }
        let path: String
        switch settings.mode {
        case .lan:
            let encoded = file.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file.name
            path = "\(lanBase)/download?name=\(encoded)"
        case .relay:
            path = "\(relayBase)/file?dir=pc&id=\(file.id)"
        }
        guard let request = request(path, timeout: 120) else { return nil }
        guard let (data, code) = await perform(request), (200..<300).contains(code) else { return nil }
        return data
    }

    private func upload(request: URLRequest, data: Data,
                        progress: @escaping @MainActor (Double) -> Void) async -> Bool {
        let delegate = UploadProgressDelegate(progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.upload(for: request, from: data)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code)
        } catch {
            return false
        }
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: @MainActor (Double) -> Void

    init(progress: @escaping @MainActor (Double) -> Void) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        let report = progress
        Task { @MainActor in report(fraction) }
    }
}
