import UIKit

// hex-mod route2 M-T: 键盘内主题选择行（可嵌入设置面板）。
// 选中即写扩展侧镜像并触发键盘 syncSettings 重绘；原版 6 主题与扩展
// 主题（深棕/墨青，ModSwitch.extendedThemes 守卫）同列，扩展主题标注。
// suite 有值时（真 App Group）上游选择优先，本行写入不覆盖 suite——
// 钩子在 FullKeyboardSettings.effectiveKeyboardTheme 内裁定优先级。
@MainActor
final class ThemeSettingsView: UIView, ModLiftPanel {
    var onCollapse: (() -> Void)?
    var modRequiredHeight: CGFloat { 208 }
    /// 嵌入实验面板时隐藏自有头部（实验面板已有标题/收起）。
    var modEmbedded = false { didSet { setNeedsLayout() } }
    var onThemeChosen: (() -> Void)?

    static let rowHeight: CGFloat = 160 // 嵌入实验面板时的行高（无头部）

    private var palette: FullKeyboardPalette
    private let store: ThemeMirrorStore
    private let headerLabel = UILabel()
    private let collapseButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let enabledSwitch = UISwitch()
    private let chips: [UIButton]
    private let hintLabel = UILabel()

    private var themes: [KeyboardTheme] {
        ModSwitch.extendedThemes ? KeyboardTheme.allCases : KeyboardTheme.allCases.filter { $0 != .cocoa && $0 != .inkTeal }
    }

    init(palette: FullKeyboardPalette, store: ThemeMirrorStore = .shared) {
        self.palette = palette
        self.store = store
        var buttons: [UIButton] = []
        let all = ModSwitch.extendedThemes
            ? KeyboardTheme.allCases
            : KeyboardTheme.allCases.filter { $0 != .cocoa && $0 != .inkTeal }
        for (index, theme) in all.enumerated() {
            let button = UIButton(type: .system)
            button.tag = index
            button.setTitle(theme.name, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            button.layer.cornerRadius = 10
            button.layer.borderWidth = 1
            button.accessibilityIdentifier = "mod-theme-\(theme.rawValue)"
            buttons.append(button)
        }
        self.chips = buttons
        super.init(frame: .zero)
        accessibilityIdentifier = "mod-theme-settings"
        backgroundColor = palette.backdrop

        headerLabel.text = String(localized: "主题")
        headerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        addSubview(headerLabel)
        collapseButton.setTitle(String(localized: "收起"), for: .normal)
        collapseButton.titleLabel?.font = .systemFont(ofSize: 14)
        collapseButton.accessibilityIdentifier = "mod-theme-collapse"
        collapseButton.addTarget(self, action: #selector(collapseTapped), for: .touchUpInside)
        addSubview(collapseButton)

        titleLabel.text = String(localized: "键盘主题")
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        addSubview(titleLabel)
        enabledSwitch.isOn = store.enabled
        enabledSwitch.accessibilityIdentifier = "mod-theme-enabled"
        enabledSwitch.addTarget(self, action: #selector(enabledChanged), for: .valueChanged)
        addSubview(enabledSwitch)
        for button in chips {
            button.addTarget(self, action: #selector(themeTapped(_:)), for: .touchUpInside)
            addSubview(button)
        }
        hintLabel.text = String(localized: "深棕/墨青为扩展主题；其余与原版一致。")
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.numberOfLines = 0
        addSubview(hintLabel)
        applyPalette()
        refreshSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(palette: FullKeyboardPalette) {
        self.palette = palette
        applyPalette()
        refreshSelection()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop
        headerLabel.textColor = palette.textBase
        collapseButton.tintColor = palette.actionFill
        titleLabel.textColor = palette.textBase
        hintLabel.textColor = palette.textMuted
    }

    private func refreshSelection() {
        let current = store.theme
        for (index, button) in chips.enumerated() {
            let selected = themes[index] == current && store.enabled
            button.backgroundColor = selected ? palette.actionFill : palette.keyFill
            button.setTitleColor(selected ? .white : palette.textBase, for: .normal)
            button.layer.borderColor = (selected ? palette.actionFill : palette.separator).cgColor
        }
        hintLabel.isHidden = !ModSwitch.extendedThemes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin: CGFloat = modEmbedded ? 0 : 16
        let width = bounds.width - margin * 2
        let x0 = margin
        let row: CGFloat = 48
        headerLabel.isHidden = modEmbedded
        collapseButton.isHidden = modEmbedded
        headerLabel.frame = CGRect(x: x0, y: 0, width: width - 64, height: 44)
        collapseButton.frame = CGRect(x: x0 + width - 64, y: 0, width: 64, height: 44)
        let top: CGFloat = modEmbedded ? 0 : 44
        titleLabel.frame = CGRect(x: x0, y: top, width: width - 60, height: row)
        enabledSwitch.frame = CGRect(x: x0 + width - 52, y: top + (row - 31) / 2, width: 52, height: 31)
        let perRow = 4
        let gap: CGFloat = 8
        let chipHeight: CGFloat = 44
        let chipWidth = (width - gap * CGFloat(perRow - 1)) / CGFloat(perRow)
        for (index, button) in chips.enumerated() {
            let col = index % perRow
            let line = index / perRow
            button.frame = CGRect(
                x: x0 + CGFloat(col) * (chipWidth + gap),
                y: top + row + CGFloat(line) * (chipHeight + gap),
                width: chipWidth, height: chipHeight)
        }
        let lines = (chips.count + perRow - 1) / perRow
        hintLabel.frame = CGRect(x: x0, y: top + row + CGFloat(lines) * (chipHeight + gap), width: width, height: 28)
    }

    @objc private func collapseTapped() { onCollapse?() }

    /// 门禁探针：当前选中主题与开关。
    var modSelectedTheme: KeyboardTheme { store.theme }
    var modThemeEnabled: Bool { store.enabled }

    @objc private func enabledChanged() {
        store.setEnabled(enabledSwitch.isOn)
        refreshSelection()
        onThemeChosen?()
    }

    @objc private func themeTapped(_ sender: UIButton) {
        let theme = themes[sender.tag]
        store.setTheme(theme)
        if !store.enabled {
            store.setEnabled(true)
            enabledSwitch.isOn = true
        }
        refreshSelection()
        onThemeChosen?()
    }
}

// MARK: - M-T 装配

extension ModPanelKind {
    static let theme = ModPanelKind("theme")
}

@MainActor
extension FullKeyboardView {
    func modSetUpTheme() {
        modPanels.factories[.theme] = { [weak self] in
            let panel = ThemeSettingsView(palette: self?.palette ?? FullKeyboardPalette(isDark: false))
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onThemeChosen = { [weak self] in
                // 与 ME 实验委托同一事实源：主题行同时写实验键。
                FullKeyboardSettings().keyboardThemesEnabled = ThemeMirrorStore.shared.enabled
                FullKeyboardSettings().keyboardTheme = ThemeMirrorStore.shared.theme
                self?.syncSettings()
            }
            return panel
        }
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "theme", title: "主题") { [weak self] in
            [.action(id: "theme-open", title: "键盘主题", detail: "原版 6 主题与扩展主题（深棕/墨青）", buttonTitle: "打开") {
                self?.modPresentThemePanel()
            }]
        })
    }

    func modPresentThemePanel() {
        guard ModSwitch.themeMirror else { return }
        modPresentPanel(.theme)
        if let panel = modPanels.presentedView as? ThemeSettingsView {
            panel.apply(palette: palette)
        }
    }
}
