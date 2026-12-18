import UIKit

// hex-mod v4: 翻译按键的新交互（用户 2026-12-19 设计）——点翻译按键只弹出
// 语言选择：选好目标语言后，输入体验与原生完全一致，唯一区别是候选区显示
// 双行（中文行 + 所选语言译文行）；点中文行上屏中文，点译文行直接把译文
// 上屏到输入框。不再有折叠/展开的翻译文本面板。
// 语言选择持久化在键盘扩展侧（BilingualSettingsStore）。
@MainActor
final class TranslatePanelView: UIView {
    /// 选了目标语言（code）。
    var onSelectLanguage: ((String) -> Void)?
    /// 关闭双行候选。
    var onDisable: (() -> Void)?
    var onClose: (() -> Void)?

    private let table = UITableView(frame: .zero, style: .insetGrouped)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground

        let title = UILabel()
        title.text = String(localized: "翻译语言")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .label

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [title, UIView(), done])
        header.axis = .horizontal
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        let hint = UILabel()
        hint.text = String(localized: "选好语言后，打字时候选下行显示译文，点译文直接上屏")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)

        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "language")
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            hint.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            hint.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            table.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            table.leadingAnchor.constraint(equalTo: leadingAnchor),
            table.trailingAnchor.constraint(equalTo: trailingAnchor),
            table.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 打开面板时调用：刷新当前选中语言。
    func start() {
        table.reloadData()
    }

    func cancel() {}

    @objc private func doneTapped() { onClose?() }
}

extension TranslatePanelView: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? BilingualSettingsStore.languages.count : 1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "language", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            let language = BilingualSettingsStore.languages[indexPath.row]
            content.text = language.name
            let selected = BilingualSettingsStore.shared.enabled
                && BilingualSettingsStore.shared.targetLanguage == language.code
            cell.accessoryType = selected ? .checkmark : .none
        } else {
            content.text = String(localized: "关闭翻译候选")
            content.textProperties.color = .systemRed
            cell.accessoryType = BilingualSettingsStore.shared.enabled ? .none : .checkmark
        }
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            onSelectLanguage?(BilingualSettingsStore.languages[indexPath.row].code)
        } else {
            onDisable?()
        }
    }
}
