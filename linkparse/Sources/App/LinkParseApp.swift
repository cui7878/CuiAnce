import SwiftUI
import UIKit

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
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var downloads: LocalDownloads

    var body: some View {
        // Classic bottom TabBar in both forms (full width), via UITabBarController.
        // SwiftUI TabView on the iOS 27.1 SDK adapts to a side rail on the Duo
        // (simulator run 50396229435: content squeezed to 382pt, vertical pill),
        // which breaks the folded-state layout parity with 1.0.1. UIKit's tab bar
        // stays at the bottom on outer (466pt) and inner (951pt) displays alike;
        // each page constrains its content to LayoutMetrics.contentMaxWidth
        // (700pt) centered on the inner screen.
        BottomTabBarController(api: api, downloads: downloads)
            .ignoresSafeArea()
            .geometryProbe()
    }
}

private struct BottomTabBarController: UIViewControllerRepresentable {
    let api: APIClient
    let downloads: LocalDownloads

    func makeUIViewController(context: Context) -> UITabBarController {
        let tabBar = UITabBarController()
        // iOS 27.1 SDK adapts UITabBarController to a side-rail pill on the Duo
        // (run 50403284799: both displays showed a floating vertical pill).
        // Forcing compact horizontal size class on the controller and its
        // tabBar disables the sidebar adaptation, keeping the classic
        // full-width bottom bar in both folded and unfolded forms.
        tabBar.traitOverrides.horizontalSizeClass = .compact
        tabBar.tabBar.traitOverrides.horizontalSizeClass = .compact
        tabBar.viewControllers = [
            host(ParseView(), title: "解析", image: "link"),
            host(DownloadsView(), title: "下载", image: "arrow.down.circle"),
            host(SettingsView(), title: "我的", image: "person.crop.circle"),
        ]
        return tabBar
    }

    func updateUIViewController(_ uiViewController: UITabBarController, context: Context) {}

    private func host<Content: View>(_ view: Content, title: String, image: String) -> UIViewController {
        let controller = UIHostingController(
            rootView: view
                .environmentObject(api)
                .environmentObject(downloads)
        )
        controller.tabBarItem = UITabBarItem(
            title: title,
            image: UIImage(systemName: image),
            selectedImage: UIImage(systemName: image)
        )
        return controller
    }
}
