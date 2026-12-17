import UIKit

// hex-mod: 剪贴板历史面板，盖在键区上方（与表情面板同层）。点一行上屏；
// 左滑删除单条；右上「清空」删全部；「完成」关面板。
@MainActor
final class ClipboardHistoryPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let table = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private var entries: [ClipboardHistoryStore.Entry] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground

        let title = UILabel()
        title.text = String(localized: "剪贴板历史")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .label

        let clear = UIButton(type: .system)
        clear.setTitle(String(localized: "清空"), for: .normal)
        clear.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [title, UIView(), clear, done])
        header.axis = .horizontal
        header.spacing = 16
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        table.dataSource = self
        table.delegate = self
        table.rowHeight = 52
        table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "entry")
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)

        emptyLabel.text = String(localized: "还没有复制记录。复制一段文字后打开键盘，这里会出现。")
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            table.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            table.leadingAnchor.constraint(equalTo: leadingAnchor),
            table.trailingAnchor.constraint(equalTo: trailingAnchor),
            table.bottomAnchor.constraint(equalTo: bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
        ])
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reload() {
        entries = ClipboardHistoryStore.shared.entries
        emptyLabel.isHidden = !entries.isEmpty
        table.isHidden = entries.isEmpty
        table.reloadData()
    }

    @objc private func doneTapped() { onClose?() }

    @objc private func clearTapped() {
        ClipboardHistoryStore.shared.clear()
        reload()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = entries[indexPath.row].text
        content.textProperties.numberOfLines = 2
        content.textProperties.font = .systemFont(ofSize: 14)
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        onPick?(entries[indexPath.row].text)
    }

    func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete else { return }
        ClipboardHistoryStore.shared.remove(entries[indexPath.row])
        reload()
    }
}
