import SwiftUI
import UIKit

/// Shared layout metrics for folded (compact) vs Duo inner screen (regular×regular).
enum LayoutMetrics {
    /// Content column max width: 700pt centered on the inner screen, full width when folded.
    static func contentMaxWidth(for sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 700 : .infinity
    }

    /// Platform grid columns: fixed 6 on the inner screen; compact uses adaptive layout.
    static func platformColumns(for sizeClass: UserInterfaceSizeClass?) -> Int {
        sizeClass == .regular ? 6 : 0 // 0 = adaptive (folded)
    }
}

/// DEBUG-only probe: writes true window/screen geometry + active layout metrics
/// to Documents/geometry.json so CI simulator runs can assert full-bleed sizing
/// objectively. Window metrics come from the UIKit window scene (frame +
/// scene screen), NOT from a SwiftUI GeometryReader: on the Duo the scene
/// moves between displays on fold/unfold, UIScreen.main keeps pointing at the
/// outer display, and a GeometryReader reports the safe-area-inset content
/// size (run 50396229435 measured 382×644 for a 466×678 outer display).
/// No-op in Release.
struct GeometryProbeModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass

    func body(content: Content) -> some View {
        #if DEBUG
        content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { write(contentSize: geo.size) }
                    .onChange(of: geo.size) { _, newSize in write(contentSize: newSize) }
                    .onChange(of: hClass) { _, _ in write(contentSize: geo.size) }
            }
        )
        #else
        content
        #endif
    }

    private func write(contentSize: CGSize) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        let windowFrame = window?.frame.size ?? .zero
        let screenSize = scene?.screen.bounds.size ?? UIScreen.main.bounds.size
        let payload: [String: Any] = [
            "windowWidth": Double(windowFrame.width),
            "windowHeight": Double(windowFrame.height),
            "screenWidth": Double(screenSize.width),
            "screenHeight": Double(screenSize.height),
            "contentWidth": Double(contentSize.width),
            "contentHeight": Double(contentSize.height),
            "hSizeClass": hClass == .regular ? "regular" : "compact",
            "vSizeClass": vClass == .regular ? "regular" : "compact",
            "contentMaxWidth": hClass == .regular ? 700 : -1,
            "platformColumns": LayoutMetrics.platformColumns(for: hClass),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .prettyPrinted]),
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? data.write(to: docs.appendingPathComponent("geometry.json"), options: .atomic)
    }
}

extension View {
    func geometryProbe() -> some View { modifier(GeometryProbeModifier()) }
}
