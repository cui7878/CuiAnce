import UIKit

// hex-mod: 可定制工具栏。工具按钮（剪贴板/翻译/计算器/收起键盘）的顺序与
// 启用状态存键盘扩展自己的容器（Library/ToolbarTools.json），不依赖 App Group。
// 长按工具栏进入编辑面板：开关增删、上下箭头排序，改动即时生效并落盘。
@MainActor
enum ToolbarTool: String, CaseIterable {
    case clipboard
    case translate
    case calculator
    case hideKeyboard

    var title: String {
        switch self {
        case .clipboard: return String(localized: "剪贴板历史")
        case .translate: return String(localized: "离线翻译")
        case .calculator: return String(localized: "计算器")
        case .hideKeyboard: return String(localized: "收起键盘")
        }
    }

    var symbolName: String {
        switch self {
        case .clipboard: return "list.clipboard"
        case .translate: return "character.bubble"
        case .calculator: return "plus.forwardslash.minus"
        case .hideKeyboard: return "keyboard.chevron.compact.down"
        }
    }

    /// 剪贴板读取需要完全访问；其余工具不需要。
    var needsFullAccess: Bool { self == .clipboard }
}

@MainActor
final class ToolbarToolStore {
    static let shared = ToolbarToolStore()

    private struct File: Codable {
        var order: [String] = ToolbarTool.allCases.map(\.rawValue)
        var enabled: [String] = ToolbarTool.allCases.map(\.rawValue)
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
final class ToolbarEditPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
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

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tools.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "tool", for: indexPath)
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
        cell.contentView.subviews.filter { $0 is UIStackView }.forEach { $0.removeFromSuperview() }
        cell.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
        ])
        return cell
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
