import UIKit

// hex-mod route2 M9: 键盘调节设置行（可嵌入 M-TB 设置面板）。
// F6：滑杆 valueChanged 只预览；touchUpInside / touchUpOutside /
// touchCancel 三路都落盘——取消拖动不丢值、不回滚预览。
@MainActor
final class KeyboardAdjustSettingsView: UIView, ModLiftPanel {
    var onCollapse: (() -> Void)?
    var modRequiredHeight: CGFloat { 224 }
    var onPreviewScale: ((CGFloat) -> Void)?
    var onCommitScale: ((Double) -> Void)?
    var onSettingsChanged: (() -> Void)?

    static let rowHeight: CGFloat = 176

    private var palette: FullKeyboardPalette
    private let store: KeyboardAdjustStore
    private let headerLabel = UILabel()
    private let collapseButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let slider = UISlider()
    private let valueLabel = UILabel()
    private let hapticLabel = UILabel()
    private let hapticSwitch = UISwitch()
    private let emojiLabel = UILabel()
    private let emojiSwitch = UISwitch()

    init(palette: FullKeyboardPalette, store: KeyboardAdjustStore = .shared) {
        self.palette = palette
        self.store = store
        super.init(frame: .zero)
        accessibilityIdentifier = "mod-adjust-settings"
        backgroundColor = palette.backdrop

        headerLabel.text = String(localized: "键盘调节")
        headerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        addSubview(headerLabel)
        collapseButton.setTitle(String(localized: "收起"), for: .normal)
        collapseButton.titleLabel?.font = .systemFont(ofSize: 14)
        collapseButton.accessibilityIdentifier = "mod-adjust-collapse"
        collapseButton.addTarget(self, action: #selector(collapseTapped), for: .touchUpInside)
        addSubview(collapseButton)

        titleLabel.text = String(localized: "键盘高度")
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        addSubview(titleLabel)

        slider.minimumValue = Float(KeyboardAdjustStore.scaleRange.lowerBound)
        slider.maximumValue = Float(KeyboardAdjustStore.scaleRange.upperBound)
        slider.value = Float(store.heightScale)
        slider.accessibilityIdentifier = "mod-adjust-slider"
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(slider)

        valueLabel.font = .systemFont(ofSize: 14)
        valueLabel.textAlignment = .right
        addSubview(valueLabel)

        hapticLabel.text = String(localized: "光标移动震动")
        hapticLabel.font = .systemFont(ofSize: 15)
        addSubview(hapticLabel)
        hapticSwitch.isOn = store.hapticCursor
        hapticSwitch.accessibilityIdentifier = "mod-adjust-haptic"
        hapticSwitch.addTarget(self, action: #selector(hapticChanged), for: .valueChanged)
        addSubview(hapticSwitch)

        emojiLabel.text = String(localized: "表情中文搜索")
        emojiLabel.font = .systemFont(ofSize: 15)
        addSubview(emojiLabel)
        emojiSwitch.isOn = store.emojiChinese
        emojiSwitch.accessibilityIdentifier = "mod-adjust-emoji-chinese"
        emojiSwitch.addTarget(self, action: #selector(emojiChanged), for: .valueChanged)
        addSubview(emojiSwitch)

        applyPalette()
        refreshValueLabel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(palette: FullKeyboardPalette) {
        self.palette = palette
        applyPalette()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop
        headerLabel.textColor = palette.textBase
        collapseButton.tintColor = palette.actionFill
        titleLabel.textColor = palette.textBase
        valueLabel.textColor = palette.textMuted
        hapticLabel.textColor = palette.textBase
        emojiLabel.textColor = palette.textBase
        slider.tintColor = palette.actionFill
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin: CGFloat = 16
        let width = bounds.width - margin * 2
        let x0 = margin
        let row: CGFloat = 48
        headerLabel.frame = CGRect(x: x0, y: 0, width: width - 64, height: 44)
        collapseButton.frame = CGRect(x: x0 + width - 64, y: 0, width: 64, height: 44)
        let top: CGFloat = 44
        titleLabel.frame = CGRect(x: x0, y: top, width: width - 64, height: row)
        valueLabel.frame = CGRect(x: x0 + width - 64, y: top, width: 64, height: row)
        slider.frame = CGRect(x: x0, y: top + row, width: width, height: 44)
        hapticLabel.frame = CGRect(x: x0, y: top + row + 44, width: width - 60, height: row)
        hapticSwitch.frame = CGRect(x: x0 + width - 52, y: top + row + 44 + (row - 31) / 2, width: 52, height: 31)
        emojiLabel.frame = CGRect(x: x0, y: top + row * 2 + 44, width: width - 60, height: row)
        emojiSwitch.frame = CGRect(x: x0 + width - 52, y: top + row * 2 + 44 + (row - 31) / 2, width: 52, height: 31)
    }

    @objc private func collapseTapped() { onCollapse?() }

    /// 门禁探针：滑杆当前值与行高。
    var modSliderValue: Float { slider.value }
    var modSliderFrame: CGRect { slider.frame }

    private func refreshValueLabel() {
        valueLabel.text = String(format: "%.0f%%", slider.value * 100)
    }

    @objc private func sliderChanged() {
        refreshValueLabel()
        onPreviewScale?(CGFloat(slider.value))
    }

    @objc private func sliderEnded() {
        // F6：抬起/移出/取消三路都落盘当前滑杆值。
        onCommitScale?(Double(slider.value))
    }

    @objc private func hapticChanged() {
        store.setHapticCursor(hapticSwitch.isOn)
        onSettingsChanged?()
    }

    @objc private func emojiChanged() {
        store.setEmojiChinese(emojiSwitch.isOn)
        onSettingsChanged?()
    }
}

// MARK: - M9 装配

extension ModPanelKind {
    static let keyboardAdjust = ModPanelKind("keyboardAdjust")
}

@MainActor
extension FullKeyboardView {
    func modSetUpKeyboardAdjust() {
        modPanels.factories[.keyboardAdjust] = { [weak self] in
            let panel = KeyboardAdjustSettingsView(palette: self?.palette ?? FullKeyboardPalette(isDark: false))
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onPreviewScale = { [weak self] scale in self?.modPreviewHeightScale(scale) }
            panel.onCommitScale = { [weak self] scale in self?.modCommitHeightScale(scale) }
            panel.onSettingsChanged = { [weak self] in self?.modSyncKeyboardAdjust() }
            return panel
        }
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "keyboardAdjust", title: "键盘调节") { [weak self] in
            [.action(id: "keyboardAdjust-open", title: "键盘高度与震动", detail: "高度系数 70%–130%、光标震动、表情中文", buttonTitle: "打开") {
                self?.modPresentKeyboardAdjustPanel()
            }]
        })
    }

    func modPresentKeyboardAdjustPanel() {
        guard ModSwitch.keyboardAdjust else { return }
        modPresentPanel(.keyboardAdjust)
        if let panel = modPanels.presentedView as? KeyboardAdjustSettingsView {
            panel.apply(palette: palette)
        }
    }
}
