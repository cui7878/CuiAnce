import UIKit

// hex-mod route2 M7: 收起键盘工具（B④）。复用上游 onDismissKey 路径
// （宿主 dismissKeyboard + 基线普查计数），开关随 ModSwitch.toolbar。

@MainActor
extension FullKeyboardView {
    func modSetUpDismissTool() {
        ModToolCatalog.register(ModToolDescriptor(
            id: "dismiss", title: "收起键盘", symbolName: "keyboard.chevron.compact.down",
            needsFullAccess: false
        ))
        ModToolActions.register(id: "dismiss") { view in
            view.engine.onDismissKey?()
        }
    }
}
