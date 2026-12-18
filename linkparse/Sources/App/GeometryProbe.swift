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

/// DEBUG-only probe: writes window/screen geometry + active layout metrics to
/// Documents/geometry.json so CI simulator runs can assert full-bleed sizing
/// (window == inner-screen size, no letterbox) objectively. No-op in Release.
struct GeometryProbeModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass

    func body(content: Content) -> some View {
        #if DEBUG
        content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { write(size: geo.size) }
                    .onChange(of: geo.size) { _, newSize in write(size: newSize) }
            }
        )
        #else
        content
        #endif
    }

    private func write(size: CGSize) {
        let screen = UIScreen.main.bounds.size
        let payload: [String: Any] = [
            "windowWidth": Double(size.width),
            "windowHeight": Double(size.height),
            "screenWidth": Double(screen.width),
            "screenHeight": Double(screen.height),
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
