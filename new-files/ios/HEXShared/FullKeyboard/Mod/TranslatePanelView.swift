import UIKit

// hex-mod route2 M5: 离线翻译面板（微信式四要素：语言对+交换、输入区、
// 状态行、结果区+上屏）。面板文本经 PanelTextTarget 由键盘引擎驱动，
// 上屏走 FullKeyboardView.modCommitTranslateResult。

@MainActor
final class TranslatePanelView: UIView, ModLiftPanel {
    let target = PanelTextTarget()
    var onCommit: (() -> Void)?
    var onCollapse: (() -> Void)?
    var hasFullAccess = false {
        didSet { pasteButton.isHidden = !hasFullAccess }
    }
    var palette = FullKeyboardPalette(isDark: false) {
        didSet { applyPalette() }
    }

    private(set) var resultText = ""
    private(set) var statusText = ""
    private var forcedDirection: SentenceTranslator.Direction?
    private var lastSourceText = ""
    private var generation: UInt64 = 0
    private var debounceWork: DispatchWorkItem?

    private let pairButton = UIButton(type: .system)
    private let swapButton = UIButton(type: .system)
    private let collapseButton = UIButton(type: .system)
    private let pasteButton = UIButton(type: .system)
    private let commitButton = UIButton(type: .system)
    private let inputContainer = UIView()
    private let placeholderLabel = UILabel()
    private let statusLabel = UILabel()
    private let resultLabel = UILabel()
    private let resultContainer = UIView()

    var modRequiredHeight: CGFloat { 188 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
        target.onChange = { [weak self] in self?.scheduleTranslate() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        pairButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        pairButton.addAction(UIAction { [weak self] _ in self?.showPairMenu() }, for: .primaryActionTriggered)
        swapButton.setImage(UIImage(systemName: "arrow.left.arrow.right"), for: .normal)
        swapButton.accessibilityLabel = "交换语言"
        swapButton.addAction(UIAction { [weak self] _ in self?.swapDirection() }, for: .primaryActionTriggered)
        collapseButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        collapseButton.accessibilityLabel = "收起翻译面板"
        collapseButton.addAction(UIAction { [weak self] _ in self?.onCollapse?() }, for: .primaryActionTriggered)
        pasteButton.setImage(UIImage(systemName: "doc.on.clipboard"), for: .normal)
        pasteButton.accessibilityLabel = "粘贴"
        pasteButton.isHidden = true
        pasteButton.addAction(UIAction { [weak self] _ in self?.paste() }, for: .primaryActionTriggered)
        commitButton.setTitle("上屏", for: .normal)
        commitButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        commitButton.addAction(UIAction { [weak self] _ in self?.onCommit?() }, for: .primaryActionTriggered)

        inputContainer.layer.cornerRadius = 10
        inputContainer.layer.borderWidth = 1
        placeholderLabel.text = "输入要翻译的内容"
        placeholderLabel.font = .systemFont(ofSize: 16)
        statusLabel.font = .systemFont(ofSize: 12)
        resultLabel.font = .systemFont(ofSize: 16)
        resultLabel.numberOfLines = 0
        resultContainer.layer.cornerRadius = 10

        for view in [pairButton, swapButton, collapseButton, inputContainer, placeholderLabel,
                     pasteButton, statusLabel, resultContainer, resultLabel, commitButton] as [UIView] {
            addSubview(view)
        }
        inputContainer.addSubview(target.textView)
        applyPalette()
        refreshPairTitle()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop
        inputContainer.backgroundColor = palette.keyFill
        inputContainer.layer.borderColor = palette.pinyinCandidateInk.withAlphaComponent(0.2).cgColor
        resultContainer.backgroundColor = palette.keyFill
        target.textView.textColor = palette.pinyinCandidateInk
        placeholderLabel.textColor = palette.pinyinCandidateInk.withAlphaComponent(0.4)
        statusLabel.textColor = palette.pinyinCandidateInk.withAlphaComponent(0.55)
        resultLabel.textColor = palette.pinyinCandidateInk
        pairButton.setTitleColor(palette.pinyinCandidateInk, for: .normal)
        swapButton.tintColor = palette.pinyinCandidateInk
        collapseButton.tintColor = palette.pinyinCandidateInk
        pasteButton.tintColor = palette.pinyinCandidateInk
        commitButton.setTitleColor(palette.pinyinCandidateInk, for: .normal)
        commitButton.backgroundColor = palette.pinyinCandidateInk.withAlphaComponent(0.12)
        commitButton.layer.cornerRadius = 8
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let headerY: CGFloat = 6
        let pairWidth = pairButton.sizeThatFits(CGSize(width: width, height: 30)).width + 12
        pairButton.frame = CGRect(x: 8, y: headerY, width: pairWidth, height: 30)
        swapButton.frame = CGRect(x: pairWidth + 10, y: headerY, width: 36, height: 30)
        collapseButton.frame = CGRect(x: width - 44, y: headerY, width: 36, height: 30)
        let inputY = headerY + 36
        inputContainer.frame = CGRect(x: 8, y: inputY, width: width - 16, height: 62)
        target.textView.frame = inputContainer.bounds
        placeholderLabel.frame = CGRect(x: 20, y: inputY + 10, width: width - 80, height: 22)
        pasteButton.frame = CGRect(x: width - 52, y: inputY + 8, width: 36, height: 30)
        statusLabel.frame = CGRect(x: 12, y: inputY + 66, width: width - 24, height: 16)
        let resultY = inputY + 86
        resultContainer.frame = CGRect(x: 8, y: resultY, width: width - 16, height: 48)
        resultLabel.frame = CGRect(x: 16, y: resultY + 6, width: width - 110, height: 36)
        commitButton.frame = CGRect(x: width - 84, y: resultY + 6, width: 68, height: 36)
    }

    // MARK: - 翻译调度

    /// 引擎刷新时调用：源文本变化则防抖重译。
    func refreshFromEngine() {
        placeholderLabel.isHidden = !target.committedText.isEmpty || !(target.textView.text ?? "").isEmpty
        scheduleTranslate()
    }

    private func scheduleTranslate() {
        let source = target.committedText
        placeholderLabel.isHidden = !source.isEmpty || !(target.textView.text ?? "").isEmpty
        guard source != lastSourceText else { return }
        lastSourceText = source
        generation &+= 1
        let gen = generation
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen else { return }
            self.runTranslate(generation: gen)
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// 立即翻译当前源文本（上屏前重译用），完成后回调结果。
    func translateNow(completion: @escaping (String) -> Void) {
        generation &+= 1
        let gen = generation
        let source = target.committedText
        lastSourceText = source
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await SentenceTranslator.shared.translate(
                text: source, target: BilingualStore.shared.targetLanguage,
                forcedDirection: self.forcedDirection
            )
            guard self.generation == gen else { return }
            self.apply(result)
            completion(result.text)
        }
    }

    private func runTranslate(generation gen: UInt64) {
        let source = target.committedText
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen else { return }
            let result = await SentenceTranslator.shared.translate(
                text: source, target: BilingualStore.shared.targetLanguage,
                forcedDirection: self.forcedDirection
            )
            guard self.generation == gen else { return }
            self.apply(result)
        }
    }

    private func apply(_ result: SentenceTranslator.Result) {
        resultText = result.text
        resultLabel.text = result.text
        statusText = target.committedText.isEmpty ? "" : SentenceTranslator.statusText(for: result)
        statusLabel.text = statusText
        refreshPairTitle(direction: result.direction)
        setNeedsLayout()
    }

    func clearInput() {
        forcedDirection = nil
        target.replaceAll("")
        lastSourceText = ""
        resultText = ""
        resultLabel.text = ""
        statusText = ""
        statusLabel.text = ""
        refreshPairTitle()
    }

    // MARK: - 语言对

    private func refreshPairTitle(direction: SentenceTranslator.Direction? = nil) {
        let targetCode = BilingualStore.shared.targetLanguage
        let name = SentenceTranslator.pairs.first { $0.code == targetCode }?.name ?? targetCode
        let dir = direction ?? forcedDirection ?? SentenceTranslator.detectDirection(target.committedText)
        pairButton.setTitle(dir == .fromChinese ? "中文 → \(name)" : "\(name) → 中文", for: .normal)
        setNeedsLayout()
    }

    private func swapDirection() {
        let current = forcedDirection ?? SentenceTranslator.detectDirection(target.committedText)
        forcedDirection = current == .fromChinese ? .toChinese : .fromChinese
        lastSourceText = "\u{1}swap" // 强制重译
        refreshPairTitle(direction: forcedDirection)
        scheduleTranslate()
    }

    private func paste() {
        guard hasFullAccess, let text = UIPasteboard.general.string, !text.isEmpty else { return }
        forcedDirection = nil
        target.replaceAll(text)
    }

    private func showPairMenu() {
        let sheet = UIAlertController(title: "翻译语言", message: nil, preferredStyle: .actionSheet)
        for pair in SentenceTranslator.pairs {
            sheet.addAction(UIAlertAction(title: "中文 ⇄ \(pair.name)", style: .default) { [weak self] _ in
                BilingualStore.shared.setEnabled(true) // 选语言对即重新启用翻译候选
                BilingualStore.shared.setTargetLanguage(pair.code)
                self?.forcedDirection = nil
                self?.lastSourceText = "\u{1}pair"
                self?.refreshPairTitle()
                self?.scheduleTranslate()
            })
        }
        sheet.addAction(UIAlertAction(title: "关闭翻译候选", style: .destructive) { [weak self] _ in
            BilingualStore.shared.setEnabled(false)
            self?.onCollapse?()
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = pairButton
            popover.sourceRect = pairButton.bounds
        }
        modPresentAlert(sheet)
    }

    /// 键盘扩展内呈现弹窗：沿响应者链找视图控制器，兜底 window 根控制器。
    func modPresentAlert(_ alert: UIAlertController) {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController {
                controller.present(alert, animated: true)
                return
            }
            responder = current.next
        }
        window?.rootViewController?.present(alert, animated: true)
    }

    #if targetEnvironment(simulator)
    // hex-mod route2 M5: 普查访问器。
    var modInputText: String { target.committedText }
    var modResultText: String { resultText }
    var modStatusText: String { statusText }
    var modPairTitle: String { pairButton.title(for: .normal) ?? "" }
    var modCommitButton: UIButton { commitButton }
    var modPasteButton: UIButton { pasteButton }
    var modSwapButton: UIButton { swapButton }
    var modCollapseButton: UIButton { collapseButton }
    var modPairButton: UIButton { pairButton }
    func modSetInput(_ text: String) { target.replaceAll(text) }
    func modTapCommit() { onCommit?() }
    func modTapSwap() { swapDirection() }
    #endif
}

// MARK: - FullKeyboardView 装配

extension ModPanelKind {
    static let translate = ModPanelKind("translate")
}

@MainActor
private var cachedTranslatePanel: TranslatePanelView?

@MainActor
extension FullKeyboardView {
    func modSetUpTranslatePanel() {
        ModToolCatalog.register(ModToolDescriptor(
            id: "translate", title: "翻译", symbolName: "character.bubble", needsFullAccess: false
        ))
        ModToolActions.register(id: "translate") { view in
            view.modPresentTranslatePanel()
        }
        modPanels.factories[.translate] = { [weak self] in
            let panel = cachedTranslatePanel ?? TranslatePanelView()
            cachedTranslatePanel = panel
            panel.palette = self?.palette ?? FullKeyboardPalette(isDark: false)
            panel.hasFullAccess = self?.model.hasFullAccess ?? false
            panel.onCollapse = { [weak self] in self?.modPanels.dismiss() }
            panel.onCommit = { [weak self] in self?.modCommitTranslateResult() }
            return panel
        }
        let previousOnDismiss = modPanels.onDismiss
        modPanels.onDismiss = { [weak self] kind in
            previousOnDismiss?(kind)
            if kind == .translate { self?.modClearPanelOverride() }
        }
    }

    func modPresentTranslatePanel() {
        guard ModSwitch.translatePanel else { return }
        engine.commitKeyboardComposition() // 先落宿主组字，再切面板目标
        modPresentPanel(.translate)
        guard let panel = modPanels.presentedView as? TranslatePanelView else { return }
        panel.hasFullAccess = model.hasFullAccess
        engine.panelTargetOverride = panel.target
        panel.refreshFromEngine()
        refreshStrip()
    }

    /// 面板关闭：先把面板内组字落进面板文本，再清 override（宿主文本不受影响）。
    func modClearPanelOverride() {
        guard engine.panelTargetOverride != nil else { return }
        engine.commitKeyboardComposition()
        engine.panelTargetOverride = nil
        refreshStrip()
    }

    func modRefreshTranslatePanel() {
        guard let panel = modPanels.presentedView as? TranslatePanelView else { return }
        panel.refreshFromEngine()
    }

    /// 上屏：面板内组字先落首选候选→重译→清 override 上屏→恢复 override，面板保持打开。
    func modCommitTranslateResult() {
        guard let panel = modPanels.presentedView as? TranslatePanelView else { return }
        if engine.pinyin.candidates != nil {
            _ = engine.commitPinyinFirstCandidate()
        }
        panel.translateNow { [weak self, weak panel] result in
            guard let self, let panel, !result.isEmpty else { return }
            engine.panelTargetOverride = nil
            modInsertFromPanel(result)
            engine.panelTargetOverride = panel.target
            panel.clearInput()
            refreshStrip()
        }
    }
}
