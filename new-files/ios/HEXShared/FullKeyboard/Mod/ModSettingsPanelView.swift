import UIKit

// hex-mod route2 M-TB: 键盘内设置面板（后续模块的设置行都注册到此面板）。
// 行高实测：UITableView.automaticDimension 自适应（禁估算固定值，
// inner-screen §2.4 教训）；普查访问器暴露逐行 frame 供门断言末行可见。

enum ModSettingsRow {
    case moduleToggle(ModSwitch.Module)
    case idleMode
    case toolEdit(String)
    /// 模块自有行：标题/副题/右侧按钮文案/动作（语言选择等）。
    case action(id: String, title: String, detail: String, buttonTitle: String, handler: () -> Void)
    case info(title: String, detail: String)
}

struct ModSettingsSection {
    let id: String
    let title: String
    let rows: () -> [ModSettingsRow]
}

@MainActor
final class ModSettingsRegistry {
    static let shared = ModSettingsRegistry()
    private(set) var sections: [ModSettingsSection] = []

    func register(_ section: ModSettingsSection) {
        sections.removeAll { $0.id == section.id }
        sections.append(section)
    }

    func registerBuiltIns() {
        register(ModSettingsSection(id: "tools", title: "工具栏") {
            [.idleMode] + ModToolStore.shared.orderedTools.map { ModSettingsRow.toolEdit($0.id) }
        })
        register(ModSettingsSection(id: "modules", title: "功能开关") {
            ModSwitch.Module.allCases.map { ModSettingsRow.moduleToggle($0) }
        })
    }
}

@MainActor
final class ModSettingsPanelView: UIView, ModLiftPanel, UITableViewDataSource, UITableViewDelegate {
    var onCollapse: (() -> Void)?
    /// 设置变化后键盘需刷新（工具栏显隐/高度）。
    var onSettingsChanged: (() -> Void)?

    var palette = FullKeyboardPalette(isDark: false) {
        didSet { if palette != oldValue { applyPalette() } }
    }

    var modRequiredHeight: CGFloat { 300 }

    private let titleLabel = UILabel()
    private let collapseButton = UIButton(type: .custom)
    private let tableView = UITableView(frame: .zero, style: .plain)
    private var sections: [(title: String, rows: [ModSettingsRow])] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.text = "设置"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        addSubview(titleLabel)
        var config = UIButton.Configuration.plain()
        config.title = "收起"
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 14)
            return attributes
        }
        collapseButton.configuration = config
        collapseButton.addAction(UIAction { [weak self] _ in self?.onCollapse?() }, for: .touchUpInside)
        addSubview(collapseButton)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 48
        tableView.register(ModSettingsCell.self, forCellReuseIdentifier: "mod-settings")
        tableView.backgroundColor = .clear
        tableView.separatorColor = .clear
        addSubview(tableView)
        applyPalette()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        sections = ModSettingsRegistry.shared.sections.map { ($0.title, $0.rows()) }
        tableView.reloadData()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop.withAlphaComponent(0.98)
        titleLabel.textColor = palette.stripPillText
        collapseButton.configuration?.baseForegroundColor = palette.stripPillText
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 16, y: 8, width: 120, height: 24)
        collapseButton.frame = CGRect(x: bounds.width - 76, y: 6, width: 60, height: 28)
        tableView.frame = CGRect(x: 0, y: 40, width: bounds.width, height: max(0, bounds.height - 40))
    }

    // MARK: - Table

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let label = UILabel()
        label.text = sections[section].title
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = palette.textMuted
        let container = UIView()
        container.addSubview(label)
        label.frame = CGRect(x: 16, y: 6, width: 200, height: 18)
        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { 28 }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "mod-settings", for: indexPath) as! ModSettingsCell
        cell.configure(row: sections[indexPath.section].rows[indexPath.row], palette: palette) { [weak self] in
            self?.reload()
            self?.onSettingsChanged?()
        }
        return cell
    }

    #if targetEnvironment(simulator)
    // hex-mod route2: 普查访问器——逐行标题/frame（窗口坐标），门断言可见/无重叠/末行可达。
    var modCollapseButton: UIButton { collapseButton }
    var modRowCensus: [(title: String, frame: CGRect, height: CGFloat)] {
        layoutIfNeeded()
        tableView.layoutIfNeeded()
        var result: [(String, CGRect, CGFloat)] = []
        for section in sections.indices {
            for row in sections[section].rows.indices {
                let indexPath = IndexPath(row: row, section: section)
                let rect = tableView.rectForRow(at: indexPath)
                let windowRect = tableView.convert(rect, to: nil)
                result.append((sections[section].rows[row].modTitle, windowRect, rect.height))
            }
        }
        return result
    }
    func modScrollToLastRow() {
        guard let last = sections.indices.last, !sections[last].rows.isEmpty else { return }
        tableView.scrollToRow(at: IndexPath(row: sections[last].rows.count - 1, section: last), at: .bottom, animated: false)
        layoutIfNeeded()
    }
    #endif
}

@MainActor
extension ModSettingsRow {
    var modTitle: String {
        switch self {
        case .moduleToggle(let module): return module.title
        case .idleMode: return "空闲条带"
        case .toolEdit(let id): return ModToolCatalog.descriptor(id: id)?.title ?? id
        case .action(_, let title, _, _, _): return title
        case .info(let title, _): return title
        }
    }
}

@MainActor
final class ModSettingsCell: UITableViewCell {
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let toggle = UISwitch()
    private let segmented = UISegmentedControl(items: ["工具", "留白"])
    private let actionButton = UIButton(type: .custom)
    private let upButton = UIButton(type: .custom)
    private let downButton = UIButton(type: .custom)
    private var onChange: (() -> Void)?
    private var row: ModSettingsRow?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        titleLabel.font = .systemFont(ofSize: 14)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.numberOfLines = 2
        contentView.addSubview(titleLabel)
        contentView.addSubview(detailLabel)
        contentView.addSubview(toggle)
        contentView.addSubview(segmented)
        contentView.addSubview(actionButton)
        contentView.addSubview(upButton)
        contentView.addSubview(downButton)
        toggle.addAction(UIAction { [weak self] _ in self?.toggleChanged() }, for: .valueChanged)
        segmented.addAction(UIAction { [weak self] _ in self?.segmentChanged() }, for: .valueChanged)
        actionButton.addAction(UIAction { [weak self] _ in self?.actionTapped() }, for: .touchUpInside)
        upButton.addAction(UIAction { [weak self] _ in self?.moveTapped(by: -1) }, for: .touchUpInside)
        downButton.addAction(UIAction { [weak self] _ in self?.moveTapped(by: 1) }, for: .touchUpInside)
        for view in [titleLabel, detailLabel, toggle, segmented, actionButton, upButton, downButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -12),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -12),
            detailLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            toggle.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            toggle.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            segmented.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            segmented.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            actionButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            actionButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            upButton.trailingAnchor.constraint(equalTo: downButton.leadingAnchor, constant: -4),
            upButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            downButton.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -8),
            downButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(row: ModSettingsRow, palette: FullKeyboardPalette, onChange: @escaping () -> Void) {
        self.row = row
        self.onChange = onChange
        titleLabel.textColor = palette.stripPillText
        detailLabel.textColor = palette.textMuted
        titleLabel.text = row.modTitle
        toggle.isHidden = true
        segmented.isHidden = true
        actionButton.isHidden = true
        upButton.isHidden = true
        downButton.isHidden = true
        detailLabel.text = nil
        switch row {
        case .moduleToggle(let module):
            toggle.isHidden = false
            toggle.isOn = ModSwitch.isEnabled(module)
            detailLabel.text = ModSwitch.isEnabled(module) ? "开" : "关（回原版行为）"
        case .idleMode:
            segmented.isHidden = false
            segmented.selectedSegmentIndex = ModToolStore.shared.idleMode == .tools ? 0 : 1
            detailLabel.text = "未输入时条带显示"
        case .toolEdit(let id):
            toggle.isHidden = false
            toggle.isOn = !ModToolStore.shared.isHidden(id)
            upButton.isHidden = false
            downButton.isHidden = false
            upButton.setImage(UIImage(systemName: "chevron.up"), for: .normal)
            downButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
            upButton.tintColor = palette.stripPillText
            downButton.tintColor = palette.stripPillText
            detailLabel.text = "显示与排序"
        case .action(_, _, let detail, let buttonTitle, _):
            actionButton.isHidden = false
            actionButton.setTitle(buttonTitle, for: .normal)
            actionButton.setTitleColor(palette.stripPillText, for: .normal)
            actionButton.titleLabel?.font = .systemFont(ofSize: 13)
            detailLabel.text = detail
        case .info(_, let detail):
            detailLabel.text = detail
        }
    }

    private func toggleChanged() {
        switch row {
        case .moduleToggle(let module):
            ModSwitch.setEnabled(toggle.isOn, for: module)
        case .toolEdit(let id):
            ModToolStore.shared.setHidden(!toggle.isOn, for: id)
        default:
            break
        }
        onChange?()
    }

    private func segmentChanged() {
        ModToolStore.shared.setIdleMode(segmented.selectedSegmentIndex == 0 ? .tools : .blank)
        onChange?()
    }

    private func actionTapped() {
        if case .action(_, _, _, _, let handler) = row {
            handler()
            onChange?()
        }
    }

    private func moveTapped(by offset: Int) {
        if case .toolEdit(let id) = row {
            ModToolStore.shared.move(id: id, by: offset)
            onChange?()
        }
    }
}
