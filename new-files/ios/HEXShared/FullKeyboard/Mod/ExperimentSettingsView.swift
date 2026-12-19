import ObjectiveC
import UIKit

// hex-mod route2 ME: 键盘内实验设置（22 开关 + 主题行 + 2 动作 + 2 晋升行）。
// 严格模式下这是实验开关的事实源入口（写扩展侧镜像）；真 App Group 时
// 经 ExperimentStore 写 suite，与主 App 实验页同一事实源。aiCleanup 为
// 指引行（听写清理在主 App 路径执行，键盘侧无开关可拨，文案明示）。
@MainActor
final class ExperimentSettingsView: UIView, ModLiftPanel {
    var onCollapse: (() -> Void)?
    var modRequiredHeight: CGFloat { 340 }
    var onSettingsChanged: (() -> Void)?
    var onPinyinClearRequested: (() -> Void)?

    private var palette: FullKeyboardPalette
    private let headerLabel = UILabel()
    private let collapseButton = UIButton(type: .system)
    private let scrollView = UIScrollView()
    private var rows: [(view: UIView, height: CGFloat)] = []
    private var switches: [String: UISwitch] = [:]
    private var statusLabels: [String: UILabel] = [:]

    static var rowHeight: CGFloat { 48 * 30 + 160 + 24 }

    init(palette: FullKeyboardPalette) {
        self.palette = palette
        super.init(frame: .zero)
        accessibilityIdentifier = "mod-experiment-settings"
        backgroundColor = palette.backdrop
        headerLabel.text = String(localized: "实验")
        headerLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        headerLabel.textColor = palette.textBase
        addSubview(headerLabel)
        collapseButton.setTitle(String(localized: "收起"), for: .normal)
        collapseButton.titleLabel?.font = .systemFont(ofSize: 14)
        collapseButton.tintColor = palette.actionFill
        collapseButton.accessibilityIdentifier = "mod-exp-collapse"
        collapseButton.addTarget(self, action: #selector(collapseTapped), for: .touchUpInside)
        addSubview(collapseButton)
        scrollView.alwaysBounceVertical = true
        addSubview(scrollView)
        buildRows()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(palette: FullKeyboardPalette) {
        self.palette = palette
        rebuild()
    }

    private func rebuild() {
        for row in rows { row.view.removeFromSuperview() }
        rows = []
        switches = [:]
        statusLabels = [:]
        buildRows()
        setNeedsLayout()
    }

    // MARK: 行构建

    private func buildRows() {
        addSection(String(localized: "听写"))
        addSwitch(id: "multilingual", title: String(localized: "多语言模型（Parakeet）"),
                  subtitle: String(localized: "键盘听写需模型同步到键盘（下方按钮下载）"),
                  get: { MultilingualParakeetSettings().isEnabled },
                  set: { MultilingualParakeetSettings().isEnabled = $0 })
        addModelRow()
        addSwitch(id: "twoLanguage", title: String(localized: "双语言听写"),
                  get: { TwoLanguageDictationSettings().isEnabled },
                  set: { TwoLanguageDictationSettings().isEnabled = $0 })
        addSwitch(id: "voiceIsolation", title: String(localized: "语音隔离"),
                  get: { VoiceIsolationSettings().isEnabled },
                  set: { VoiceIsolationSettings().isEnabled = $0 })
        addGuidance(id: "aiCleanup", title: String(localized: "Apple 智能清理"),
                    subtitle: String(localized: "在主 App 听写后执行；键盘听写不走此步"))
        addSwitch(id: "hinglish", title: String(localized: "Hinglish（印地语拉丁字母）"),
                  get: { HinglishSettings().isEnabled },
                  set: { HinglishSettings().isEnabled = $0 })
        addSwitch(id: "greeklish", title: String(localized: "Greeklish（希腊语拉丁字母）"),
                  get: { GreeklishSettings().isEnabled },
                  set: { GreeklishSettings().isEnabled = $0 })

        addSection(String(localized: "语言"))
        addSwitch(id: "korean", title: String(localized: "韩语键盘（두벌식）"),
                  get: { FullKeyboardSettings().koreanKeyboard },
                  set: { FullKeyboardSettings().koreanKeyboard = $0 })
        addSwitch(id: "pinyin", title: String(localized: "拼音键盘"),
                  get: { FullKeyboardSettings().pinyinKeyboard },
                  set: { FullKeyboardSettings().pinyinKeyboard = $0 })

        addSection(String(localized: "键盘布局"))
        addSwitch(id: "swipeMore", title: String(localized: "更多语言滑行输入"),
                  get: { FullKeyboardSettings().swipeMoreLanguages },
                  set: { FullKeyboardSettings().swipeMoreLanguages = $0 })
        addSwitch(id: "germanSpatial", title: String(localized: "德语空间纠错"),
                  get: { FullKeyboardSettings().germanSpatialAutocorrect },
                  set: { FullKeyboardSettings().germanSpatialAutocorrect = $0 })
        addSwitch(id: "commaPeriod", title: String(localized: "逗号与句号键"),
                  get: { FullKeyboardSettings().commaPeriodKeys },
                  set: { FullKeyboardSettings().commaPeriodKeys = $0 })
        addSwitch(id: "dvorakPunctuation", title: String(localized: "Dvorak 标点键"),
                  get: { FullKeyboardSettings().dvorakPunctuation },
                  set: { FullKeyboardSettings().dvorakPunctuation = $0 })
        addSwitch(id: "quickAccents", title: String(localized: "快速重音"),
                  get: { FullKeyboardSettings().quickAccents },
                  set: { FullKeyboardSettings().quickAccents = $0 })
        addSwitch(id: "emojiLetters", title: String(localized: "表情键下方的 ABC"),
                  get: { FullKeyboardSettings().emojiLettersUnderEmojiKey },
                  set: { FullKeyboardSettings().emojiLettersUnderEmojiKey = $0 })
        addThemeRow()
        addSwitch(id: "joinsUnfolded", title: String(localized: "展开时合并键盘"),
                  get: { FullKeyboardSettings().joinsKeyboardWhenUnfolded },
                  set: { FullKeyboardSettings().joinsKeyboardWhenUnfolded = $0 })
        addSwitch(id: "twoThumb", title: String(localized: "双拇指选择"),
                  get: { FullKeyboardSettings().twoThumbSelection },
                  set: { FullKeyboardSettings().twoThumbSelection = $0 })
        addSwitch(id: "deletesSwiped", title: String(localized: "滑行词逐字删除"),
                  get: { FullKeyboardSettings().deletesSwipedWordsLetterByLetter },
                  set: { FullKeyboardSettings().deletesSwipedWordsLetterByLetter = $0 })
        addSwitch(id: "hideSuggestions", title: String(localized: "隐藏词语建议"),
                  get: { FullKeyboardSettings().hideWordSuggestions },
                  set: { FullKeyboardSettings().hideWordSuggestions = $0 })
        addSwitch(id: "emojiShortcodes", title: String(localized: "表情短代码"),
                  get: { FullKeyboardSettings().emojiShortcodes },
                  set: { FullKeyboardSettings().emojiShortcodes = $0 })

        addSection(String(localized: "打字"))
        addSwitch(id: "adaptiveTouch", title: String(localized: "自适应触摸"),
                  get: { AdaptiveTouchSettings().isEnabled },
                  set: { AdaptiveTouchSettings().isEnabled = $0 })
        addAction(id: "adaptiveReset", title: String(localized: "重置触摸学习")) { [weak self] in
            AdaptiveTouchSettings().requestReset()
            self?.setStatus(id: "adaptiveReset", text: String(localized: "已重置"))
            self?.onSettingsChanged?()
        }
        addSwitch(id: "learnsPerLanguage", title: String(localized: "每种语言单独学习"),
                  get: { TypingJournalSettings().learnsPerLanguage },
                  set: { TypingJournalSettings().learnsPerLanguage = $0 })
        addAction(id: "pinyinClear", title: String(localized: "清除拼音学习")) { [weak self] in
            self?.onPinyinClearRequested?()
            self?.setStatus(id: "pinyinClear", text: String(localized: "已清除"))
        }

        addSection(String(localized: "键盘（已晋升）"))
        addSwitch(id: "swipeTyping", title: String(localized: "滑行输入"),
                  get: { FullKeyboardSettings().swipeTyping },
                  set: { FullKeyboardSettings().swipeTyping = $0 })
        addSwitch(id: "numberRow", title: String(localized: "数字行"),
                  get: { FullKeyboardSettings().numberRow },
                  set: { FullKeyboardSettings().numberRow = $0 })
    }

    private func addSection(_ title: String) {
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = palette.textMuted
        scrollView.addSubview(label)
        rows.append((label, 32))
    }

    private func addSwitch(id: String, title: String, subtitle: String? = nil,
                           get: @escaping () -> Bool, set: @escaping (Bool) -> Void) {
        let container = UIView()
        container.accessibilityIdentifier = "mod-exp-\(id)"
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 15)
        label.textColor = palette.textBase
        label.numberOfLines = subtitle == nil ? 1 : 2
        if let subtitle {
            let text = NSMutableAttributedString(
                string: title + "\n",
                attributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: palette.textBase])
            text.append(NSAttributedString(
                string: subtitle,
                attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: palette.textMuted]))
            label.attributedText = text
        }
        container.addSubview(label)
        let toggle = UISwitch()
        toggle.isOn = get()
        toggle.accessibilityIdentifier = "mod-exp-switch-\(id)"
        toggle.addTarget(self, action: #selector(switchChanged(_:)), for: .valueChanged)
        toggle.tag = rows.count
        container.addSubview(toggle)
        switches[id] = toggle
        switchSetters[id] = set
        scrollView.addSubview(container)
        rows.append((container, 48))
    }

    private var switchSetters: [String: (Bool) -> Void] = [:]
    private var actionHandlers: [String: () -> Void] = [:]

    private func addGuidance(id: String, title: String, subtitle: String) {
        let container = UIView()
        container.accessibilityIdentifier = "mod-exp-\(id)"
        let label = UILabel()
        let text = NSMutableAttributedString(
            string: title + "\n",
            attributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: palette.textBase])
        text.append(NSAttributedString(
            string: subtitle,
            attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: palette.textMuted]))
        label.attributedText = text
        label.numberOfLines = 2
        container.addSubview(label)
        scrollView.addSubview(container)
        rows.append((container, 48))
    }

    private func addAction(id: String, title: String, handler: @escaping () -> Void) {
        let container = UIView()
        container.accessibilityIdentifier = "mod-exp-\(id)"
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15)
        button.tintColor = palette.actionFill
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = "mod-exp-action-\(id)"
        button.addTarget(self, action: #selector(actionTapped(_:)), for: .touchUpInside)
        container.addSubview(button)
        let status = UILabel()
        status.font = .systemFont(ofSize: 13)
        status.textColor = palette.textMuted
        status.textAlignment = .right
        container.addSubview(status)
        statusLabels[id] = status
        actionHandlers[id] = handler
        button.tag = rows.count
        scrollView.addSubview(container)
        rows.append((container, 48))
    }

    private func addModelRow() {
        let container = UIView()
        container.accessibilityIdentifier = "mod-exp-model"
        let label = UILabel()
        label.font = .systemFont(ofSize: 13)
        label.textColor = palette.textMuted
        label.numberOfLines = 2
        label.text = modelStatusText()
        label.accessibilityIdentifier = "mod-exp-model-status"
        container.addSubview(label)
        statusLabels["model"] = label
        let button = UIButton(type: .system)
        button.setTitle(String(localized: "下载模型到键盘"), for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        button.tintColor = palette.actionFill
        button.accessibilityIdentifier = "mod-exp-model-download"
        button.addTarget(self, action: #selector(modelDownloadTapped), for: .touchUpInside)
        container.addSubview(button)
        scrollView.addSubview(container)
        rows.append((container, 48))
    }

    private func addThemeRow() {
        let themes = ThemeSettingsView(palette: palette)
        themes.modEmbedded = true
        themes.onThemeChosen = { [weak self] in
            // 与 ME 委托同一事实源：主题行同时写实验镜像键。
            FullKeyboardSettings().keyboardThemesEnabled = ThemeMirrorStore.shared.enabled
            FullKeyboardSettings().keyboardTheme = ThemeMirrorStore.shared.theme
            self?.onSettingsChanged?()
        }
        scrollView.addSubview(themes)
        rows.append((themes, ThemeSettingsView.rowHeight))
    }

    private func modelStatusText() -> String {
        let ultraReady = SpeechModelStore.isComplete(SpeechModelStore.parakeetUltra)
        let v2Ready = SpeechModelStore.isComplete(SpeechModelStore.parakeetV2)
        if MultilingualParakeetSettings().isEnabled {
            return ultraReady
                ? String(localized: "多语言模型已在键盘内")
                : String(localized: "多语言模型不在键盘内，键盘听写暂走系统识别")
        }
        return v2Ready
            ? String(localized: "键盘语音模型已就绪")
            : String(localized: "键盘语音模型未下载，键盘听写走系统识别")
    }

    private func setStatus(id: String, text: String) {
        statusLabels[id]?.text = text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin: CGFloat = 16
        let width = bounds.width - margin * 2
        headerLabel.frame = CGRect(x: margin, y: 0, width: width - 64, height: 44)
        collapseButton.frame = CGRect(x: margin + width - 64, y: 0, width: 64, height: 44)
        scrollView.frame = CGRect(x: 0, y: 44, width: bounds.width, height: max(0, bounds.height - 44))
        var y: CGFloat = 0
        for row in rows {
            row.view.frame = CGRect(x: margin, y: y, width: width, height: row.height)
            layoutRow(row.view)
            y += row.height
        }
        scrollView.contentSize = CGSize(width: bounds.width, height: y + 8)
    }

    @objc private func collapseTapped() { onCollapse?() }

    /// 门禁探针：滚动内容高与视口高（末行可达性断言）。
    var modScrollContentHeight: CGFloat { scrollView.contentSize.height }
    var modScrollViewportHeight: CGFloat { scrollView.bounds.height }

    private func layoutRow(_ view: UIView) {
        for sub in view.subviews {
            if let toggle = sub as? UISwitch {
                toggle.frame = CGRect(x: view.bounds.width - 52, y: (view.bounds.height - 31) / 2, width: 52, height: 31)
            } else if let button = sub as? UIButton {
                if button.accessibilityIdentifier == "mod-exp-model-download" {
                    button.frame = CGRect(x: view.bounds.width - 140, y: 2, width: 140, height: 44)
                } else {
                    button.frame = CGRect(x: 0, y: 0, width: view.bounds.width - 90, height: view.bounds.height)
                }
            } else if let label = sub as? UILabel {
                if label.accessibilityIdentifier == "mod-exp-model-status" {
                    label.frame = CGRect(x: 0, y: 0, width: view.bounds.width - 148, height: view.bounds.height)
                } else if label.textAlignment == .right {
                    label.frame = CGRect(x: view.bounds.width - 90, y: 0, width: 90, height: view.bounds.height)
                } else {
                    label.frame = CGRect(x: 0, y: 0, width: view.bounds.width - 60, height: view.bounds.height)
                }
            }
        }
    }

    /// 门禁探针：某开关当前值与行数。
    func modSwitchValue(id: String) -> Bool? { switches[id]?.isOn }
    var modRowCount: Int { rows.count }

    @objc private func switchChanged(_ sender: UISwitch) {
        guard let id = switches.first(where: { $0.value === sender })?.key,
              let set = switchSetters[id] else { return }
        set(sender.isOn)
        if id == "multilingual" {
            statusLabels["model"]?.text = modelStatusText()
        }
        onSettingsChanged?()
    }

    @objc private func actionTapped(_ sender: UIButton) {
        guard let id = sender.accessibilityIdentifier?.replacingOccurrences(of: "mod-exp-action-", with: "") else { return }
        actionHandlers[id]?()
    }

    @objc private func modelDownloadTapped() {
        guard KeyboardModelChannel.isRegistered else {
            statusLabels["model"]?.text = String(localized: "下载通道未就绪，请重开键盘")
            return
        }
        statusLabels["model"]?.text = String(localized: "下载中…（需 Wi-Fi 与完全访问）")
        KeyboardModelChannel.requestDownload(multilingual: MultilingualParakeetSettings().isEnabled)
    }
}

// MARK: - 拼音学习清除接线（FullKeyboardView 扩展）

extension FullKeyboardView {
    private static var pinyinClearKey: UInt8 = 0

    /// VC 注册的拼音学习清除动作（releaseSession + 删 userdb，见 HEXKeyboard）。
    var modOnPinyinClearRequested: (() -> Void)? {
        get { objc_getAssociatedObject(self, &Self.pinyinClearKey) as? () -> Void }
        set { objc_setAssociatedObject(self, &Self.pinyinClearKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }
}

// MARK: - ME 装配

extension ModPanelKind {
    static let experiments = ModPanelKind("experiments")
}

@MainActor
extension FullKeyboardView {
    func modSetUpExperiments() {
        modPanels.factories[.experiments] = { [weak self] in
            let panel = ExperimentSettingsView(palette: self?.palette ?? FullKeyboardPalette(isDark: false))
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onSettingsChanged = { [weak self] in self?.syncSettings() }
            panel.onPinyinClearRequested = { [weak self] in self?.modOnPinyinClearRequested?() }
            return panel
        }
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "experiments", title: "实验") { [weak self] in
            [.action(id: "experiments-open", title: "实验开关", detail: "22 个实验开关，键盘侧生效", buttonTitle: "打开") {
                self?.modPresentExperimentsPanel()
            }]
        })
    }

    func modPresentExperimentsPanel() {
        guard ModSwitch.experimentMirror else { return }
        modPresentPanel(.experiments)
        if let panel = modPanels.presentedView as? ExperimentSettingsView {
            panel.apply(palette: palette)
        }
    }
}
