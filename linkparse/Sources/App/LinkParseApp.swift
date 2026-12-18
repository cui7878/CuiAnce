import SwiftUI

@main
struct LinkParseApp: App {
    @StateObject private var api = APIClient()
    @StateObject private var downloads = LocalDownloads()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(api)
                .environmentObject(downloads)
                .onOpenURL { url in
                    NotificationCenter.default.post(name: .linkParseIncoming, object: url)
                }
        }
    }
}

extension Notification.Name {
    static let linkParseIncoming = Notification.Name("linkParseIncoming")
}

struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tab = 0
    private var listSelection: Binding<Int?> {
        Binding(get: { tab }, set: { tab = $0 ?? 0 })
    }

    var body: some View {
        if sizeClass == .regular {
            // iPhone Duo unfolded / iPad: two-column layout, no narrow center column.
            NavigationSplitView {
                List(selection: listSelection) {
                    Label("解析", systemImage: "link").tag(0)
                    Label("下载", systemImage: "arrow.down.circle").tag(1)
                    Label("我的", systemImage: "person.crop.circle").tag(2)
                }
                .navigationTitle("LinkParse")
            } detail: {
                content(for: tab)
            }
        } else {
            // Folded: bottom tab bar.
            TabView(selection: $tab) {
                ParseView().tabItem { Label("解析", systemImage: "link") }.tag(0)
                DownloadsView().tabItem { Label("下载", systemImage: "arrow.down.circle") }.tag(1)
                SettingsView().tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(2)
            }
        }
    }

    @ViewBuilder private func content(for tab: Int) -> some View {
        switch tab {
        case 1: DownloadsView()
        case 2: SettingsView()
        default: ParseView()
        }
    }
}
