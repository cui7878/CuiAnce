import UIKit

// hex-mod route2 M-TB: 通用 lift 面板宿主。
// 面板在条带上方展开（键盘整体增高，键区保留可见可用），与原版
// emojiSearchLift 同机制：FullKeyboardView.lift = emojiSearchLift + requiredHeight。
// 同一时刻只呈现一个 mod 面板；面板工厂由各模块注册，宿主不认识具体面板。

struct ModPanelKind: RawRepresentable, Equatable, Hashable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }

    static let settings = ModPanelKind("settings")
    static let more = ModPanelKind("more")
}

@MainActor
final class ModPanelHost {
    /// 面板工厂：kind -> 面板视图（视图自带 requiredHeight 经 ModLiftPanel 协议上报）。
    var factories: [ModPanelKind: () -> UIView] = [:]
    /// 面板呈现/关闭后键盘高度需重算。
    var onHeightChange: (() -> Void)?
    /// 面板关闭回调（模块清理 target override 等）。
    var onDismiss: ((ModPanelKind) -> Void)?

    private(set) var presentedKind: ModPanelKind?
    private(set) var presentedView: UIView?
    private var requestedHeight: CGFloat = 0

    var isPresented: Bool { presentedView != nil }

    /// 当前面板要求的 lift 高度（无面板为 0）。
    var requiredHeight: CGFloat {
        guard presentedView != nil else { return 0 }
        return min(max(requestedHeight, 120), 340)
    }

    func present(_ kind: ModPanelKind, in parent: UIView, below sibling: UIView?) {
        if presentedKind == kind {
            dismiss()
            return
        }
        dismiss(notify: true)
        guard let factory = factories[kind] else { return }
        let view = factory()
        if let panel = view as? ModLiftPanel {
            requestedHeight = panel.modRequiredHeight
        } else {
            requestedHeight = 220
        }
        if let sibling {
            parent.insertSubview(view, belowSubview: sibling)
        } else {
            parent.addSubview(view)
        }
        presentedKind = kind
        presentedView = view
        onHeightChange?()
    }

    func dismiss(notify: Bool = true) {
        guard let view = presentedView, let kind = presentedKind else { return }
        view.removeFromSuperview()
        presentedView = nil
        presentedKind = nil
        requestedHeight = 0
        if notify { onDismiss?(kind) }
        onHeightChange?()
    }

    /// 面板 frame：键盘顶部 lift 带内，内容锚定带底（紧贴条带上方）。
    func layout(in bounds: CGRect, appliedLift: CGFloat, horizontalInset: CGFloat) {
        guard let view = presentedView else { return }
        let width = max(0, bounds.width - 2 * horizontalInset)
        view.frame = CGRect(x: horizontalInset, y: 0, width: width, height: appliedLift)
    }

    func refreshHeight() {
        if let panel = presentedView as? ModLiftPanel {
            requestedHeight = panel.modRequiredHeight
        }
        onHeightChange?()
    }
}

/// lift 面板视图协议：上报所需高度（F4：双态与高度档位下均可达）。
@MainActor
protocol ModLiftPanel: AnyObject {
    var modRequiredHeight: CGFloat { get }
}
