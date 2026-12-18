import UIKit

// hex-mod v2/v4: 可定制工具栏。勾选的工具按顺序显示在工具栏（无数量上限，
// 超出条带宽度的自动收进「更多」展开面板；内屏宽可放更多）。勾选集合与顺序存键盘扩展自己的容器
// （Library/ToolbarTools.json），不依赖 App Group。键盘内「键盘设置」面板
// 同时承载按键颜色、双行候选、语音翻译、布局、震动、实验室、跨屏与状态设置，
// 全部键盘侧存储、即时生效（企业签名下主 App 设置进不了键盘）。
@MainActor
enum ToolbarTool: String, CaseIterable {
    case clipboard
    case translate
    case calculator
    // hex-mod v4 patch27: 原版无工具栏主题按钮，已移除（旧存储里的
    // "theme" 原始值会被 compactMap 自然丢弃）。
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

    /// 勾选显示在工具栏上的工具（按 orderedTools 顺序；v4 起无数量上限）。
    var pinnedTools: [ToolbarTool] {
        loadIfNeeded()
        let pinned = Set(file.pinned ?? [])
        return orderedTools.filter { pinned.contains($0.rawValue) }
    }

    func isPinned(_ tool: ToolbarTool) -> Bool {
        pinnedTools.contains(tool)
    }

    /// hex-mod v4: 工具栏自定义——用户勾选哪些工具显示、拖动排序（存扩展侧）；
    /// 工具栏按勾选顺序显示，超出条带宽度的自动进「更多」溢出面板。
    /// 条带最近一次宽度（条带布局时写入，展开面板据此算溢出）。
    var lastStripWidth: CGFloat = 0

    /// 每个工具槽宽（与条带布局一致）。
    static let toolSlotWidth: CGFloat = 40
    /// 给建议/候选区保留的最小宽度，工具区不超过其余部分。
    static let reservedSuggestionWidth: CGFloat = 180

    /// 按宽度切分：shown 直接显示在工具栏，overflow 进「更多」。
    func fittedTools(width: CGFloat, hasFullAccess: Bool) -> (shown: [ToolbarTool], overflow: [ToolbarTool]) {
        let selected = pinnedTools.filter { !$0.needsFullAccess || hasFullAccess }
        let unselected = orderedTools.filter { !isPinned($0) && (!$0.needsFullAccess || hasFullAccess) }
        guard width > 0 else { return (selected, unselected) }
        var slots = Int((width - Self.reservedSuggestionWidth) / Self.toolSlotWidth)
        slots = max(1, slots)
        // 需要「更多」按钮时占一个槽：先按含更多按钮算可显示数。
        let needsMore = selected.count > slots || !unselected.isEmpty
        let shownCount = needsMore ? max(0, slots - 1) : min(selected.count, slots)
        let shown = Array(selected.prefix(shownCount))
        let overflow = Array(selected.dropFirst(shownCount)) + unselected
        return (shown, overflow)
    }

    /// 工具栏上实际显示的工具（勾选且放得下当前宽度）。
    func visibleTools(hasFullAccess: Bool) -> [ToolbarTool] {
        fittedTools(width: lastStripWidth, hasFullAccess: hasFullAccess).shown
    }

    /// 展开面板里的工具（溢出 + 未勾选）。
    func expandTools(hasFullAccess: Bool) -> [ToolbarTool] {
        fittedTools(width: lastStripWidth, hasFullAccess: hasFullAccess).overflow
    }

    func hasUnpinnedTools(hasFullAccess: Bool) -> Bool {
        !expandTools(hasFullAccess: hasFullAccess).isEmpty
    }

    /// 勾选/取消显示（无数量上限，超出宽度自动溢出）。恒成功。
    @discardableResult
    func togglePin(_ tool: ToolbarTool) -> Bool {
        loadIfNeeded()
        var pinned = file.pinned ?? []
        if pinned.contains(tool.rawValue) {
            pinned.removeAll { $0 == tool.rawValue }
        } else {
            pinned.append(tool.rawValue)
        }
        file.pinned = pinned
        save()
        return true
    }

    /// hex-mod v4: 模拟器验证用——直接设定勾选集合与顺序。
    func setPinnedTools(_ tools: [ToolbarTool]) {
        loadIfNeeded()
        file.pinned = tools.map(\.rawValue)
        var order = tools.map(\.rawValue)
        for tool in ToolbarTool.allCases where !order.contains(tool.rawValue) {
            order.append(tool.rawValue)
        }
        file.order = order
        save()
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
    var onClearPinyinLearned: (() -> Void)? // hex-mod v4 patch29
    var onClose: (() -> Void)?
    var hasFullAccess: Bool

    private var style = PanelStyle.current()
    private let titleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let hintLabel = UILabel()
    private let table = UITableView(frame: .zero, style: .plain)
    // hex-mod v4: 内屏（regular 宽度）双列——左列分组 0–3、右列分组 4–7，
    // 折叠单列全分组。两列各自滚动，调节更方便。
    private let tableB = UITableView(frame: .zero, style: .plain)
    private var twoColumn = false
    private var tools: [ToolbarTool] = []

    // hex-mod v4 patch29: 实验功能全量进键盘设置（与 App 实验页一一对应，
    // 键盘侧存储为单一事实源，全能签下即时生效）。末行是动作行（重置）。
    private static let labRowCount = 24 // hex-mod v4 patch29: 末两行为动作行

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
        addSubview(titleLabel)

        doneButton.setTitle(String(localized: "完成"), for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        addSubview(doneButton)

        hintLabel.text = String(localized: "所有设置保存在键盘内，改动即时生效。")
        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.numberOfLines = 0
        addSubview(hintLabel)

        for t in [table, tableB] {
            t.dataSource = self
            t.delegate = self
            t.rowHeight = UITableView.automaticDimension
            t.estimatedRowHeight = 56
            t.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
            t.register(UITableViewCell.self, forCellReuseIdentifier: "row")
            t.contentInset.bottom = 24
            t.verticalScrollIndicatorInsets.bottom = 24
            addSubview(t)
        }
        table.isEditing = true
        table.allowsSelectionDuringEditing = true

        // hex-mod v4: 设置面板重排（frame 布局）——标题/提示/列表共用同一
        // 内容列（宽屏居中、上限 880、两侧等边距）；内屏双列、折叠单列；
        // 列表底部留安全区 + 内容内边距，滚动到底最后一行完整可见不被裁。
        applyStyle()
        reload()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let contentW = min(bounds.width, 880)
        let x0 = (bounds.width - contentW) / 2
        let top = safeAreaInsets.top + 10
        titleLabel.frame = CGRect(x: x0 + 16, y: top, width: contentW - 120, height: 24)
        doneButton.frame = CGRect(x: x0 + contentW - 76, y: top - 2, width: 60, height: 28)
        hintLabel.frame = CGRect(x: x0 + 16, y: top + 26, width: contentW - 32, height: 18)
        let listTop = top + 50
        let listHeight = max(0, bounds.height - listTop - safeAreaInsets.bottom)
        let wide = bounds.width >= 700
        if wide != twoColumn {
            twoColumn = wide
            table.reloadData()
            tableB.reloadData()
        }
        if twoColumn {
            let colW = (contentW - 16) / 2
            table.frame = CGRect(x: x0, y: listTop, width: colW, height: listHeight)
            tableB.frame = CGRect(x: x0 + colW + 16, y: listTop, width: colW, height: listHeight)
            tableB.isHidden = false
        } else {
            table.frame = CGRect(x: x0, y: listTop, width: contentW, height: listHeight)
            tableB.isHidden = true
        }
    }

    /// hex-mod v4: 双列时把列内分组号映射为真实分组号（左 0–3、右 4–7）。
    private func realSection(_ tableView: UITableView, _ section: Int) -> Int {
        twoColumn && tableView === tableB ? section + 4 : section
    }

    private func applyStyle() {
        style = PanelStyle.current()
        backgroundColor = style.background
        table.backgroundColor = style.background
        table.separatorColor = style.separator
        tableB.backgroundColor = style.background
        tableB.separatorColor = style.separator
        titleLabel.textColor = style.text
        hintLabel.textColor = style.secondaryText
        doneButton.tintColor = style.accent
    }

    func reload() {
        tools = ToolbarToolStore.shared.orderedTools
        table.reloadData()
        tableB.reloadData()
    }

    @objc private func doneTapped() { onClose?() }

    // MARK: - Sections

    func numberOfSections(in tableView: UITableView) -> Int {
        // hex-mod v4: 双列每列 4 组；单列左表 8 组、右表空。
        twoColumn ? 4 : (tableView === table ? 8 : 0)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch realSection(tableView, section) {
        case 0: return tools.count
        case 1: return 1 + KeyColorChoice.allCases.count // hex-mod v4 patch27: 开关行+颜色行
        case 2: return 5 // hex-mod v4: 末行语音边说边打
        case 3: return 6 // hex-mod v4: 末行回车发送开关（其前为键盘高度滑杆）
        case 4: return 2
        case 5: return Self.labRowCount // hex-mod v4 patch29
        case 6: return 5
        default: return 3
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let titles = [
            String(localized: "工具栏（点按勾选，拖动排序）"),
            String(localized: "按键颜色"), // hex-mod v4 patch27: 原版按键颜色机制
            String(localized: "翻译与双行候选"),
            String(localized: "键盘布局"),
            String(localized: "震动"),
            String(localized: "实验功能"), // hex-mod v4 patch29
            String(localized: "跨屏传输"),
            String(localized: "状态与剪贴板"),
        ]
        let view = UIView()
        view.backgroundColor = style.background
        let label = UILabel()
        label.text = titles[realSection(tableView, section)]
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

    // hex-mod v4: 行高自适应内容（此前 max(52, automaticDimension) 实际恒为
    // 52，双行文案被挤压裁切）；估算高 56 保证滚动定位准确。
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        UITableView.automaticDimension
    }

    /// hex-mod v4: 模拟器验证用——滚到内容比例位置（0=顶、1=底）。
    func scrollToFraction(_ fraction: CGFloat) {
        layoutIfNeeded()
        for t in [table, tableB] where !t.isHidden {
            let maxOffset = max(0, t.contentSize.height - t.bounds.height + t.contentInset.bottom)
            t.setContentOffset(CGPoint(x: 0, y: maxOffset * min(1, max(0, fraction))), animated: false)
        }
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard realSection(tableView, section) == 0 else { return nil }
        let view = UIView()
        view.backgroundColor = style.background
        let label = UILabel()
        label.text = String(localized: "点按勾选显示在工具栏的工具，拖动排序；超出宽度的自动收进「更多」。")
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
        realSection(tableView, section) == 0 ? 34 : 0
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
        switch realSection(tableView, indexPath.section) {
        case 0: return toolCell(cell, row: indexPath.row)
        case 1: return keyColorCell(cell, row: indexPath.row) // hex-mod v4 patch27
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
            secondary: pinned ? String(localized: "显示在工具栏") : String(localized: "在「更多」里"),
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

    // hex-mod v4 patch27: 原版按键颜色——首行开关（关=系统键色），其下
    // 颜色选择；颜色只染按键，面板保持系统外观。
    private func keyColorCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let store = KeyColorStore.shared
        if row == 0 {
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "按键颜色"),
                secondary: String(localized: "只改变按键颜色，背景与面板保持系统外观"),
                symbol: "paintpalette"
            )
            cell.accessoryView = switchAccessory(isOn: store.isEnabled, tag: row, action: #selector(keyColorToggled(_:)))
            cell.selectionStyle = .none
            return cell
        }
        let choice = KeyColorChoice.allCases[row - 1]
        var content = baseContent(
            cell,
            text: choice.name,
            secondary: String(localized: "只改变按键颜色，底色不变")
        )
        content.image = Self.swatchImage(choice: choice)
        content.imageProperties.cornerRadius = 8
        cell.contentConfiguration = content
        cell.selectionStyle = .default
        let selected = store.isEnabled && store.selectedChoice == choice
        cell.accessoryType = selected ? .checkmark : .none
        cell.editingAccessoryType = selected ? .checkmark : .none
        cell.tintColor = style.accent
        return cell
    }

    private static func swatchImage(choice: KeyColorChoice) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        return UIGraphicsImageRenderer(size: size).image { context in
            let rect = CGRect(origin: .zero, size: size)
            // hex-mod v4 patch27: 外圈系统托盘色、内圈按键色。
            UIColor.secondarySystemBackground.setFill()
            context.fill(rect)
            choice.fill.setFill()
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
        case 4:
            // hex-mod v4: 语音边说边打——听写文字流式直接进输入框（键盘侧设置，
            // 默认开；此前存 App Group，全能签下键盘读不到而恒关）。
            // hex-mod v4 patch26: 关闭时回到原版全屏聆听预览（In bar）。
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "语音边说边打"),
                secondary: String(localized: "听写时文字直接输入到输入框；关闭则全屏显示聆听文字"),
                symbol: "mic.fill"
            )
            cell.accessoryView = switchAccessory(
                isOn: LiveDictationSettings().typesIntoField,
                tag: row,
                action: #selector(liveTypingToggled(_:))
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
            // hex-mod v4: 折叠时形态（九宫格/全键盘自由选）。
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "折叠时形态"),
                secondary: String(localized: "折叠窄屏时用哪种键盘")
            )
            cell.accessoryView = segmentedAccessory(
                items: FoldLayoutSettingsStore.Form.allCases.map(\.title),
                selected: FoldLayoutSettingsStore.Form.allCases.firstIndex(of: fold.foldedForm) ?? 0,
                action: #selector(foldedFormChanged(_:))
            )
        case 1:
            // hex-mod v4: 展开时形态（九宫格/全键盘自由选）。
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "展开时形态"),
                secondary: String(localized: "展开宽屏时用哪种键盘")
            )
            cell.accessoryView = segmentedAccessory(
                items: FoldLayoutSettingsStore.Form.allCases.map(\.title),
                selected: FoldLayoutSettingsStore.Form.allCases.firstIndex(of: fold.unfoldedForm) ?? 1,
                action: #selector(unfoldedFormChanged(_:))
            )
        case 2:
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
        case 3:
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
        case 5:
            // hex-mod v4: 回车发送——回车键跟随 App 显示发送/搜索等文案。
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "回车发送"),
                secondary: String(localized: "回车键显示发送/搜索等文案，关闭时始终换行")
            )
            cell.accessoryView = switchAccessory(
                isOn: KeyboardLocalSettings.returnSendEnabled,
                tag: row,
                action: #selector(returnSendToggled(_:))
            )
        default:
            // hex-mod v4: 键盘高度调节（70%–130%，步进 5%，松手即时生效）。
            cell.contentConfiguration = baseContent(
                cell,
                text: String(localized: "键盘高度"),
                secondary: String(localized: "调节键盘整体高度")
            )
            let label = UILabel()
            label.text = "\(Int((KeyboardLocalSettings.heightScale * 100).rounded()))%"
            label.font = .systemFont(ofSize: 13)
            label.textColor = style.secondaryText
            label.tag = 41
            let slider = UISlider()
            slider.minimumValue = 0.7
            slider.maximumValue = 1.3
            slider.value = Float(KeyboardLocalSettings.heightScale)
            slider.tintColor = style.accent
            slider.addTarget(self, action: #selector(heightScaleChanged(_:)), for: .valueChanged)
            slider.addTarget(self, action: #selector(heightScaleEnded(_:)), for: [.touchUpInside, .touchUpOutside])
            let stack = UIStackView(arrangedSubviews: [label, slider])
            stack.axis = .horizontal
            stack.spacing = 10
            stack.alignment = .center
            stack.frame = CGRect(x: 0, y: 0, width: 190, height: 32)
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
        // hex-mod v4 patch29: 实验页全部项目在键盘侧可调（存储走键盘侧优先
        // 的设置结构，改动即时生效）。
        let settings = FullKeyboardSettings()
        let titles = [
            String(localized: "韩语键盘（두벌식）"),
            String(localized: "简体拼音键盘"),
            String(localized: "更多语言滑行输入"),
            String(localized: "德语空间纠错"),
            String(localized: "逗号句号键"),
            String(localized: "Dvorak 标点"),
            String(localized: "快捷重音"),
            String(localized: "表情面板 ABC 键"),
            String(localized: "双指选区"),
            String(localized: "逐字删除滑行词"),
            String(localized: "隐藏候选词"),
            String(localized: "表情短代码"),
            String(localized: "滑行输入"),
            String(localized: "数字行"),
            String(localized: "自适应触摸"),
            String(localized: "按语言分别学习"),
            String(localized: "双语听写"),
            String(localized: "语音隔离"),
            String(localized: "Hinglish（印地语拉丁字母）"),
            String(localized: "Greeklish（希腊语拉丁字母）"),
            String(localized: "多语言模型（Parakeet）"),
            String(localized: "AI 清理听写"),
            String(localized: "重置触摸学习"),
            String(localized: "清除拼音学习词"),
        ]
        let secondaries: [String?] = [
            String(localized: "在键盘语言中加入 한국어"),
            String(localized: "在键盘语言中加入简体拼音"),
            String(localized: "法语、波兰语等也可滑行输入"),
            String(localized: "需同时开启空间纠错"),
            nil, nil,
            String(localized: "长按字母松开即上屏主重音"),
            String(localized: "ABC 回到表情键原位"),
            String(localized: "空格轨迹板上第二指选区"),
            String(localized: "删除滑行词时逐字删"),
            nil,
            String(localized: "输入 :pizza 选表情"),
            nil, nil,
            String(localized: "学习你点按每个键的位置"),
            String(localized: "学到的词按语言分开"),
            String(localized: "第二语言复核，取更准结果"),
            String(localized: "控制中心麦克风模式可用语音隔离"),
            String(localized: "印地语听写用拉丁字母写出"),
            String(localized: "希腊语听写用拉丁字母写出"),
            String(localized: "25 种语言；模型在 Hex App 内下载"),
            String(localized: "App 听写生效，需 Apple Intelligence"),
            String(localized: "点按立即重置"),
            String(localized: "点按清除简体拼音学到的词"),
        ]
        let values = [
            settings.koreanKeyboard,
            settings.pinyinKeyboard,
            settings.swipeMoreLanguages,
            settings.germanSpatialAutocorrect,
            settings.commaPeriodKeys,
            settings.dvorakPunctuation,
            settings.quickAccents,
            settings.emojiLettersUnderEmojiKey,
            settings.twoThumbSelection,
            settings.deletesSwipedWordsLetterByLetter,
            settings.hideWordSuggestions,
            settings.emojiShortcodes,
            settings.swipeTyping,
            settings.numberRow,
            AdaptiveTouchSettings().isEnabled,
            TypingJournalSettings().learnsPerLanguage,
            TwoLanguageDictationSettings().isEnabled,
            VoiceIsolationSettings().isEnabled,
            HinglishSettings().isEnabled,
            GreeklishSettings().isEnabled,
            MultilingualParakeetSettings().isEnabled,
            AppleIntelligenceCleanupSettings().isEnabled,
            false,
            false,
        ]
        cell.contentConfiguration = baseContent(cell, text: titles[row], secondary: secondaries[row])
        if row >= Self.labRowCount - 2 {
            cell.accessoryView = nil
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        } else {
            cell.accessoryView = switchAccessory(isOn: values[row], tag: row, action: #selector(labToggled(_:)))
        }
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
        realSection(tableView, indexPath.section) == 0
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
        switch realSection(tableView, indexPath.section) {
        case 0:
            let tool = tools[indexPath.row]
            // hex-mod v4: 勾选无上限，超出宽度自动溢出到「更多」。
            ToolbarToolStore.shared.togglePin(tool)
            hintLabel.text = String(localized: "所有设置保存在键盘内，改动即时生效。")
            reload()
            onChange?()
        case 1:
            // hex-mod v4 patch27: 首行是开关（不响应点选），其下选颜色即开启。
            guard indexPath.row > 0 else { break }
            KeyColorStore.shared.select(KeyColorChoice.allCases[indexPath.row - 1])
            applyStyle()
            reload()
            onChange?()
        case 5:
            // hex-mod v4 patch29: 末两行动作——重置触摸学习 / 清除拼音学习词。
            if indexPath.row == Self.labRowCount - 2 {
                AdaptiveTouchSettings().requestReset()
                hintLabel.text = String(localized: "触摸学习已重置。")
                onChange?()
            } else if indexPath.row == Self.labRowCount - 1 {
                onClearPinyinLearned?()
                hintLabel.text = String(localized: "拼音学习词已清除。")
                onChange?()
            }
        default:
            break
        }
    }

    // MARK: - Actions

    // hex-mod v4 patch27: 按键颜色开关（关=系统键色）。
    @objc private func keyColorToggled(_ sender: UISwitch) {
        KeyColorStore.shared.setEnabled(sender.isOn)
        applyStyle()
        reload()
        onChange?()
    }

    @objc private func bilingualToggled(_ sender: UISwitch) {
        BilingualSettingsStore.shared.setEnabled(sender.isOn)
        onChange?()
    }

    // hex-mod v4: 语音边说边打开关（键盘侧存储）。
    // hex-mod v4 patch26: 原版两态互斥落盘（开=直达输入框，关=全屏聆听）。
    @objc private func liveTypingToggled(_ sender: UISwitch) {
        LiveDictationSettings().applyModLiveWordsMode(intoField: sender.isOn)
        onChange?()
    }

    // hex-mod v4: 高度滑杆——拖动只更新百分比，松手落盘并即时生效。
    @objc private func heightScaleChanged(_ sender: UISlider) {
        let snapped = (sender.value / 0.05).rounded() * 0.05
        if let label = sender.superview?.viewWithTag(41) as? UILabel {
            label.text = "\(Int((snapped * 100).rounded()))%"
        }
    }

    @objc private func heightScaleEnded(_ sender: UISlider) {
        let snapped = (sender.value / 0.05).rounded() * 0.05
        sender.value = snapped
        KeyboardLocalSettings.setDouble(Double(snapped), forKey: KeyboardLocalSettings.Key.heightScale)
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

    // hex-mod v4: 回车发送开关（键盘侧存储，默认开）。
    @objc private func returnSendToggled(_ sender: UISwitch) {
        KeyboardLocalSettings.setBool(sender.isOn, forKey: KeyboardLocalSettings.Key.returnSend)
        onChange?()
    }

    // hex-mod v4: 折叠/展开形态选择。
    @objc private func foldedFormChanged(_ sender: UISegmentedControl) {
        let forms = FoldLayoutSettingsStore.Form.allCases
        guard forms.indices.contains(sender.selectedSegmentIndex) else { return }
        FoldLayoutSettingsStore.shared.setFoldedForm(forms[sender.selectedSegmentIndex])
        onChange?()
    }

    @objc private func unfoldedFormChanged(_ sender: UISegmentedControl) {
        let forms = FoldLayoutSettingsStore.Form.allCases
        guard forms.indices.contains(sender.selectedSegmentIndex) else { return }
        FoldLayoutSettingsStore.shared.setUnfoldedForm(forms[sender.selectedSegmentIndex])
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
        // hex-mod v4 patch29: 写键盘侧优先的设置结构，键盘即时生效。
        var settings = FullKeyboardSettings()
        switch sender.tag {
        case 0: settings.koreanKeyboard = sender.isOn
        case 1: settings.pinyinKeyboard = sender.isOn
        case 2: settings.swipeMoreLanguages = sender.isOn
        case 3: settings.germanSpatialAutocorrect = sender.isOn
        case 4: settings.commaPeriodKeys = sender.isOn
        case 5: settings.dvorakPunctuation = sender.isOn
        case 6: settings.quickAccents = sender.isOn
        case 7: settings.emojiLettersUnderEmojiKey = sender.isOn
        case 8: settings.twoThumbSelection = sender.isOn
        case 9: settings.deletesSwipedWordsLetterByLetter = sender.isOn
        case 10: settings.hideWordSuggestions = sender.isOn
        case 11: settings.emojiShortcodes = sender.isOn
        case 12: settings.swipeTyping = sender.isOn
        case 13: settings.numberRow = sender.isOn
        case 14: AdaptiveTouchSettings().isEnabled = sender.isOn
        case 15: TypingJournalSettings().learnsPerLanguage = sender.isOn
        case 16: TwoLanguageDictationSettings().isEnabled = sender.isOn
        case 17: VoiceIsolationSettings().isEnabled = sender.isOn
        case 18: HinglishSettings().isEnabled = sender.isOn
        case 19: GreeklishSettings().isEnabled = sender.isOn
        case 20: MultilingualParakeetSettings().isEnabled = sender.isOn
        case 21: AppleIntelligenceCleanupSettings().isEnabled = sender.isOn
        default: return
        }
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
