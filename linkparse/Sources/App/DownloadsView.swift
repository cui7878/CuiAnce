import SwiftUI

final class LocalDownloads: NSObject, ObservableObject, URLSessionDownloadDelegate {
    struct Item: Identifiable {
        let id = UUID()
        let title: String
        var progress: Double = 0
        var state: String = "下载中"
        var fileURL: URL?
    }
    @Published var items: [Item] = []
    private var session: URLSession!
    private var map: [Int: UUID] = [:]

    override init() {
        super.init()
        let cfg = URLSessionConfiguration.background(withIdentifier: "com.xolny.linkparse.bg")
        cfg.sessionSendsLaunchEvents = true
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    func start(url: String, title: String) {
        guard let u = URL(string: url) else { return }
        let item = Item(title: title)
        DispatchQueue.main.async { self.items.insert(item, at: 0) }
        let task = session.downloadTask(with: u)
        map[task.taskIdentifier] = item.id
        task.resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = map[downloadTask.taskIdentifier], totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async {
            if let i = self.items.firstIndex(where: { $0.id == id }) { self.items[i].progress = p }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = map[downloadTask.taskIdentifier] else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let name = downloadTask.response?.suggestedFilename ?? "download-\(Int(Date().timeIntervalSince1970))"
        let dest = docs.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: location, to: dest)
        DispatchQueue.main.async {
            if let i = self.items.firstIndex(where: { $0.id == id }) {
                self.items[i].state = "已完成"; self.items[i].progress = 1; self.items[i].fileURL = dest
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = map[task.taskIdentifier] else { return }
        DispatchQueue.main.async {
            if let i = self.items.firstIndex(where: { $0.id == id }) { self.items[i].state = "失败：\(error.localizedDescription)" }
        }
    }
}

struct DownloadsView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var downloads: LocalDownloads
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var serverTasks: [DownloadTask] = []
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if !downloads.items.isEmpty {
                    Section("本机下载") {
                        ForEach(downloads.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).lineLimit(2)
                                ProgressView(value: item.progress)
                                Text(item.state).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("服务器任务") {
                    if serverTasks.isEmpty { Text("暂无任务").foregroundStyle(.secondary) }
                    ForEach(serverTasks) { t in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.url).font(.subheadline).lineLimit(2)
                            HStack(spacing: 8) {
                                Text(statusLabel(t.status)).font(.caption.bold())
                                    .foregroundStyle(t.status == "done" ? .green : (t.status == "failed" ? .red : .orange))
                                Text(DownloadTarget(rawValue: t.target)?.label ?? t.target).font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(t.files, id: \.url) { f in
                                if let u = URL(string: f.url) {
                                    Link("\(f.name)（\(f.size / 1024) KB）", destination: u).font(.caption)
                                }
                            }
                            if let e = t.error { Text(e).font(.caption2).foregroundStyle(.red).lineLimit(3) }
                        }
                    }
                }
                if let errorText { Text(errorText).foregroundStyle(.red).font(.footnote) }
            }
            .frame(maxWidth: LayoutMetrics.contentMaxWidth(for: sizeClass))
            .frame(maxWidth: .infinity)
            .navigationTitle("下载")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func statusLabel(_ s: String) -> String {
        switch s {
        case "done": return "已完成"
        case "failed": return "失败"
        case "downloading": return "下载中"
        default: return "排队中"
        }
    }

    private func load() async {
        do { serverTasks = try await api.tasks(); errorText = nil }
        catch { errorText = "拉取任务失败：\(error.localizedDescription)" }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var api: APIClient
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var healthText = "未检测"

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "LinkParse \(v) · 解析服务自托管于哨兵服务器"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    TextField("服务器地址", text: $api.serverURL).autocorrectionDisabled()
                    SecureField("API Token", text: $api.token)
                    HStack {
                        Text("连接状态"); Spacer(); Text(healthText).foregroundStyle(.secondary)
                    }
                    Button("检测连接") {
                        Task { healthText = await api.health() ? "正常" : "不可达" }
                    }
                }
                Section("默认下载去向") {
                    Picker("去向", selection: $api.defaultTarget) {
                        ForEach(DownloadTarget.allCases) { t in Text(t.label).tag(t) }
                    }
                    Text("NAS 目标需先在服务端 config.json 配置 WebDAV/SMB，未配置时任务会提示未配置。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("关于") {
                    Text(versionText).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: LayoutMetrics.contentMaxWidth(for: sizeClass))
            .frame(maxWidth: .infinity)
            .navigationTitle("我的")
        }
    }
}
