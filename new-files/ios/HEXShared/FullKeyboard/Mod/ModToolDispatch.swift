import UIKit

// hex-mod route2 M-TB: 工具分发与面板装配（新文件扩展承载，
// FullKeyboardView 原版文件只留一行 modSetUpToolbar() 钩子）。
// 各模块在自己的补丁中以一行钩子注册工具与动作（registerModTool），
// 未注册的工具点击落到设置面板（可见反馈，永不静默无响应）。

@MainActor
enum ModToolActions {
    private(set) static var handlers: [String: (FullKeyboardView) -> Void] = [:]

    static func register(id: String, handler: @escaping (FullKeyboardView) -> Void) {
        handlers[id] = handler
    }
}

@MainActor
extension FullKeyboardView {
    func modSetUpToolbar() {
        ModToolCatalog.registerBuiltIns()
        ModSettingsRegistry.shared.registerBuiltIns()
        ModToolActions.register(id: "settings") { view in
            view.modPresentPanel(.settings)
        }
        ModToolActions.register(id: "more") { view in
            view.modPresentPanel(.more)
        }
        modPanels.factories[.settings] = { [weak self] in
            let panel = ModSettingsPanelView()
            panel.palette = self?.palette ?? FullKeyboardPalette(isDark: false)
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onSettingsChanged = { [weak self] in self?.refreshStrip() }
            panel.reload()
            return panel
        }
        modPanels.factories[.more] = { [weak self] in
            let panel = ModMoreGridView()
            panel.palette = self?.palette ?? FullKeyboardPalette(isDark: false)
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onTool = { [weak self] id in
                self?.modPanels.dismiss()
                self?.handleModTool(id)
            }
            return panel
        }
        modPanels.onHeightChange = { [weak self] in
            self?.onPreferredHeightChange?()
            self?.setNeedsLayout()
        }
        stripView.onModTool = { [weak self] id in self?.handleModTool(id) }
        stripView.onModEditTools = { [weak self] in self?.modPresentPanel(.settings) }
    }

    func handleModTool(_ id: String) {
        guard ModSwitch.toolbar else { return }
        guard !engine.consumeCustomKeyMarkBeforeAction() else { return }
        keyFeedback()
        if let handler = ModToolActions.handlers[id] {
            handler(self)
        } else {
            modPresentPanel(.settings)
        }
    }

    func modPresentPanel(_ kind: ModPanelKind) {
        guard ModSwitch.toolbar else { return }
        guard !showsRecording, !modStyleMenuOpen else { return }
        if emojiPanel != nil { closeEmojiPanel() }
        if modPanels.presentedKind == .settings, kind == .settings {
            modPanels.dismiss()
            return
        }
        modPanels.present(kind, in: self, below: callout)
        if let settings = modPanels.presentedView as? ModSettingsPanelView {
            settings.palette = palette
            settings.reload()
        }
        if let more = modPanels.presentedView as? ModMoreGridView {
            more.palette = palette
            more.rebuild()
        }
        refreshStrip()
    }

    /// lift 面板共用上屏路径（旧栈 insertFromPanel 已证）：落组字→插入→通知→刷新。
    func modInsertFromPanel(_ text: String) {
        guard !text.isEmpty else { return }
        keyFeedback()
        engine.commitKeyboardComposition()
        engine.forgetTextAroundKeys()
        engine.target.insertText(text)
        _ = engine.textDidChange()
        refreshStrip()
        onTextEdit?()
    }
}
