import UIKit

// hex-mod: 剪贴板历史面板，盖在键区上方（与表情面板同层）。点一行上屏；
// 左滑删除单条；右上「清空」删全部；「完成」关面板。
@MainActor
final class ClipboardHistoryPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
    var onPick: ((String) -> Void)?
    var onClose: (() -> Void)?
    // hex-mod: 跨设备——发一条到电脑、拉电脑剪贴板、发剪贴板图片（带进度）。
    var onSendToPC: ((String) -> Void)?
    var onFetchPCClipboard: ((@escaping @MainActor (String?) -> Void) -> Void)?
    var onSendClipboardImage: ((@escaping @MainActor (Double) -> Void, @escaping @MainActor (Bool) -> Void) -> Void)?

    private let style = PanelStyle.current()
    private let statusLabel = UILabel()
    // hex-mod v2: 验证码置顶条（点按填入）。
    private let codeButton = UIButton(type: .system)
    private var codeButtonHeight: NSLayoutConstraint?
    private var currentCode: String?
    private var pcClipboardText: String?

    private let table = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private var entries: [ClipboardHistoryStore.Entry] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = style.background // hex-mod v2: 跟随主题

        let title = UILabel()
        title.text = String(localized: "剪贴板历史")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = style.text

        let clear = UIButton(type: .system)
        clear.setTitle(String(localized: "清空"), for: .normal)
        clear.tintColor = style.accent
        clear.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.tintColor = style.accent
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        // hex-mod: 跨设备入口行（电脑剪贴板 / 发剪贴板图片到电脑）。
        let pcButton = UIButton(type: .system)
        pcButton.setTitle(String(localized: "电脑剪贴板"), for: .normal)
        pcButton.tintColor = style.accent
        pcButton.addTarget(self, action: #selector(fetchPCClipboard), for: .touchUpInside)
        let imageButton = UIButton(type: .system)
        imageButton.setTitle(String(localized: "发图片到电脑"), for: .normal)
        imageButton.tintColor = style.accent
        imageButton.addTarget(self, action: #selector(sendClipboardImage), for: .touchUpInside)
        let crossRow = UIStackView(arrangedSubviews: [pcButton, imageButton])
        crossRow.axis = .horizontal
        crossRow.spacing = 16
        crossRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(crossRow)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = style.secondaryText
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        let header = UIStackView(arrangedSubviews: [title, UIView(), clear, done])
        header.axis = .horizontal
        header.spacing = 16
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        codeButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        codeButton.backgroundColor = style.key
        codeButton.setTitleColor(style.keyText, for: .normal)
        codeButton.layer.cornerRadius = 10
        codeButton.isHidden = true
        codeButton.addTarget(self, action: #selector(codeTapped), for: .touchUpInside)
        codeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(codeButton)
        codeButtonHeight = codeButton.heightAnchor.constraint(equalToConstant: 0)
        codeButtonHeight?.isActive = true

        table.dataSource = self
        table.delegate = self
        table.backgroundColor = style.background
        table.separatorColor = style.separator
        table.rowHeight = 52
        table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "entry")
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)

        emptyLabel.text = String(localized: "还没有复制记录。复制一段文字后打开键盘，这里会出现。")
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = style.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            crossRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            crossRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusLabel.topAnchor.constraint(equalTo: crossRow.bottomAnchor, constant: 2),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            codeButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            codeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            codeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            table.topAnchor.constraint(equalTo: codeButton.bottomAnchor, constant: 4),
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
        // hex-mod v2: 最新复制是验证码时置顶显示，点按直接填入。
        currentCode = ClipboardHistoryStore.shared.currentVerificationCode()
        if let currentCode {
            codeButton.setTitle(String(localized: "验证码 \(currentCode) — 点按填入"), for: .normal)
            codeButton.isHidden = false
            codeButtonHeight?.constant = 40
        } else {
            codeButton.isHidden = true
            codeButtonHeight?.constant = 0
        }
        emptyLabel.isHidden = !entries.isEmpty
        table.isHidden = entries.isEmpty
        table.reloadData()
    }

    @objc private func codeTapped() {
        guard let currentCode else { return }
        onPick?(currentCode)
    }

    @objc private func doneTapped() { onClose?() }

    @objc private func clearTapped() {
        ClipboardHistoryStore.shared.clear()
        reload()
    }

    // hex-mod
    @objc private func fetchPCClipboard() {
        statusLabel.text = String(localized: "正在拉取电脑剪贴板…")
        onFetchPCClipboard? { [weak self] text in
            guard let self else { return }
            if let text {
                self.pcClipboardText = text
                self.statusLabel.text = String(localized: "已拉取电脑剪贴板，点第一行上屏。")
                self.table.isHidden = false
                self.emptyLabel.isHidden = true
                self.table.reloadData()
            } else {
                self.statusLabel.text = String(localized: "拉取失败：检查电脑端程序与令牌。")
            }
        }
    }

    @objc private func sendClipboardImage() {
        statusLabel.text = String(localized: "正在发送图片…")
        onSendClipboardImage?({ [weak self] fraction in
            self?.statusLabel.text = String(localized: "发送中 \(Int(fraction * 100))%")
        }, { [weak self] ok in
            self?.statusLabel.text = ok
                ? String(localized: "图片已发到电脑。")
                : String(localized: "发送失败：剪贴板里可能没有图片，或电脑端未就绪。")
        })
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        entries.count + (pcClipboardText == nil ? 0 : 1)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        let row = indexPath.row - (pcClipboardText == nil ? 0 : 1)
        guard entries.indices.contains(row) else { return nil }
        let send = UIContextualAction(style: .normal, title: String(localized: "发电脑")) { [weak self] _, _, done in
            if let self { self.onSendToPC?(self.entries[row].text) }
            done(true)
        }
        send.backgroundColor = style.accent
        return UISwipeActionsConfiguration(actions: [send])
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: indexPath)
        var content = cell.defaultContentConfiguration()
        // hex-mod: 第一行是刚拉取的电脑剪贴板。
        if indexPath.row == 0, let pcClipboardText {
            content.text = pcClipboardText
            content.secondaryText = String(localized: "来自电脑剪贴板")
        } else {
            content.text = entries[indexPath.row - (pcClipboardText == nil ? 0 : 1)].text
        }
        content.textProperties.numberOfLines = 2
        content.textProperties.font = .systemFont(ofSize: 14)
        content.textProperties.color = style.text
        content.secondaryTextProperties.color = style.secondaryText
        cell.backgroundColor = style.background
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        if indexPath.row == 0, let pcClipboardText {
            onPick?(pcClipboardText)
            return
        }
        onPick?(entries[indexPath.row - (pcClipboardText == nil ? 0 : 1)].text)
    }

    func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        guard editingStyle == .delete else { return }
        let row = indexPath.row - (pcClipboardText == nil ? 0 : 1)
        guard entries.indices.contains(row) else { return }
        ClipboardHistoryStore.shared.remove(entries[row])
        reload()
    }
}
