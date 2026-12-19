import SwiftUI
import UniformTypeIdentifiers

// hex-mod route2 M8: 文件传输页（主 App 侧新文件）。键盘扩展只能读剪贴板，
// 任意文件走主 App：在这里选文件发电脑；电脑发来的文件在这里拉取、保存
// 并分享。配置存主 App 容器（CrossDeviceStore 在 App 进程写 App 容器），
// 与键盘面板各存一份——全能签下不共享，页内文案明示。
struct FileTransferSettingsPage: View {
    @State private var mode = CrossDeviceStore.shared.mode
    @State private var pcAddress = CrossDeviceStore.shared.pcAddress
    @State private var token = CrossDeviceStore.shared.token
    @State private var relayURL = CrossDeviceStore.shared.relayURL
    @State private var importing = false
    @State private var sending = false
    @State private var sendProgress = 0.0
    @State private var status = ""
    @State private var remoteFiles: [CrossDeviceRemoteFile] = []
    @State private var downloadedURL: URL?
    @State private var showingShare = false

    private let client = CrossDeviceClient()

    var body: some View {
        SettingsPageScaffold(title: "文件传输") {
            SettingsSectionHeader(title: "连接电脑")

            SettingsCard {
                Picker(String(localized: "传输模式"), selection: $mode) {
                    ForEach(CrossDeviceStore.Mode.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .onChange(of: mode) { _, value in
                    CrossDeviceStore.shared.setMode(value)
                }

                SettingsDivider()

                TextField(String(localized: "电脑地址（如 192.168.1.10）"), text: $pcAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .onChange(of: pcAddress) { _, value in
                        CrossDeviceStore.shared.setPCAddress(value)
                    }

                SettingsDivider()

                TextField(String(localized: "中继地址"), text: $relayURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .onChange(of: relayURL) { _, value in
                        CrossDeviceStore.shared.setRelayURL(value)
                    }

                SettingsDivider()

                SecureField(String(localized: "令牌（电脑端程序显示）"), text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .onChange(of: token) { _, value in
                        CrossDeviceStore.shared.setToken(value)
                    }
            }

            Text(String(localized: "此处配置只存主 App；键盘里的「发送到电脑」面板另存一份（全能签下 App 与键盘不共享存储）。上屏自动同步开关在键盘面板内。"))
                .font(.system(size: 12))
                .foregroundStyle(HexTheme.textMuted)
                .padding(.horizontal, 16)

            SettingsSectionHeader(title: "发送文件到电脑")

            SettingsCard {
                Button {
                    importing = true
                } label: {
                    Text(String(localized: "选择文件发送（上限 50MB）"))
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .padding(.horizontal, 16)
                }
                .disabled(sending)
                .accessibilityIdentifier("mod-transfer-send")

                if sending {
                    SettingsDivider()
                    ProgressView(value: sendProgress)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }

                if !status.isEmpty {
                    SettingsDivider()
                    Text(status)
                        .font(.system(size: 13))
                        .foregroundStyle(HexTheme.textMuted)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("mod-transfer-status")
                }
            }

            SettingsSectionHeader(title: "电脑发来的文件")

            SettingsCard {
                Button {
                    Task { await refreshRemoteFiles() }
                } label: {
                    Text(String(localized: "刷新列表"))
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .padding(.horizontal, 16)
                }
                .accessibilityIdentifier("mod-transfer-refresh")

                ForEach(remoteFiles) { file in
                    SettingsDivider()
                    Button {
                        Task { await download(file) }
                    } label: {
                        HStack {
                            Text(file.name)
                                .font(.system(size: 15))
                                .lineLimit(1)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                .font(.system(size: 13))
                                .foregroundStyle(HexTheme.textMuted)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                    }
                }

                if remoteFiles.isEmpty {
                    SettingsDivider()
                    Text(String(localized: "暂无。把文件放进电脑的发送文件夹后点刷新。"))
                        .font(.system(size: 13))
                        .foregroundStyle(HexTheme.textMuted)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }

            Text(String(localized: "局域网直连时文件只在手机与电脑之间传输，不经任何服务器；远程中继开启时文件经中继暂存、取后即删。键盘里只能发送剪贴板图片，任意文件在此页发送。"))
                .font(.system(size: 12))
                .foregroundStyle(HexTheme.textMuted)
                .padding(.horizontal, 16)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                Task { await send(url) }
            case .failure:
                status = String(localized: "未选择文件。")
            }
        }
        .sheet(isPresented: $showingShare) {
            if let downloadedURL {
                FileShareSheet(items: [downloadedURL])
            }
        }
    }

    private func send(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            status = String(localized: "读取文件失败。")
            return
        }
        guard data.count <= CrossDeviceClient.maxFileBytes else {
            status = CrossDeviceResult.tooLarge.userMessage
            return
        }
        sending = true
        sendProgress = 0
        status = String(localized: "发送中…")
        let result = await client.sendFile(data: data, name: url.lastPathComponent) { fraction in
            sendProgress = fraction
        }
        sending = false
        status = result.isSuccess
            ? String(localized: "已发到电脑（桌面 HexTransfer 文件夹）。")
            : result.userMessage
    }

    private func refreshRemoteFiles() async {
        let (files, result) = await client.listPCFiles()
        remoteFiles = files
        status = files.isEmpty
            ? (result.isSuccess ? String(localized: "没有可拉取的文件。") : result.userMessage)
            : ""
    }

    private func download(_ file: CrossDeviceRemoteFile) async {
        status = String(localized: "下载中…")
        let (data, result) = await client.downloadPCFile(file)
        guard let data else {
            status = result.userMessage
            return
        }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HexTransfer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.name)
        do {
            try data.write(to: target, options: .atomic)
            downloadedURL = target
            status = String(localized: "已保存，点分享可存入「文件」App。")
            showingShare = true
            await refreshRemoteFiles()
        } catch {
            status = String(localized: "保存失败。")
        }
    }
}

private struct FileShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
