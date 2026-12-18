import UIKit

// hex-mod v2: 可定制工具栏（微信输入法形态）。工具分两层：最多 4 个固定在
// 工具栏上，其余收进「更多」展开面板。固定集合与顺序存键盘扩展自己的容器
// （Library/ToolbarTools.json），不依赖 App Group。键盘内「键盘设置」面板
// 同时承载主题、双行候选、语音翻译、布局、震动、实验室、跨屏与状态设置，
// 全部键盘侧存储、即时生效（企业签名下主 App 设置进不了键盘）。
@MainActor
enum ToolbarTool: String, CaseIterable {
    case clipboard
    case translate
    case calculator
    case theme
    case dualRow
    case voiceTranslate
    case sendToPC
    case settings
    case hideKeyboard

    var title: String {
        switch self {
        case .clipboard: return String(localized: "剪贴板历史")
        case .translate: return String(localized: "离线翻译")
        case .calculator: return String(localized: "计算器")
        case .theme: return String(localized: "切换主题")
        case .dualRow: return String(localized: "双行候选")
        case .voiceTranslate: return String(localized: "语音翻译")
        case .sendToPC: return String(localized: "发送到电脑")
        case .settings: return String(localized: "键盘设置")
        case .hideKeyboard: return String(localized: "收起键盘")
        }
    }

    var symbolName: String {
        switch self {
        case .clipboard: return "list.clipboard"
        case .translate: return "character.bubble"
        case .calculator: return "plus.forwardslash.minus"
        case .theme: return "paintpalette"
        case .dualRow: return "text.justify"
        case .voiceTranslate: return "mic"
        case .sendToPC: return "desktopcomputer"
        case .settings: return "gearshape"
        case .hideKeyboard: return "keyboard.chevron.compact.down"
        }
    }

    /// 剪贴板读取与联网发送需要完全访问；其余工具不需要。
    var needsFullAccess: Bool { self == .clipboard || self == .sendToPC }

    /// 开关型工具在展开面板里显示的状态文案（无状态时为 nil）。
    var stateText: String? {
        switch self {
        case .dualRow:
            return BilingualSettingsStore.shared.enabled
                ? String(localized: "已开启") : String(localized: "已关闭")
        case .voiceTranslate:
            return DictationTranslationSettings().isEnabled
                ? String(localized: "已开启") : String(localized: "已关闭")
        case .theme:
            return KeyboardThemeStore.shared.effectiveTheme.name
        case .settings:
            return String(localized: "全部设置")
        default:
            return nil
        }
    }
}

@MainActor
final class ToolbarToolStore {
    static let shared = ToolbarToolStore()
    static let maxPinned = 4

    private struct File: Codable {
        var order: [String] = ToolbarTool.allCases.map(\.rawValue)
        var pinned: [String]?
        // v1 的启用列表（迁移用）：取前 maxPinned 个转为固定项。
        var enabled: [String]?
        var idleShowsToolbar: Bool = true
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ToolbarTools.json")
    }

    /// 按保存顺序排列的全部工具（新工具自动补到末尾）。
    var orderedTools: [ToolbarTool] {
        loadIfNeeded()
        var tools = file.order.compactMap(ToolbarTool.init(rawValue:))
        for tool in ToolbarTool.allCases where !tools.contains(tool) { tools.append(tool) }
        return tools
    }

    /// 固定在工具栏上的工具（按 orderedTools 顺序，最多 maxPinned 个）。
    var pinnedTools: [ToolbarTool] {
        loadIfNeeded()
        let pinned = Set(file.pinned ?? [])
        return orderedTools.filter { pinned.contains($0.rawValue) }
    }

    func isPinned(_ tool: ToolbarTool) -> Bool {
        pinnedTools.contains(tool)
    }

    /// 工具栏上实际显示的工具（已固定且满足权限条件）。
    func visibleTools(hasFullAccess: Bool) -> [ToolbarTool] {
        pinnedTools.filter { !$0.needsFullAccess || hasFullAccess }
    }

    /// 展开面板里的工具（未固定且满足权限条件）。
    func expandTools(hasFullAccess: Bool) -> [ToolbarTool] {
        orderedTools.filter { !isPinned($0) && (!$0.needsFullAccess || hasFullAccess) }
    }

    func hasUnpinnedTools(hasFullAccess: Bool) -> Bool {
        !expandTools(hasFullAccess: hasFullAccess).isEmpty
    }

    /// 固定/取消固定。固定已满时返回 false（不改动）。
    @discardableResult
    func togglePin(_ tool: ToolbarTool) -> Bool {
        loadIfNeeded()
        var pinned = file.pinned ?? []
        if pinned.contains(tool.rawValue) {
            pinned.removeAll { $0 == tool.rawValue }
        } else {
            guard pinnedTools.count < Self.maxPinned else { return false }
            pinned.append(tool.rawValue)
        }
        file.pinned = pinned
        save()
        return true
    }

    func move(from source: Int, to destination: Int) {
        var tools = orderedTools
        guard tools.indices.contains(source), tools.indices.contains(destination), source != destination else { return }
        let tool = tools.remove(at: source)
        tools.insert(tool, at: destination)
        file.order = tools.map(\.rawValue)
        save()
    }

    var idleShowsToolbar: Bool {
        loadIfNeeded()
        return file.idleShowsToolbar
    }

    func setIdleShowsToolbar(_ value: Bool) {
        loadIfNeeded()
        file.idleShowsToolbar = value
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else {
            file.pinned = [ToolbarTool.clipboard, .translate, .calculator, .settings].map(\.rawValue)
            return
        }
        file = decoded
        if file.pinned == nil {
            // v1 迁移：启用列表的前 maxPinned 个转为固定项。
            let legacy = (file.enabled ?? ToolbarTool.allCases.map(\.rawValue))
                .compactMap(ToolbarTool.init(rawValue:))
            file.pinned = Array(legacy.prefix(Self.maxPinned)).map(\.rawValue)
            if file.pinned?.isEmpty == true {
                file.pinned = [ToolbarTool.clipboard, .translate, .calculator, .settings].map(\.rawValue)
            }
        }
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// hex-mod v2: 键盘设置面板（原工具栏编辑面板升级）。列表勾选固定工具、
// 拖动排序；主题/翻译/布局/震动/实验室/跨屏/状态全部键盘侧即时生效。
extension NSLayoutConstraint {
    func withPriority(_ value: Float) -> NSLayoutConstraint {
        priority = UILayoutPriority(value)
        return self
    }
}

@MainActor
final class ToolbarEditPanelView: UIView, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?
    var hasFullAccess: Bool

    private var style = PanelStyle.current()
    private let titleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let hintLabel = UILabel()
    private let table = UITableView(frame: .zero, style: .plain)
    private var tools: [ToolbarTool] = []

    private static let labKeys = [
        KeyboardLocalSettings.Key.keyboardThemes,
        KeyboardLocalSettings.Key.swipeTyping,
        KeyboardLocalSettings.Key.twoThumbSelection,
        KeyboardLocalSettings.Key.quickAccents,
        KeyboardLocalSettings.Key.commaPeriodKeys,
        KeyboardLocalSettings.Key.dvorakPunctuation,
        KeyboardLocalSettings.Key.emojiShortcodes,
        KeyboardLocalSettings.Key.hideWordSuggestions,
        KeyboardLocalSettings.Key.numberRow,
    ]

    init(hasFullAccess: Bool = false) {
        self.hasFullAccess = hasFullAccess
        super.init(frame: .zero)
        setup()
    }

    override init(frame: CGRect) {
        self.hasFullAccess = false
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        titleLabel.text = String(localized: "键盘设置")
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        doneButton.setTitle(String(localized: "完成"), for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(doneButton)

        hintLabel.text = String(localized: "所有设置保存在键盘内，改动即时生效。")
        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.numberOfLines = 0
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hintLabel)

        table.dataSource = self
        table.delegate = self
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 54
        table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        table.isEditing = true
        table.allowsSelectionDuringEditing = true
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            doneButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            doneButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            hintLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            table.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 6),
            // hex-mod v3: 展开宽屏时内容区放宽并居中（上限 680），不再窄列贴边。
            table.centerXAnchor.constraint(equalTo: centerXAnchor),
            table.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            table.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            table.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            table.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 1).withPriority(750),
            table.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyStyle()
        reload()
    }

    private func applyStyle() {
        style = PanelStyle.current()
        backgroundColor = style.background
        table.backgroundColor = style.background
        table.separatorColor = style.separator
        titleLabel.textColor = style.text
        hintLabel.textColor = style.secondaryText
        doneButton.tintColor = style.accent
    }

    func reload() {
        tools = ToolbarToolStore.shared.orderedTools
        table.reloadData()
    }

    @objc private func doneTapped() { onClose?() }

    // MARK: - Sections

    func numberOfSections(in tableView: UITableView) -> Int { 8 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return tools.count
        case 1: return KeyboardTheme.allCases.count
        case 2: return 4
        case 3: return 4
        case 4: return 2
        case 5: return Self.labKeys.count
        case 6: return 5
        default: return 3
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let titles = [
            String(localized: "工具栏（点按固定，拖动排序）"),
            String(localized: "主题"),
            String(localized: "翻译与双行候选"),
            String(localized: "键盘布局"),
            String(localized: "震动"),
            String(localized: "实验室"),
            String(localized: "跨屏传输"),
            String(localized: "状态与剪贴板"),
        ]
        let view = UIView()
        view.backgroundColor = style.background
        let label = UILabel()
        label.text = titles[section]
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = style.secondaryText
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])
        return view
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 32 }

    // hex-mod v3: 行高下限与原版设置列表一致，避免挤压。
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        max(52, UITableView.automaticDimension)
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 0 else { return nil }
        let view = UIView()
        view.backgroundColor = style.background
        let label = UILabel()
        label.text = String(localized: "最多固定 4 个到工具栏，未固定的收在工具栏「更多」里。")
        label.font = .systemFont(ofSize: 11)
        label.textColor = style.secondaryText
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])
        return view
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 0 ? 34 : 0
    }

    // MARK: - Cells

    private func baseContent(_ cell: UITableViewCell, text: String, secondary: String? = nil, symbol: String? = nil) -> UIListContentConfiguration {
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.editingAccessoryType = .none
        cell.selectionStyle = .none
        cell.backgroundColor = style.background
        var content = cell.defaultContentConfiguration()
        content.text = text
        content.secondaryText = secondary
        if let symbol { content.image = UIImage(systemName: symbol) }
        content.textProperties.color = style.text
        content.textProperties.font = .systemFont(ofSize: 16)
        content.secondaryTextProperties.color = style.secondaryText
        content.secondaryTextProperties.font = .systemFont(ofSize: 13)
        content.imageProperties.tintColor = style.accent
        return content
    }

    private func switchAccessory(isOn: Bool, tag: Int, action: Selector) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.tag = tag
        toggle.onTintColor = style.accent
        toggle.addTarget(self, action: action, for: .valueChanged)
        return toggle
    }

    private func segmentedAccessory(items: [String], selected: Int, action: Selector) -> UISegmentedControl {
        let segmented = UISegmentedControl(items: items)
        segmented.selectedSegmentIndex = selected
        segmented.selectedSegmentTintColor = style.accent
        segmented.addTarget(self, action: action, for: .valueChanged)
        segmented.sizeToFit()
        return segmented
    }

    private func menuAccessory(title: String, children: [UIMenuElement]) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 14)
        button.tintColor = style.accent
        button.menu = UIMenu(children: children)
        button.showsMenuAsPrimaryAction = true
        button.sizeToFit()
        return button
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        switch indexPath.section {
        case 0: return toolCell(cell, row: indexPath.row)
        case 1: return themeCell(cell, row: indexPath.row)
        case 2: return translationCell(cell, row: indexPath.row)
        case 3: return layoutCell(cell, row: indexPath.row)
        case 4: return hapticsCell(cell, row: indexPath.row)
        case 5: return labCell(cell, row: indexPath.row)
        case 6: return crossDeviceCell(cell, row: indexPath.row)
        default: return statusCell(cell, row: indexPath.row)
        }
    }

    private func toolCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let tool = tools[row]
        let pinned = ToolbarToolStore.shared.isPinned(tool)
        var content = baseContent(
            cell,
            text: tool.title,
            secondary: pinned ? String(localized: "已固定到工具栏") : String(localized: "在展开面板"),
            symbol: tool.symbolName
        )
        content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        cell.contentConfiguration = content
        cell.selectionStyle = .default
        cell.accessoryType = pinned ? .checkmark : .none
        cell.editingAccessoryType = pinned ? .checkmark : .none
        cell.tintColor = style.accent
        return cell
    }

    private func themeCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let theme = KeyboardTheme.allCases[row]
        var content = baseContent(
            cell,
            text: theme.name,
            secondary: theme.colors == nil
                ? String(localized: "跟随系统外观")
                : String(localized: "只改变按键颜色，底色不变")
        )
        content.image = Self.swatchImage(theme: theme)
        content.imageProperties.cornerRadius = 8
        cell.contentConfiguration = content
        cell.selectionStyle = .default
        let selected = KeyboardThemeStore.shared.effectiveTheme == theme
        cell.accessoryType = selected ? .checkmark : .none
        cell.editingAccessoryType = selected ? .checkmark : .none
        cell.tintColor = style.accent
        return cell
    }

    private static func swatchImage(theme: KeyboardTheme) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        return UIGraphicsImageRenderer(size: size).image { context in
            let rect = CGRect(origin: .zero, size: size)
            (theme.colors?.background ?? UIColor.secondarySystemBackground).setFill()
            context.fill(rect)
            (theme.colors?.keyFill ?? UIColor.label).setFill()
            context.fill(rect.insetBy(dx: 6, dy: 9))
        }
    }

    private func translationCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let bilingual = BilingualSettingsStore.shared
        switch row {
        case 0:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "双行候选"),
                secondary: String(localized: "候选下显示译文，点译文上屏"),
                symbol: "text.justify"
            )
            cell.accessoryView = switchAccessory(isOn: bilingual.enabled, tag: row, action: #selector(bilingualToggled(_:)))
        case 1:
            cell.contentConfiguration = baseContent(cell, text: String(localized: "双行候选语言"))
            let current = bilingual.targetLanguage
            cell.accessoryView = menuAccessory(
                title: BilingualSettingsStore.languages.first { $0.code == current }?.name ?? current,
                children: BilingualSettingsStore.languages.map { language in
                    UIAction(title: language.name, state: language.code == current ? .on : .off) { [weak self] _ in
                        BilingualSettingsStore.shared.setTargetLanguage(language.code)
                        self?.reload()
                        self?.onChange?()
                    }
                }
            )
        case 2:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "语音翻译"),
                secondary: String(localized: "说中文直接上屏译文（原版方式）"),
                symbol: "mic"
            )
            cell.accessoryView = switchAccessory(
                isOn: DictationTranslationSettings().isEnabled,
                tag: row,
                action: #selector(voiceTranslateToggled(_:))
            )
        default:
            cell.contentConfiguration = baseContent(cell, text: String(localized: "语音翻译语言"))
            let codes = ["en", "ja", "ko", "fr", "de", "es", "zh"]
            let current = DictationTranslationSettings().targetLanguage
            cell.accessoryView = menuAccessory(
                title: TranslationPasteChoice.name(of: current),
                children: codes.map { code in
                    UIAction(title: TranslationPasteChoice.name(of: code), state: code == current ? .on : .off) { [weak self] _ in
                        var settings = DictationTranslationSettings()
                        settings.targetLanguage = code
                        self?.reload()
                        self?.onChange?()
                    }
                }
            )
        }
        return cell
    }

    private func layoutCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let fold = FoldLayoutSettingsStore.shared
        switch row {
        case 0:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "展开时合并键盘"),
                secondary: String(localized: "iPhone Duo 展开时左右半区合并为整块键盘")
            )
            cell.accessoryView = switchAccessory(
                isOn: FullKeyboardSettings().joinsKeyboardWhenUnfolded,
                tag: row,
                action: #selector(joinsKeyboardToggled(_:))
            )
        case 1:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "折叠自动切换"),
                secondary: String(localized: "折叠用九宫格，展开用全键盘")
            )
            cell.accessoryView = switchAccessory(isOn: fold.autoSwitch, tag: row, action: #selector(foldAutoToggled(_:)))
        case 2:
            cell.contentConfiguration = baseContent(cell, text: String(localized: "布局锁定"))
            cell.accessoryView = segmentedAccessory(
                items: FoldLayoutSettingsStore.Lock.allCases.map(\.title),
                selected: FoldLayoutSettingsStore.Lock.allCases.firstIndex(of: fold.lock) ?? 0,
                action: #selector(foldLockChanged(_:))
            )
        default:
            cell.contentConfiguration = baseContent(cell, text: String(localized: "折叠宽度阈值"))
            let label = UILabel()
            label.text = "\(Int(fold.widthThreshold))pt"
            label.font = .systemFont(ofSize: 13)
            label.textColor = style.secondaryText
            let stepper = UIStepper()
            stepper.minimumValue = 440
            stepper.maximumValue = 680
            stepper.stepValue = 20
            stepper.value = Double(fold.widthThreshold)
            stepper.addTarget(self, action: #selector(foldThresholdChanged(_:)), for: .valueChanged)
            let stack = UIStackView(arrangedSubviews: [label, stepper])
            stack.axis = .horizontal
            stack.spacing = 10
            stack.alignment = .center
            stack.frame = CGRect(x: 0, y: 0, width: 150, height: 32)
            cell.accessoryView = stack
        }
        return cell
    }

    private func hapticsCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let settings = FullKeyboardSettings()
        if row == 0 {
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "按键震动"),
                secondary: String(localized: "按键与光标移动的触感反馈")
            )
            cell.accessoryView = switchAccessory(isOn: settings.haptics, tag: row, action: #selector(hapticsToggled(_:)))
        } else {
            cell.contentConfiguration = baseContent(cell, text: String(localized: "震动强度"))
            let selected: Int
            if !settings.haptics {
                selected = 0
            } else {
                switch settings.hapticStrength {
                case .light: selected = 1
                case .medium: selected = 2
                case .strong: selected = 3
                }
            }
            cell.accessoryView = segmentedAccessory(
                items: [String(localized: "关"), String(localized: "弱"), String(localized: "中"), String(localized: "强")],
                selected: selected,
                action: #selector(hapticStrengthChanged(_:))
            )
        }
        return cell
    }

    private func labCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let settings = FullKeyboardSettings()
        let titles = [
            String(localized: "键盘主题"),
            String(localized: "滑行输入"),
            String(localized: "双指选区"),
            String(localized: "快捷重音"),
            String(localized: "逗号句号键"),
            String(localized: "Dvorak 标点"),
            String(localized: "表情短代码"),
            String(localized: "隐藏候选词"),
            String(localized: "数字行"),
        ]
        let values = [
            settings.keyboardThemesEnabled,
            settings.swipeTyping,
            settings.twoThumbSelection,
            settings.quickAccents,
            settings.commaPeriodKeys,
            settings.dvorakPunctuation,
            settings.emojiShortcodes,
            settings.hideWordSuggestions,
            settings.numberRow,
        ]
        cell.contentConfiguration = baseContent(cell, text: titles[row])
        cell.accessoryView = switchAccessory(isOn: values[row], tag: row, action: #selector(labToggled(_:)))
        return cell
    }

    private func crossDeviceCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let store = CrossDeviceSettingsStore.shared
        switch row {
        case 0:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "传输模式"),
                secondary: String(localized: "局域网直连零服务器；远程中继需手动开启")
            )
            cell.accessoryView = segmentedAccessory(
                items: CrossDeviceSettingsStore.Mode.allCases.map(\.title),
                selected: CrossDeviceSettingsStore.Mode.allCases.firstIndex(of: store.mode) ?? 0,
                action: #selector(crossModeChanged(_:))
            )
        case 1, 2, 3:
            let titles = [String(localized: "电脑地址"), String(localized: "令牌"), String(localized: "中继地址")]
            let values = [store.pcAddress, store.token, store.relayURL]
            let placeholders = ["192.168.1.10", String(localized: "电脑端程序显示的令牌"), "https://sr.xolny.com/relay-…"]
            cell.contentConfiguration = baseContent(cell, text: titles[row - 1])
            let field = UITextField(frame: CGRect(x: 0, y: 0, width: 170, height: 32))
            field.text = values[row - 1]
            field.placeholder = placeholders[row - 1]
            field.font = .systemFont(ofSize: 13)
            field.textColor = style.text
            field.textAlignment = .right
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.tag = row
            field.delegate = self
            field.addTarget(self, action: #selector(crossFieldEnded(_:)), for: .editingDidEnd)
            cell.accessoryView = field
        default:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "跨屏模式"),
                secondary: String(localized: "上屏文本自动同步到电脑"),
                symbol: "desktopcomputer"
            )
            cell.accessoryView = switchAccessory(isOn: store.autoSend, tag: row, action: #selector(crossAutoSendToggled(_:)))
        }
        return cell
    }

    private func statusCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        switch row {
        case 0:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "完全访问"),
                secondary: hasFullAccess
                    ? String(localized: "已开启")
                    : String(localized: "未开启：剪贴板与跨屏发送需要完全访问")
            )
            cell.accessoryType = hasFullAccess ? .checkmark : .none
            cell.editingAccessoryType = hasFullAccess ? .checkmark : .none
            cell.tintColor = style.accent
        case 1:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "验证码置顶"),
                secondary: String(localized: "复制验证码后在工具栏置顶，点按填入")
            )
            cell.accessoryView = switchAccessory(
                isOn: KeyboardLocalSettings.bool(forKey: KeyboardLocalSettings.Key.verificationCodeChip) ?? true,
                tag: row,
                action: #selector(codeChipToggled(_:))
            )
        default:
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "空闲时显示"),
                secondary: String(localized: "未输入时候选行显示工具栏或留白")
            )
            cell.accessoryView = segmentedAccessory(
                items: [String(localized: "工具栏"), String(localized: "留白")],
                selected: ToolbarToolStore.shared.idleShowsToolbar ? 0 : 1,
                action: #selector(idleModeChanged(_:))
            )
        }
        return cell
    }

    // MARK: - Reorder & selection

    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 0
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        .none
    }

    func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        false
    }

    func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        proposedDestinationIndexPath.section == 0 ? proposedDestinationIndexPath : sourceIndexPath
    }

    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        ToolbarToolStore.shared.move(from: sourceIndexPath.row, to: destinationIndexPath.row)
        tools = ToolbarToolStore.shared.orderedTools
        onChange?()
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        switch indexPath.section {
        case 0:
            let tool = tools[indexPath.row]
            if ToolbarToolStore.shared.togglePin(tool) {
                hintLabel.text = String(localized: "所有设置保存在键盘内，改动即时生效。")
                reload()
                onChange?()
            } else {
                hintLabel.text = String(localized: "最多固定 4 个到工具栏，先取消一个再固定。")
            }
        case 1:
            KeyboardThemeStore.shared.select(KeyboardTheme.allCases[indexPath.row])
            applyStyle()
            reload()
            onChange?()
        default:
            break
        }
    }

    // MARK: - Actions

    @objc private func bilingualToggled(_ sender: UISwitch) {
        BilingualSettingsStore.shared.setEnabled(sender.isOn)
        onChange?()
    }

    @objc private func voiceTranslateToggled(_ sender: UISwitch) {
        var settings = DictationTranslationSettings()
        settings.isEnabled = sender.isOn
        onChange?()
    }

    @objc private func joinsKeyboardToggled(_ sender: UISwitch) {
        KeyboardLocalSettings.setBool(sender.isOn, forKey: KeyboardLocalSettings.Key.joinsKeyboard)
        onChange?()
    }

    @objc private func foldAutoToggled(_ sender: UISwitch) {
        FoldLayoutSettingsStore.shared.setAutoSwitch(sender.isOn)
        onChange?()
    }

    @objc private func foldLockChanged(_ sender: UISegmentedControl) {
        let locks = FoldLayoutSettingsStore.Lock.allCases
        guard locks.indices.contains(sender.selectedSegmentIndex) else { return }
        FoldLayoutSettingsStore.shared.setLock(locks[sender.selectedSegmentIndex])
        onChange?()
    }

    @objc private func foldThresholdChanged(_ sender: UIStepper) {
        FoldLayoutSettingsStore.shared.setWidthThreshold(CGFloat(sender.value))
        reload()
        onChange?()
    }

    @objc private func hapticsToggled(_ sender: UISwitch) {
        KeyboardLocalSettings.setBool(sender.isOn, forKey: KeyboardLocalSettings.Key.haptics)
        reload()
        onChange?()
    }

    @objc private func hapticStrengthChanged(_ sender: UISegmentedControl) {
        switch sender.selectedSegmentIndex {
        case 0:
            KeyboardLocalSettings.setBool(false, forKey: KeyboardLocalSettings.Key.haptics)
        case 1:
            KeyboardLocalSettings.setBool(true, forKey: KeyboardLocalSettings.Key.haptics)
            KeyboardLocalSettings.setString(KeyHapticStrength.light.rawValue, forKey: KeyboardLocalSettings.Key.hapticStrength)
        case 2:
            KeyboardLocalSettings.setBool(true, forKey: KeyboardLocalSettings.Key.haptics)
            KeyboardLocalSettings.setString(KeyHapticStrength.medium.rawValue, forKey: KeyboardLocalSettings.Key.hapticStrength)
        default:
            KeyboardLocalSettings.setBool(true, forKey: KeyboardLocalSettings.Key.haptics)
            KeyboardLocalSettings.setString(KeyHapticStrength.strong.rawValue, forKey: KeyboardLocalSettings.Key.hapticStrength)
        }
        reload()
        onChange?()
    }

    @objc private func labToggled(_ sender: UISwitch) {
        guard Self.labKeys.indices.contains(sender.tag) else { return }
        KeyboardLocalSettings.setBool(sender.isOn, forKey: Self.labKeys[sender.tag])
        onChange?()
    }

    @objc private func crossModeChanged(_ sender: UISegmentedControl) {
        let modes = CrossDeviceSettingsStore.Mode.allCases
        guard modes.indices.contains(sender.selectedSegmentIndex) else { return }
        CrossDeviceSettingsStore.shared.setMode(modes[sender.selectedSegmentIndex])
        onChange?()
    }

    @objc private func crossFieldEnded(_ sender: UITextField) {
        let value = (sender.text ?? "").trimmingCharacters(in: .whitespaces)
        switch sender.tag {
        case 1: CrossDeviceSettingsStore.shared.setPCAddress(value)
        case 2: CrossDeviceSettingsStore.shared.setToken(value)
        default: CrossDeviceSettingsStore.shared.setRelayURL(value)
        }
        onChange?()
    }

    @objc private func crossAutoSendToggled(_ sender: UISwitch) {
        CrossDeviceSettingsStore.shared.setAutoSend(sender.isOn)
        onChange?()
    }

    @objc private func codeChipToggled(_ sender: UISwitch) {
        KeyboardLocalSettings.setBool(sender.isOn, forKey: KeyboardLocalSettings.Key.verificationCodeChip)
        onChange?()
    }

    @objc private func idleModeChanged(_ sender: UISegmentedControl) {
        ToolbarToolStore.shared.setIdleShowsToolbar(sender.selectedSegmentIndex == 0)
        onChange?()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

// hex-mod v2: 「更多」展开面板——未固定到工具栏的工具以四列网格呈现，
// 开关型工具带状态文案；配色跟随当前主题。
@MainActor
final class ToolExpandPanelView: UIView {
    var onToolAction: ((ToolbarTool) -> Void)?
    var onClose: (() -> Void)?

    private var style = PanelStyle.current()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var currentTools: [ToolbarTool] = []
    private let hasFullAccess: Bool

    init(hasFullAccess: Bool = false) {
        self.hasFullAccess = hasFullAccess
        super.init(frame: .zero)
        setup()
    }

    override init(frame: CGRect) {
        self.hasFullAccess = false
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        backgroundColor = style.background

        let title = UILabel()
        title.text = String(localized: "更多工具")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = style.text
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.tintColor = style.accent
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        done.translatesAutoresizingMaskIntoConstraints = false
        addSubview(done)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            done.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            scrollView.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -12),
        ])
        refresh()
    }

    func refresh() {
        style = PanelStyle.current()
        backgroundColor = style.background
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        currentTools = ToolbarToolStore.shared.expandTools(hasFullAccess: hasFullAccess)
        guard !currentTools.isEmpty else {
            let label = UILabel()
            label.text = String(localized: "工具都在工具栏上了，可在键盘设置里调整固定项。")
            label.font = .systemFont(ofSize: 13)
            label.textColor = style.secondaryText
            label.numberOfLines = 0
            label.textAlignment = .center
            stack.addArrangedSubview(label)
            return
        }
        var index = 0
        while index < currentTools.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.distribution = .fillEqually
            for column in 0..<4 {
                if index + column < currentTools.count {
                    row.addArrangedSubview(makeButton(tool: currentTools[index + column], tag: index + column))
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            row.heightAnchor.constraint(equalToConstant: 66).isActive = true
            stack.addArrangedSubview(row)
            index += 4
        }
    }

    private func makeButton(tool: ToolbarTool, tag: Int) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: tool.symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        config.imagePlacement = .top
        config.imagePadding = 4
        config.title = tool.title
        config.subtitle = tool.stateText
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 12, weight: .semibold)
            return attributes
        }
        let secondary = style.secondaryText
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 10)
            attributes.foregroundColor = secondary
            return attributes
        }
        config.baseForegroundColor = style.keyText
        config.background.backgroundColor = style.key
        config.background.cornerRadius = 12
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
        let button = UIButton(type: .custom)
        button.configuration = config
        button.tag = tag
        button.accessibilityLabel = tool.title
        button.addTarget(self, action: #selector(toolTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func toolTapped(_ sender: UIButton) {
        guard currentTools.indices.contains(sender.tag) else { return }
        onToolAction?(currentTools[sender.tag])
    }

    @objc private func doneTapped() { onClose?() }
}
