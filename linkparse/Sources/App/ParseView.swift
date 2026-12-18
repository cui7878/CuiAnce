import SwiftUI
import UIKit

struct ParseView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var downloads: LocalDownloads
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var input = ""
    @State private var result: ParseResult?
    @State private var selected: ParseFormat?
    @State private var loading = false
    @State private var errorText: String?
    @State private var toast: String?

    private let platforms = ["抖音", "小红书", "B站", "快手", "微博", "YouTube", "X", "Instagram", "GitHub", "磁力", "m3u8", "直链"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pasteCard
                    platformRow
                    if loading { ProgressView("解析中…").frame(maxWidth: .infinity) }
                    if let errorText { Text(errorText).foregroundStyle(.red).font(.footnote) }
                    if let result { resultCard(result) }
                }
                .padding(16)
                .frame(maxWidth: LayoutMetrics.contentMaxWidth(for: sizeClass), alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("解析")
            .onReceive(NotificationCenter.default.publisher(for: .linkParseIncoming)) { note in
                if let url = note.object as? URL {
                    let raw = url.absoluteString.replacingOccurrences(of: "linkparse://parse?u=", with: "")
                    if let decoded = raw.removingPercentEncoding { input = decoded; Task { await doParse() } }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 12)
                }
            }
        }
    }

    private var pasteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("粘贴一个链接").font(.title3.bold())
            Text("网盘分享、短视频、网页视频、GitHub 或磁力链接都可以。复制后点「粘贴」，自动识别并解析。")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack {
                TextField("粘贴链接或口令", text: $input, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                Button("粘贴") {
                    if let s = UIPasteboard.general.string { input = s; Task { await doParse() } }
                }
                .buttonStyle(.borderedProminent)
                Button { Task { await doParse() } } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.bordered)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || loading)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var platformRow: some View {
        // Inner screen (regular): fixed 6 columns. Folded (compact): adaptive as before.
        let columns: [GridItem] = sizeClass == .regular
            ? Array(repeating: GridItem(.flexible(), spacing: 8), count: LayoutMetrics.platformColumns(for: sizeClass))
            : [GridItem(.adaptive(minimum: 64), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(platforms, id: \.self) { name in
                Text(name).font(.caption).padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder private func resultCard(_ r: ParseResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let thumb = r.thumbnail, let url = URL(string: thumb) {
                    AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 96, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.title ?? "未命名").font(.headline).lineLimit(3)
                    HStack(spacing: 6) {
                        Label(r.platform, systemImage: platformSymbol(r.platform)).font(.caption)
                        if let d = r.duration { Text(String(format: "%.0f 秒", d)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            if r.formats.allSatisfy({ !$0.isClean }) {
                Label("该平台仅提供带水印流", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("选择格式（默认无水印最高画质）").font(.subheadline.bold())
            ForEach(r.formats) { f in
                Button { selected = f } label: {
                    HStack {
                        Image(systemName: selected?.id == f.id ? "checkmark.circle.fill" : "circle")
                        Text(f.label).font(.subheadline).lineLimit(1)
                        Spacer()
                        Text(f.isClean ? "无水印" : "带水印")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(f.isClean ? Color.green.opacity(0.18) : Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(f.isClean ? .green : .orange)
                    }
                    .padding(10)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            HStack {
                Button("下载到本机") { Task { await download(target: .device) } }
                    .buttonStyle(.bordered)
                Button("下载到\(api.defaultTarget.label)") { Task { await download(target: api.defaultTarget) } }
                    .buttonStyle(.borderedProminent)
            }
            .disabled(selected == nil)
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func doParse() async {
        guard let url = extractURL(from: input) else { errorText = "没有识别到链接"; return }
        loading = true; errorText = nil; result = nil; selected = nil
        defer { loading = false }
        do {
            let r = try await api.parse(url: url)
            result = r
            selected = r.formats.first(where: { $0.isClean }) ?? r.formats.first
        } catch {
            errorText = "解析失败：\(error.localizedDescription)"
        }
    }

    private func download(target: DownloadTarget) async {
        guard let r = result, let f = selected, let src = r.webpageUrl ?? extractURL(from: input) else { return }
        if target == .device {
            downloads.start(url: f.url, title: r.title ?? "download")
            showToast("已开始下载到本机")
        } else {
            do {
                _ = try await api.createDownload(url: src, format: f, target: target)
                showToast("已创建\(target.label)下载任务")
            } catch {
                errorText = "创建任务失败：\(error.localizedDescription)"
            }
        }
    }

    private func showToast(_ s: String) {
        toast = s
        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); toast = nil }
    }
}
