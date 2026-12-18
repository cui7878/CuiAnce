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
    @State private var tab = 0

    var body: some View {
        // Bottom TabBar in both forms (full width). Folded: compact layout as before.
        // Duo inner screen (regular×regular, requires Xcode 27.1 SDK build): each page
        // constrains its content to LayoutMetrics.contentMaxWidth (700pt) centered.
        TabView(selection: $tab) {
            ParseView().tabItem { Label("解析", systemImage: "link") }.tag(0)
            DownloadsView().tabItem { Label("下载", systemImage: "arrow.down.circle") }.tag(1)
            SettingsView().tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(2)
        }
        .geometryProbe()
    }
}
