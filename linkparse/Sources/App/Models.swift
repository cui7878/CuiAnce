import Foundation
import Combine

struct ParseFormat: Codable, Identifiable, Hashable {
    let id: String
    let label: String
    let url: String
    let height: Int?
    let watermark: String // "clean" | "watermarked"
    let filesize: Int64?
    let ext: String?
    var isClean: Bool { watermark == "clean" }
}

struct ParseResult: Codable {
    let title: String?
    let thumbnail: String?
    let platform: String
    let duration: Double?
    let formats: [ParseFormat]
    let webpageUrl: String?
    enum CodingKeys: String, CodingKey {
        case title, thumbnail, platform, duration, formats
        case webpageUrl = "webpage_url"
    }
}

struct TaskFile: Codable, Hashable {
    let name: String
    let size: Int64
    let url: String
}

struct DownloadTask: Codable, Identifiable {
    let id: String
    let url: String
    let target: String
    var status: String
    let createdAt: Int
    var files: [TaskFile]
    var error: String?
    enum CodingKeys: String, CodingKey {
        case id, url, target, status, files, error
        case createdAt = "created_at"
    }
}

enum DownloadTarget: String, CaseIterable, Identifiable {
    case device = "device"
    case sentinel = "sentinel"
    case pc = "pc"
    case nasWebDAV = "nas_webdav"
    case nasSMB = "nas_smb"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .device: return "本机"
        case .sentinel: return "哨兵服务器"
        case .pc: return "电脑"
        case .nasWebDAV: return "NAS (WebDAV)"
        case .nasSMB: return "NAS (SMB)"
        }
    }
}

final class APIClient: ObservableObject {
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL") }
    }
    @Published var token: String {
        didSet { UserDefaults.standard.set(token, forKey: "apiToken") }
    }
    @Published var defaultTarget: DownloadTarget {
        didSet { UserDefaults.standard.set(defaultTarget.rawValue, forKey: "defaultTarget") }
    }

    init() {
        serverURL = UserDefaults.standard.string(forKey: "serverURL") ?? "https://sr.xolny.com/parse-api"
        token = UserDefaults.standard.string(forKey: "apiToken") ?? ""
        defaultTarget = DownloadTarget(rawValue: UserDefaults.standard.string(forKey: "defaultTarget") ?? "sentinel") ?? .sentinel
    }

    private func request(_ path: String, method: String, body: [String: Any]? = nil) async throws -> Data {
        guard let url = URL(string: serverURL + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(token, forHTTPHeaderField: "X-API-Token")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 130
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "LinkParse", code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "请求失败"])
        }
        return data
    }

    func parse(url: String) async throws -> ParseResult {
        let data = try await request("/parse", method: "POST", body: ["url": url])
        return try JSONDecoder().decode(ParseResult.self, from: data)
    }

    func createDownload(url: String, format: ParseFormat, target: DownloadTarget) async throws -> DownloadTask {
        let data = try await request("/download", method: "POST",
                                     body: ["url": url, "format_id": format.id, "format_url": format.url, "format_ext": format.ext ?? "mp4", "target": target.rawValue])
        return try JSONDecoder().decode(DownloadTask.self, from: data)
    }

    func tasks() async throws -> [DownloadTask] {
        let data = try await request("/tasks", method: "GET")
        struct Wrap: Codable { let tasks: [DownloadTask] }
        return try JSONDecoder().decode(Wrap.self, from: data).tasks.sorted { $0.createdAt > $1.createdAt }
    }

    func health() async -> Bool {
        guard let url = URL(string: serverURL + "/health") else { return false }
        guard let (_, resp) = try? await URLSession.shared.data(from: url) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}

func extractURL(from text: String) -> String? {
    if text.hasPrefix("magnet:") { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
    let pattern = #"https?://[^\s，。；、）】"']+"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let m = regex.firstMatch(in: text, range: range), let r = Range(m.range, in: text) else { return nil }
    return String(text[r])
}

func platformSymbol(_ platform: String) -> String {
    let p = platform.lowercased()
    if p.contains("douyin") || p.contains("tiktok") { return "music.note" }
    if p.contains("xiaohongshu") || p.contains("rednote") { return "book.closed" }
    if p.contains("bilibili") { return "play.tv" }
    if p.contains("youtube") { return "play.rectangle" }
    if p.contains("github") { return "chevron.left.forwardslash.chevron.right" }
    if p.contains("magnet") { return "link" }
    if p.contains("twitter") || p.contains("x") { return "at" }
    if p.contains("instagram") { return "camera" }
    if p.contains("weibo") { return "text.bubble" }
    return "globe"
}
