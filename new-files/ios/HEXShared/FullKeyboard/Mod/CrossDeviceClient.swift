import Foundation

// hex-mod route2 M8: 跨设备传输客户端（逻辑采矿旧 11 CrossDevice.swift）。
// 通道两种：局域网直连（手机直连电脑端接收程序，零服务器，须同一 Wi-Fi）
// 与远程中继（经中继转发，文本只存最新一条，文件暂存、取后即删）。
// 两端令牌鉴权（X-Hex-Token）。键盘内网络需要完全访问；失败返回带原因
// 的结果给面板明示，绝不阻塞打字、绝不静默吞掉。

enum CrossDeviceResult: Equatable, Sendable, Error {
    case sent
    case notConfigured
    case emptyText
    case tooLarge
    case network(String)
    case httpStatus(Int)

    var isSuccess: Bool { self == .sent }

    var userMessage: String {
        switch self {
        case .sent: String(localized: "已发到电脑")
        case .notConfigured: String(localized: "先填电脑地址和令牌")
        case .emptyText: String(localized: "没有可发送的文本")
        case .tooLarge: String(localized: "文件超过 50MB 上限")
        case .network: String(localized: "发送失败，检查电脑端程序和网络")
        case .httpStatus(let code): String(localized: "电脑端返回 \(code)，检查令牌")
        }
    }
}

struct CrossDeviceRemoteFile: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let size: Int
}

@MainActor
final class CrossDeviceClient {
    static let maxFileBytes = 50 * 1024 * 1024
    private static let chunkBytes = 1024 * 1024

    private let store: CrossDeviceStore
    private let session: URLSession

    init(store: CrossDeviceStore = .shared, session: URLSession = .shared) {
        self.store = store
        self.session = session
    }

    private var lanBase: String {
        var address = store.pcAddress.trimmingCharacters(in: .whitespaces)
        if !address.hasPrefix("http://"), !address.hasPrefix("https://") {
            address = "http://" + address
        }
        if let url = URL(string: address), url.port == nil {
            address += ":8765"
        }
        return address.hasSuffix("/") ? String(address.dropLast()) : address
    }

    private var relayBase: String {
        let url = store.relayURL.trimmingCharacters(in: .whitespaces)
        return url.hasSuffix("/") ? String(url.dropLast()) : url
    }

    private func request(_ urlString: String, method: String = "GET", timeout: TimeInterval = 10) -> URLRequest? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(store.token, forHTTPHeaderField: "X-Hex-Token")
        return request
    }

    private func perform(_ request: URLRequest) async -> Result<(Data, Int), CrossDeviceResult> {
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return .success((data, code))
        } catch {
            return .failure(.network(String(describing: error)))
        }
    }

    private func check(_ outcome: Result<(Data, Int), CrossDeviceResult>) -> CrossDeviceResult {
        switch outcome {
        case .failure(let result): result
        case .success((_, let code)): (200..<300).contains(code) ? .sent : .httpStatus(code)
        }
    }

    // MARK: 文本

    /// 把文本发到电脑（kind: input=跨屏输入，clipboard=剪贴板同步）。
    func sendText(_ text: String, kind: String = "input") async -> CrossDeviceResult {
        guard store.isConfigured else { return .notConfigured }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .emptyText }
        let body = (try? JSONSerialization.data(withJSONObject: ["text": text, "kind": kind])) ?? Data()
        let path = store.mode == .lan ? "\(lanBase)/send" : "\(relayBase)/phone"
        guard var request = request(path, method: "POST") else { return .network("bad url") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return check(await perform(request))
    }

    /// 拉取电脑剪贴板文本；失败返回 (nil, 原因)。
    func fetchPCClipboard() async -> (text: String?, result: CrossDeviceResult) {
        guard store.isConfigured else { return (nil, .notConfigured) }
        let path = store.mode == .lan ? "\(lanBase)/clipboard" : "\(relayBase)/pc"
        guard let request = request(path) else { return (nil, .network("bad url")) }
        switch await perform(request) {
        case .failure(let result):
            return (nil, result)
        case .success((let data, let code)):
            guard (200..<300).contains(code) else { return (nil, .httpStatus(code)) }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = object["text"] as? String, !text.isEmpty else {
                return (nil, .emptyText)
            }
            return (text, .sent)
        }
    }

    // MARK: 文件

    /// 发文件到电脑。局域网单次上传带进度；中继 1MB 分片、逐片报进度。
    func sendFile(data: Data, name: String, progress: @escaping @MainActor (Double) -> Void) async -> CrossDeviceResult {
        guard store.isConfigured else { return .notConfigured }
        guard data.count <= Self.maxFileBytes else { return .tooLarge }
        switch store.mode {
        case .lan:
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "file"
            guard var request = request("\(lanBase)/file?name=\(encoded)", method: "POST", timeout: 120) else {
                return .network("bad url")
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
                guard var request = request(path, method: "POST", timeout: 60) else { return .network("bad url") }
                request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                let outcome = await upload(request: request, data: chunk, progress: { _ in })
                guard outcome.isSuccess else { return outcome }
                progress(Double(index + 1) / Double(total))
            }
            guard let done = request("\(relayBase)/file-done?dir=phone&id=\(id)", method: "POST") else {
                return .network("bad url")
            }
            return check(await perform(done))
        }
    }

    /// 电脑发来的文件列表（主 App 接收页用）。
    func listPCFiles() async -> (files: [CrossDeviceRemoteFile], result: CrossDeviceResult) {
        guard store.isConfigured else { return ([], .notConfigured) }
        let path = store.mode == .lan ? "\(lanBase)/files" : "\(relayBase)/file-list?dir=pc"
        guard let request = request(path) else { return ([], .network("bad url")) }
        switch await perform(request) {
        case .failure(let result):
            return ([], result)
        case .success((let data, let code)):
            guard (200..<300).contains(code) else { return ([], .httpStatus(code)) }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let files = object["files"] as? [[String: Any]] else { return ([], .sent) }
            let parsed = files.compactMap { item -> CrossDeviceRemoteFile? in
                guard let name = item["name"] as? String else { return nil }
                let id = (item["id"] as? String) ?? name
                let size = (item["size"] as? NSNumber)?.intValue ?? 0
                return CrossDeviceRemoteFile(id: id, name: name, size: size)
            }
            return (parsed, .sent)
        }
    }

    /// 下载电脑发来的文件（中继模式取后即删）。
    func downloadPCFile(_ file: CrossDeviceRemoteFile) async -> (data: Data?, result: CrossDeviceResult) {
        guard store.isConfigured else { return (nil, .notConfigured) }
        let path: String
        switch store.mode {
        case .lan:
            let encoded = file.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file.name
            path = "\(lanBase)/download?name=\(encoded)"
        case .relay:
            path = "\(relayBase)/file?dir=pc&id=\(file.id)"
        }
        guard let request = request(path, timeout: 120) else { return (nil, .network("bad url")) }
        switch await perform(request) {
        case .failure(let result): return (nil, result)
        case .success((let data, let code)):
            return (200..<300).contains(code) ? (data, .sent) : (nil, .httpStatus(code))
        }
    }

    private func upload(request: URLRequest, data: Data,
                        progress: @escaping @MainActor (Double) -> Void) async -> CrossDeviceResult {
        let delegate = UploadProgressDelegate(progress: progress)
        let uploadSession = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { uploadSession.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await uploadSession.upload(for: request, from: data)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? .sent : .httpStatus(code)
        } catch {
            return .network(String(describing: error))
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
