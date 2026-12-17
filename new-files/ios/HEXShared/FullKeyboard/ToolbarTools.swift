import UIKit

// hex-mod: 可定制工具栏。工具按钮（剪贴板/翻译/计算器/收起键盘）的顺序与
// 启用状态存键盘扩展自己的容器（Library/ToolbarTools.json），不依赖 App Group。
// 长按工具栏进入编辑面板：开关增删、上下箭头排序，改动即时生效并落盘。
@MainActor
enum ToolbarTool: String, CaseIterable {
    case clipboard
    case translate
    case calculator
    case sendToPC
    case hideKeyboard

    var title: String {
        switch self {
        case .clipboard: return String(localized: "剪贴板历史")
        case .translate: return String(localized: "离线翻译")
        case .calculator: return String(localized: "计算器")
        case .sendToPC: return String(localized: "发送到电脑")
        case .hideKeyboard: return String(localized: "收起键盘")
        }
    }

    var symbolName: String {
        switch self {
        case .clipboard: return "list.clipboard"
        case .translate: return "character.bubble"
        case .calculator: return "plus.forwardslash.minus"
        case .sendToPC: return "desktopcomputer"
        case .hideKeyboard: return "keyboard.chevron.compact.down"
        }
    }

    /// 剪贴板读取与联网发送需要完全访问；其余工具不需要。
    var needsFullAccess: Bool { self == .clipboard || self == .sendToPC }
}

@MainActor
final class ToolbarToolStore {
    static let shared = ToolbarToolStore()

    private struct File: Codable {
        var order: [String] = ToolbarTool.allCases.map(\.rawValue)
        var enabled: [String] = ToolbarTool.allCases.map(\.rawValue)
        // hex-mod: 空闲态（未输入）候选行显示工具栏还是留白，默认工具栏。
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

    func isEnabled(_ tool: ToolbarTool) -> Bool {
        loadIfNeeded()
        return file.enabled.contains(tool.rawValue)
    }

    /// 工具栏上实际显示的工具（已启用且满足权限条件）。
    func visibleTools(hasFullAccess: Bool) -> [ToolbarTool] {
        orderedTools.filter { isEnabled($0) && (!$0.needsFullAccess || hasFullAccess) }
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

    func setEnabled(_ tool: ToolbarTool, _ enabled: Bool) {
        loadIfNeeded()
        if enabled {
            if !file.enabled.contains(tool.rawValue) { file.enabled.append(tool.rawValue) }
        } else {
            file.enabled.removeAll { $0 == tool.rawValue }
        }
        save()
    }

    func move(_ tool: ToolbarTool, by delta: Int) {
        var tools = orderedTools
        guard let index = tools.firstIndex(of: tool) else { return }
        let target = index + delta
        guard tools.indices.contains(target) else { return }
        tools.swapAt(index, target)
        file.order = tools.map(\.rawValue)
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = decoded
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// hex-mod: 工具栏编辑面板。每行一个工具：开关决定显示与否，上下箭头排序。
@MainActor
final class ToolbarEditPanelView: UIView, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?

    private let table = UITableView(frame: .zero, style: .plain)
    private var tools: [ToolbarTool] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground

        let title = UILabel()
        title.text = String(localized: "工具栏定制")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .label

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [title, UIView(), done])
        header.axis = .horizontal
        header.spacing = 16
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        let hint = UILabel()
        hint.text = String(localized: "开关决定按钮是否显示，箭头调整顺序。长按工具栏可再次打开这里。")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)

        table.dataSource = self
        table.delegate = self
        table.rowHeight = 52
        table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "tool")
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            hint.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            hint.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            table.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 4),
            table.leadingAnchor.constraint(equalTo: leadingAnchor),
            table.trailingAnchor.constraint(equalTo: trailingAnchor),
            table.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        tools = ToolbarToolStore.shared.orderedTools
        table.reloadData()
    }

    @objc private func doneTapped() { onClose?() }

    func numberOfSections(in tableView: UITableView) -> Int { 5 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return String(localized: "工具按钮")
        case 1: return String(localized: "双语候选")
        case 2: return String(localized: "跨屏与跨设备传输")
        case 3: return String(localized: "折叠与布局")
        default: return String(localized: "主题")
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return tools.count + 1 // hex-mod: 末行是空闲显示设置
        case 1: return 2
        case 2: return 5
        case 3: return 3
        default: return KeyboardTheme.allCases.count
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "tool", for: indexPath)
        // hex-mod: 双语候选区——开关与目标语言。
        if indexPath.section == 1 {
            var content = cell.defaultContentConfiguration()
            cell.selectionStyle = .none
            cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISwitch || $0 is UIButton }
                .forEach { $0.removeFromSuperview() }
            if indexPath.row == 0 {
                content.text = String(localized: "双语候选")
                content.secondaryText = String(localized: "候选下显示译文，点译文上屏")
                content.image = UIImage(systemName: "character.bubble")
                cell.contentConfiguration = content
                let toggle = UISwitch()
                toggle.isOn = BilingualSettingsStore.shared.enabled
                toggle.addTarget(self, action: #selector(bilingualToggled(_:)), for: .valueChanged)
                toggle.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(toggle)
                NSLayoutConstraint.activate([
                    toggle.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                    toggle.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                ])
            } else {
                content.text = String(localized: "目标语言")
                cell.contentConfiguration = content
                let current = BilingualSettingsStore.shared.targetLanguage
                let button = UIButton(type: .system)
                button.setTitle(BilingualSettingsStore.languages.first { $0.code == current }?.name ?? current,
                                for: .normal)
                button.menu = UIMenu(children: BilingualSettingsStore.languages.map { language in
                    UIAction(title: language.name, state: language.code == current ? .on : .off) { [weak self] _ in
                        BilingualSettingsStore.shared.setTargetLanguage(language.code)
                        self?.reload()
                        self?.onChange?()
                    }
                })
                button.showsMenuAsPrimaryAction = true
                button.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(button)
                NSLayoutConstraint.activate([
                    button.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                    button.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                ])
            }
            return cell
        }
        // hex-mod: 跨屏区——模式、电脑地址、令牌、中继地址、自动同步开关。
        if indexPath.section == 2 {
            return crossDeviceCell(cell, row: indexPath.row)
        }
        // hex-mod: 折叠区——自动切换、布局锁定、宽度阈值。
        if indexPath.section == 3 {
            return foldCell(cell, row: indexPath.row)
        }
        // hex-mod: 主题区——点选即生效（键盘侧选择，全能签环境可用）。
        if indexPath.section == 4 {
            return themeCell(cell, row: indexPath.row)
        }
        // hex-mod: 空闲显示行（工具栏/留白）。
        if indexPath.row == tools.count {
            var idleContent = cell.defaultContentConfiguration()
            idleContent.text = String(localized: "空闲时显示")
            idleContent.secondaryText = String(localized: "未输入时候选行显示工具栏或留白")
            cell.contentConfiguration = idleContent
            cell.selectionStyle = .none
            cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISegmentedControl }
                .forEach { $0.removeFromSuperview() }
            let segmented = UISegmentedControl(items: [String(localized: "工具栏"), String(localized: "留白")])
            segmented.selectedSegmentIndex = ToolbarToolStore.shared.idleShowsToolbar ? 0 : 1
            segmented.addTarget(self, action: #selector(idleModeChanged(_:)), for: .valueChanged)
            segmented.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(segmented)
            NSLayoutConstraint.activate([
                segmented.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                segmented.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
            return cell
        }
        let tool = tools[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = tool.title
        content.image = UIImage(systemName: tool.symbolName)
        cell.contentConfiguration = content
        cell.selectionStyle = .none

        let up = UIButton(type: .system)
        up.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        up.tag = indexPath.row
        up.isEnabled = indexPath.row > 0
        up.addTarget(self, action: #selector(moveUp(_:)), for: .touchUpInside)

        let down = UIButton(type: .system)
        down.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        down.tag = indexPath.row
        down.isEnabled = indexPath.row < tools.count - 1
        down.addTarget(self, action: #selector(moveDown(_:)), for: .touchUpInside)

        let toggle = UISwitch()
        toggle.isOn = ToolbarToolStore.shared.isEnabled(tool)
        toggle.tag = indexPath.row
        toggle.addTarget(self, action: #selector(toggled(_:)), for: .valueChanged)

        let stack = UIStackView(arrangedSubviews: [up, down, toggle])
        stack.axis = .horizontal
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISegmentedControl }.forEach { $0.removeFromSuperview() }
        cell.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
        ])
        return cell
    }

    // hex-mod
    private func crossDeviceCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        var content = cell.defaultContentConfiguration()
        cell.selectionStyle = .none
        cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISwitch || $0 is UIButton || $0 is UITextField || $0 is UISegmentedControl }
            .forEach { $0.removeFromSuperview() }
        let store = CrossDeviceSettingsStore.shared
        switch row {
        case 0:
            content.text = String(localized: "传输模式")
            content.secondaryText = String(localized: "局域网直连零服务器；远程中继需手动开启")
            cell.contentConfiguration = content
            let segmented = UISegmentedControl(items: CrossDeviceSettingsStore.Mode.allCases.map(\.title))
            segmented.selectedSegmentIndex = CrossDeviceSettingsStore.Mode.allCases.firstIndex(of: store.mode) ?? 0
            segmented.addTarget(self, action: #selector(crossModeChanged(_:)), for: .valueChanged)
            segmented.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(segmented)
            NSLayoutConstraint.activate([
                segmented.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                segmented.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        case 1, 2, 3:
            let titles = [String(localized: "电脑地址"), String(localized: "令牌"), String(localized: "中继地址")]
            let values = [store.pcAddress, store.token, store.relayURL]
            let placeholders = ["192.168.1.10", String(localized: "电脑端程序显示的令牌"), "https://sr.xolny.com/relay-…"]
            content.text = titles[row - 1]
            cell.contentConfiguration = content
            let field = UITextField()
            field.text = values[row - 1]
            field.placeholder = placeholders[row - 1]
            field.font = .systemFont(ofSize: 13)
            field.textAlignment = .right
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.tag = row
            field.delegate = self
            field.addTarget(self, action: #selector(crossFieldEnded(_:)), for: .editingDidEnd)
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(field)
            NSLayoutConstraint.activate([
                field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                field.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                field.widthAnchor.constraint(equalToConstant: 170),
            ])
        default:
            content.text = String(localized: "跨屏模式")
            content.secondaryText = String(localized: "上屏文本自动同步到电脑")
            content.image = UIImage(systemName: "desktopcomputer")
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = store.autoSend
            toggle.addTarget(self, action: #selector(crossAutoSendToggled(_:)), for: .valueChanged)
            toggle.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(toggle)
            NSLayoutConstraint.activate([
                toggle.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                toggle.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        }
        return cell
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

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // hex-mod
    private func foldCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        var content = cell.defaultContentConfiguration()
        cell.selectionStyle = .none
        cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISwitch || $0 is UIButton || $0 is UISegmentedControl || $0 is UIStepper || $0 is UILabel }
            .forEach { $0.removeFromSuperview() }
        let store = FoldLayoutSettingsStore.shared
        switch row {
        case 0:
            content.text = String(localized: "折叠自动切换")
            content.secondaryText = String(localized: "折叠用九宫格，展开用全键盘")
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = store.autoSwitch
            toggle.addTarget(self, action: #selector(foldAutoToggled(_:)), for: .valueChanged)
            toggle.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(toggle)
            NSLayoutConstraint.activate([
                toggle.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                toggle.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        case 1:
            content.text = String(localized: "布局锁定")
            cell.contentConfiguration = content
            let segmented = UISegmentedControl(items: FoldLayoutSettingsStore.Lock.allCases.map(\.title))
            segmented.selectedSegmentIndex = FoldLayoutSettingsStore.Lock.allCases.firstIndex(of: store.lock) ?? 0
            segmented.addTarget(self, action: #selector(foldLockChanged(_:)), for: .valueChanged)
            segmented.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(segmented)
            NSLayoutConstraint.activate([
                segmented.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                segmented.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        default:
            content.text = String(localized: "折叠宽度阈值")
            cell.contentConfiguration = content
            let label = UILabel()
            label.text = "\(Int(store.widthThreshold))pt"
            label.font = .systemFont(ofSize: 13)
            label.textColor = .secondaryLabel
            let stepper = UIStepper()
            stepper.minimumValue = 440
            stepper.maximumValue = 680
            stepper.stepValue = 20
            stepper.value = Double(store.widthThreshold)
            stepper.addTarget(self, action: #selector(foldThresholdChanged(_:)), for: .valueChanged)
            let stack = UIStackView(arrangedSubviews: [label, stepper])
            stack.axis = .horizontal
            stack.spacing = 10
            stack.alignment = .center
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
                stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
            ])
        }
        return cell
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

    @objc private func idleModeChanged(_ sender: UISegmentedControl) {
        ToolbarToolStore.shared.setIdleShowsToolbar(sender.selectedSegmentIndex == 0)
        onChange?()
    }

    // hex-mod
    private func themeCell(_ cell: UITableViewCell, row: Int) -> UITableViewCell {
        let theme = KeyboardTheme.allCases[row]
        var content = cell.defaultContentConfiguration()
        content.text = theme.name
        if let colors = theme.colors {
            content.image = Self.swatchImage(color: colors.background)
            content.imageProperties.cornerRadius = 8
        }
        cell.contentConfiguration = content
        cell.accessoryType = KeyboardThemeStore.shared.effectiveTheme == theme ? .checkmark : .none
        cell.selectionStyle = .default
        cell.contentView.subviews.filter { $0 is UIStackView || $0 is UISwitch || $0 is UIButton || $0 is UISegmentedControl || $0 is UIStepper }
            .forEach { $0.removeFromSuperview() }
        return cell
    }

    private static func swatchImage(color: UIColor) -> UIImage {
        let size = CGSize(width: 24, height: 24)
        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard indexPath.section == 4 else { return }
        KeyboardThemeStore.shared.select(KeyboardTheme.allCases[indexPath.row])
        reload()
        onChange?()
    }

    @objc private func bilingualToggled(_ sender: UISwitch) {
        BilingualSettingsStore.shared.setEnabled(sender.isOn)
        onChange?()
    }

    @objc private func toggled(_ sender: UISwitch) {
        ToolbarToolStore.shared.setEnabled(tools[sender.tag], sender.isOn)
        onChange?()
    }

    @objc private func moveUp(_ sender: UIButton) {
        ToolbarToolStore.shared.move(tools[sender.tag], by: -1)
        reload()
        onChange?()
    }

    @objc private func moveDown(_ sender: UIButton) {
        ToolbarToolStore.shared.move(tools[sender.tag], by: 1)
        reload()
        onChange?()
    }
}
