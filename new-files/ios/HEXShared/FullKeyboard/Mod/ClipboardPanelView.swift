import UIKit

// hex-mod route2 M6: 剪贴板面板（Quikk 式卡片：验证码卡/置顶/历史，
// 左滑删除+置顶、长按菜单、清空二段确认）。发到电脑/从电脑拉为跨设备
// 模块（M8）接线，本批给可见状态文案，不做静默无响应。

@MainActor
final class ClipboardPanelView: UIView, ModLiftPanel, UITableViewDataSource, UITableViewDelegate {
    var onPick: ((String) -> Void)?
    var onCollapse: (() -> Void)?
    var hasFullAccess = false
    var palette = FullKeyboardPalette(isDark: false) {
        didSet { applyPalette(); table.reloadData() }
    }

    private let titleLabel = UILabel()
    private let addButton = UIButton(type: .system)
    private let computerButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let collapseButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let emptyLabel = UILabel()
    private let table = UITableView(frame: .zero, style: .plain)
    private var clearArmed = false
    private var clearResetWork: DispatchWorkItem?

    var modRequiredHeight: CGFloat { 280 }

    private enum Section: Int, CaseIterable {
        case code, pinned, history
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        addButton.setImage(UIImage(systemName: "plus"), for: .normal)
        addButton.accessibilityLabel = "保存当前剪贴板为置顶"
        addButton.addAction(UIAction { [weak self] _ in self?.addTapped() }, for: .primaryActionTriggered)
        computerButton.setImage(UIImage(systemName: "desktopcomputer"), for: .normal)
        computerButton.accessibilityLabel = "发到电脑"
        computerButton.addAction(UIAction { [weak self] _ in
            self?.showStatus("发到电脑将在跨设备模块启用")
        }, for: .primaryActionTriggered)
        clearButton.setTitle("清空", for: .normal)
        clearButton.titleLabel?.font = .systemFont(ofSize: 13)
        clearButton.addAction(UIAction { [weak self] _ in self?.clearTapped() }, for: .primaryActionTriggered)
        collapseButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        collapseButton.accessibilityLabel = "收起剪贴板面板"
        collapseButton.addAction(UIAction { [weak self] _ in self?.onCollapse?() }, for: .primaryActionTriggered)
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textAlignment = .center
        emptyLabel.text = "暂无剪贴板记录\n复制文本后打开键盘即可收集"
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.register(ClipboardCardCell.self, forCellReuseIdentifier: "card")
        table.register(ClipboardCodeCell.self, forCellReuseIdentifier: "code")
        for view in [titleLabel, addButton, computerButton, clearButton, collapseButton,
                     statusLabel, table, emptyLabel] as [UIView] {
            addSubview(view)
        }
        applyPalette()
        reload()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop
        titleLabel.textColor = palette.pinyinCandidateInk
        statusLabel.textColor = palette.pinyinCandidateInk.withAlphaComponent(0.6)
        emptyLabel.textColor = palette.pinyinCandidateInk.withAlphaComponent(0.5)
        for button in [addButton, computerButton, clearButton, collapseButton] {
            button.tintColor = palette.pinyinCandidateInk
            button.setTitleColor(palette.pinyinCandidateInk, for: .normal)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        titleLabel.frame = CGRect(x: 12, y: 8, width: width - 190, height: 24)
        addButton.frame = CGRect(x: width - 176, y: 4, width: 34, height: 32)
        computerButton.frame = CGRect(x: width - 140, y: 4, width: 34, height: 32)
        clearButton.frame = CGRect(x: width - 104, y: 4, width: 52, height: 32)
        collapseButton.frame = CGRect(x: width - 48, y: 4, width: 36, height: 32)
        statusLabel.frame = CGRect(x: 12, y: 36, width: width - 24, height: 16)
        table.frame = CGRect(x: 0, y: 54, width: width, height: max(0, bounds.height - 54))
        emptyLabel.frame = table.frame.insetBy(dx: 24, dy: 40)
    }

    func reload() {
        let store = ClipboardHistoryStore.shared
        titleLabel.text = "剪贴板 · 置顶 \(store.pinnedEntries.count) · 历史 \(store.historyEntries.count)"
        emptyLabel.isHidden = !store.isEmpty
        table.isHidden = store.isEmpty
        table.reloadData()
        setNeedsLayout()
    }

    private func showStatus(_ text: String) {
        statusLabel.text = text
    }

    private func addTapped() {
        if ClipboardHistoryStore.shared.addPinnedFromPasteboard(hasFullAccess: hasFullAccess) {
            showStatus("已保存为置顶")
        } else {
            showStatus(hasFullAccess ? "剪贴板为空" : "需要完全访问才能读取剪贴板")
        }
        reload()
    }

    private func clearTapped() {
        if clearArmed {
            clearArmed = false
            clearResetWork?.cancel()
            clearButton.setTitle("清空", for: .normal)
            ClipboardHistoryStore.shared.clearHistoryOnly()
            showStatus("历史已清空（置顶保留）")
            reload()
            return
        }
        clearArmed = true
        clearButton.setTitle("确认清空？", for: .normal)
        clearResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearArmed = false
            self?.clearButton.setTitle("清空", for: .normal)
        }
        clearResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    // MARK: - 表格

    func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let store = ClipboardHistoryStore.shared
        switch Section(rawValue: section) {
        case .code: return store.latestCode == nil ? 0 : 1
        case .pinned: return store.pinnedEntries.count
        case .history: return store.historyEntries.count
        case .none: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let store = ClipboardHistoryStore.shared
        switch Section(rawValue: indexPath.section) {
        case .code:
            let cell = tableView.dequeueReusableCell(withIdentifier: "code", for: indexPath) as! ClipboardCodeCell
            cell.configure(code: store.latestCode ?? "", palette: palette)
            return cell
        case .pinned:
            let cell = tableView.dequeueReusableCell(withIdentifier: "card", for: indexPath) as! ClipboardCardCell
            cell.configure(entry: store.pinnedEntries[indexPath.row], palette: palette)
            return cell
        case .history:
            let cell = tableView.dequeueReusableCell(withIdentifier: "card", for: indexPath) as! ClipboardCardCell
            cell.configure(entry: store.historyEntries[indexPath.row], palette: palette)
            return cell
        case .none:
            return UITableViewCell()
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let store = ClipboardHistoryStore.shared
        switch Section(rawValue: indexPath.section) {
        case .code:
            if let code = store.latestCode { onPick?(code) }
        case .pinned:
            onPick?(store.pinnedEntries[indexPath.row].text)
        case .history:
            onPick?(store.historyEntries[indexPath.row].text)
        case .none:
            break
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard let entry = entry(at: indexPath) else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            ClipboardHistoryStore.shared.delete(id: entry.id)
            self?.reload()
            done(true)
        }
        let pin = UIContextualAction(style: .normal, title: entry.pinned ? "取消置顶" : "置顶") { [weak self] _, _, done in
            ClipboardHistoryStore.shared.setPinned(!entry.pinned, id: entry.id)
            self?.reload()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete, pin])
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let entry = entry(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: entry.pinned ? "取消置顶" : "置顶", image: UIImage(systemName: "pin")) { _ in
                    ClipboardHistoryStore.shared.setPinned(!entry.pinned, id: entry.id)
                    self?.reload()
                },
                UIAction(title: "发到电脑", image: UIImage(systemName: "desktopcomputer")) { _ in
                    self?.showStatus("发到电脑将在跨设备模块启用")
                },
                UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    ClipboardHistoryStore.shared.delete(id: entry.id)
                    self?.reload()
                },
            ])
        }
    }

    private func entry(at indexPath: IndexPath) -> ClipboardHistoryStore.Entry? {
        let store = ClipboardHistoryStore.shared
        switch Section(rawValue: indexPath.section) {
        case .pinned:
            return store.pinnedEntries.indices.contains(indexPath.row) ? store.pinnedEntries[indexPath.row] : nil
        case .history:
            return store.historyEntries.indices.contains(indexPath.row) ? store.historyEntries[indexPath.row] : nil
        case .code, .none:
            return nil
        }
    }

    #if targetEnvironment(simulator)
    // hex-mod route2 M6: 普查访问器。
    var modTexts: [String] { ClipboardHistoryStore.shared.historyEntries.map(\.text) }
    var modPinnedTexts: [String] { ClipboardHistoryStore.shared.pinnedEntries.map(\.text) }
    var modCodeText: String? { ClipboardHistoryStore.shared.latestCode }
    var modCodeVisible: Bool { ClipboardHistoryStore.shared.latestCode != nil }
    var modEmptyVisible: Bool { !emptyLabel.isHidden }
    var modStatusText: String { statusLabel.text ?? "" }
    var modHeaderButtons: [UIButton] { [addButton, computerButton, clearButton, collapseButton] }
    var modRowHeights: [CGFloat] {
        layoutIfNeeded()
        return table.visibleCells.map { $0.frame.height }
    }
    func modTapEntry(text: String) {
        let store = ClipboardHistoryStore.shared
        if let entry = (store.pinnedEntries + store.historyEntries).first(where: { $0.text == text }) {
            onPick?(entry.text)
        }
    }
    func modPinEntry(text: String) {
        let store = ClipboardHistoryStore.shared
        if let entry = (store.pinnedEntries + store.historyEntries).first(where: { $0.text == text }) {
            store.setPinned(true, id: entry.id)
            reload()
        }
    }
    func modDeleteEntry(text: String) {
        let store = ClipboardHistoryStore.shared
        if let entry = (store.pinnedEntries + store.historyEntries).first(where: { $0.text == text }) {
            store.delete(id: entry.id)
            reload()
        }
    }
    func modClearTapped() { clearTapped() }
    func modAddTapped() { addTapped() }
    #endif
}

// MARK: - 卡片 cell

@MainActor
final class ClipboardCardCell: UITableViewCell {
    private let card = UIView()
    private let textLabel2 = UILabel()
    private let detailLabel = UILabel()
    private let pinIcon = UIImageView(image: UIImage(systemName: "pin.fill"))

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        card.layer.cornerRadius = 10
        textLabel2.numberOfLines = 3
        textLabel2.font = .systemFont(ofSize: 15)
        detailLabel.font = .systemFont(ofSize: 12)
        contentView.addSubview(card)
        card.addSubview(textLabel2)
        card.addSubview(detailLabel)
        card.addSubview(pinIcon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(entry: ClipboardHistoryStore.Entry, palette: FullKeyboardPalette) {
        card.backgroundColor = palette.keyFill
        textLabel2.text = entry.text
        textLabel2.textColor = palette.pinyinCandidateInk
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        detailLabel.text = "\(formatter.localizedString(for: entry.at, relativeTo: Date())) · 共 \(entry.text.count) 字"
        detailLabel.textColor = palette.pinyinCandidateInk.withAlphaComponent(0.55)
        pinIcon.tintColor = palette.pinyinCandidateInk.withAlphaComponent(0.6)
        pinIcon.isHidden = !entry.pinned
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = contentView.bounds.insetBy(dx: 10, dy: 4)
        let textHeight = min(58, max(20, textLabel2.sizeThatFits(CGSize(width: card.bounds.width - 52, height: 58)).height))
        textLabel2.frame = CGRect(x: 12, y: 8, width: card.bounds.width - 52, height: textHeight)
        detailLabel.frame = CGRect(x: 12, y: 10 + textHeight, width: card.bounds.width - 24, height: 16)
        pinIcon.frame = CGRect(x: card.bounds.width - 32, y: 10, width: 16, height: 16)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let textHeight = min(58, max(20, textLabel2.sizeThatFits(CGSize(width: size.width - 72, height: 58)).height))
        return CGSize(width: size.width, height: textHeight + 34)
    }
}

@MainActor
final class ClipboardCodeCell: UITableViewCell {
    private let card = UIView()
    private let codeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        card.layer.cornerRadius = 10
        codeLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        contentView.addSubview(card)
        card.addSubview(codeLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(code: String, palette: FullKeyboardPalette) {
        card.backgroundColor = palette.stripPillFill
        codeLabel.text = "验证码 \(code) · 点按填入"
        codeLabel.textColor = palette.stripPillText
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = contentView.bounds.insetBy(dx: 10, dy: 4)
        codeLabel.frame = card.bounds.insetBy(dx: 12, dy: 6)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: 52)
    }
}

// MARK: - FullKeyboardView 装配

extension ModPanelKind {
    static let clipboard = ModPanelKind("clipboard")
}

@MainActor
extension FullKeyboardView {
    func modSetUpClipboard() {
        ModToolCatalog.register(ModToolDescriptor(
            id: "clipboard", title: "剪贴板", symbolName: "list.clipboard", needsFullAccess: true
        ))
        ModToolActions.register(id: "clipboard") { view in
            view.modPresentClipboardPanel()
        }
        modPanels.factories[.clipboard] = { [weak self] in
            let panel = ClipboardPanelView()
            panel.palette = self?.palette ?? FullKeyboardPalette(isDark: false)
            panel.hasFullAccess = self?.model.hasFullAccess ?? false
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onPick = { [weak self] text in
                self?.modPanels.dismiss()
                self?.modInsertFromPanel(text)
            }
            panel.reload()
            return panel
        }
    }

    func modPresentClipboardPanel() {
        guard ModSwitch.clipboard else { return }
        ClipboardHistoryStore.shared.collectIfNeeded(hasFullAccess: model.hasFullAccess)
        modPresentPanel(.clipboard)
        if let panel = modPanels.presentedView as? ClipboardPanelView {
            panel.hasFullAccess = model.hasFullAccess
            panel.reload()
        }
    }
}
