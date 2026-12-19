import UIKit

// hex-mod route2 M8: 键盘内「发送到电脑」面板。F4 纪律：内容区滚动、
// 发送钮固定在底部操作栏——内屏 243.1pt 与高度系数 0.7/1.0/1.3 下发送钮
// 恒可达；未配置时面板内直接填地址/令牌/中继，不再静默无响应。
// 确定性帧布局（不用约束堆叠），行高 ≥44 供坐标级 hitTest 门断言。
@MainActor
final class CrossDevicePanelView: UIView, UITextFieldDelegate, ModLiftPanel {
    var modRequiredHeight: CGFloat { 320 }
    var onClose: (() -> Void)?
    /// 拉取到的电脑剪贴板文本上屏（由键盘接线插入宿主框）。
    var onInsertText: ((String) -> Void)?
    /// 面板打开时宿主框的待发文本（选中文本优先，否则光标前文本）。
    var initialText: String = "" {
        didSet { if textView.text.isEmpty { textView.text = initialText } }
    }
    var hasFullAccess = false {
        didSet { refreshStatus() }
    }

    private var palette: FullKeyboardPalette
    private let store: CrossDeviceStore
    private let client: CrossDeviceClient

    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let scrollView = UIScrollView()
    private let modeControl = UISegmentedControl(items: CrossDeviceStore.Mode.allCases.map(\.title))
    private let addressField = UITextField()
    private let relayField = UITextField()
    private let tokenField = UITextField()
    private let autoSendSwitch = UISwitch()
    private let autoSendLabel = UILabel()
    private let textView = UITextView()
    private let imageButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let hintLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let sendButton = UIButton(type: .system)
    private let fetchButton = UIButton(type: .system)
    private var sending = false

    /// 面板希望总高：滚动内容在矮面板下滚动，操作栏恒在底部。
    static let requiredHeight: CGFloat = 380

    init(palette: FullKeyboardPalette, store: CrossDeviceStore = .shared) {
        self.palette = palette
        self.store = store
        self.client = CrossDeviceClient(store: store)
        super.init(frame: .zero)
        clipsToBounds = true
        accessibilityIdentifier = "mod-crossdevice-panel"

        titleLabel.text = String(localized: "发送到电脑")
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        addSubview(titleLabel)

        closeButton.setTitle(String(localized: "关闭"), for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        closeButton.accessibilityIdentifier = "mod-crossdevice-close"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        addSubview(scrollView)

        modeControl.selectedSegmentIndex = CrossDeviceStore.Mode.allCases.firstIndex(of: store.mode) ?? 0
        modeControl.accessibilityIdentifier = "mod-crossdevice-mode"
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        scrollView.addSubview(modeControl)

        configureField(addressField, placeholder: String(localized: "电脑地址，如 192.168.1.10"), id: "mod-crossdevice-address")
        addressField.text = store.pcAddress
        addressField.keyboardType = .URL
        addressField.autocapitalizationType = .none
        addressField.autocorrectionType = .no
        scrollView.addSubview(addressField)

        configureField(relayField, placeholder: String(localized: "中继地址"), id: "mod-crossdevice-relay")
        relayField.text = store.relayURL
        relayField.keyboardType = .URL
        relayField.autocapitalizationType = .none
        relayField.autocorrectionType = .no
        scrollView.addSubview(relayField)

        configureField(tokenField, placeholder: String(localized: "令牌"), id: "mod-crossdevice-token")
        tokenField.text = store.token
        tokenField.isSecureTextEntry = true
        tokenField.autocapitalizationType = .none
        tokenField.autocorrectionType = .no
        scrollView.addSubview(tokenField)

        autoSendLabel.text = String(localized: "上屏自动同步到电脑")
        autoSendLabel.font = .systemFont(ofSize: 15)
        scrollView.addSubview(autoSendLabel)
        autoSendSwitch.isOn = store.autoSend
        autoSendSwitch.accessibilityIdentifier = "mod-crossdevice-autosend"
        autoSendSwitch.addTarget(self, action: #selector(autoSendChanged), for: .valueChanged)
        scrollView.addSubview(autoSendSwitch)

        textView.font = .systemFont(ofSize: 15)
        textView.accessibilityIdentifier = "mod-crossdevice-text"
        textView.layer.cornerRadius = 10
        textView.layer.borderWidth = 1
        scrollView.addSubview(textView)

        imageButton.setTitle(String(localized: "发送剪贴板图片"), for: .normal)
        imageButton.titleLabel?.font = .systemFont(ofSize: 15)
        imageButton.accessibilityIdentifier = "mod-crossdevice-image"
        imageButton.addTarget(self, action: #selector(imageTapped), for: .touchUpInside)
        scrollView.addSubview(imageButton)

        progressView.isHidden = true
        scrollView.addSubview(progressView)

        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        statusLabel.numberOfLines = 0
        statusLabel.accessibilityIdentifier = "mod-crossdevice-status"
        scrollView.addSubview(statusLabel)

        hintLabel.font = .systemFont(ofSize: 13)
        hintLabel.numberOfLines = 0
        hintLabel.text = String(localized: "键盘与主 App 各存一份配置（全能签下不共享）；文件传输在主 App「文件传输」页。")
        scrollView.addSubview(hintLabel)

        sendButton.setTitle(String(localized: "发送到电脑"), for: .normal)
        sendButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        sendButton.setTitleColor(.white, for: .normal)
        sendButton.layer.cornerRadius = 12
        sendButton.accessibilityIdentifier = "mod-crossdevice-send"
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        addSubview(sendButton)

        fetchButton.setTitle(String(localized: "拉取电脑剪贴板"), for: .normal)
        fetchButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        fetchButton.layer.cornerRadius = 12
        fetchButton.accessibilityIdentifier = "mod-crossdevice-fetch"
        fetchButton.addTarget(self, action: #selector(fetchTapped), for: .touchUpInside)
        addSubview(fetchButton)

        applyPalette()
        refreshModeVisibility()
        refreshStatus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(palette: FullKeyboardPalette) {
        self.palette = palette
        applyPalette()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop
        titleLabel.textColor = palette.textBase
        closeButton.tintColor = palette.actionFill
        for field in [addressField, relayField, tokenField] {
            field.backgroundColor = palette.popupFill
            field.textColor = palette.textBase
            field.layer.borderColor = palette.separator.cgColor
        }
        textView.backgroundColor = palette.popupFill
        textView.textColor = palette.textBase
        textView.layer.borderColor = palette.separator.cgColor
        autoSendLabel.textColor = palette.textBase
        statusLabel.textColor = palette.textBase
        hintLabel.textColor = palette.textMuted
        sendButton.backgroundColor = palette.actionFill
        fetchButton.backgroundColor = palette.keyFill
        fetchButton.setTitleColor(palette.textBase, for: .normal)
        imageButton.tintColor = palette.actionFill
    }

    private func configureField(_ field: UITextField, placeholder: String, id: String) {
        field.placeholder = placeholder
        field.font = .systemFont(ofSize: 15)
        field.borderStyle = .none
        field.layer.cornerRadius = 10
        field.layer.borderWidth = 1
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .done
        field.delegate = self
        field.accessibilityIdentifier = id
        field.addTarget(self, action: #selector(fieldChanged(_:)), for: .editingChanged)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin: CGFloat = 16
        let width = bounds.width
        let contentWidth = min(width - margin * 2, 560)
        let x0 = (width - contentWidth) / 2

        let headerHeight: CGFloat = 48
        titleLabel.frame = CGRect(x: x0, y: 4, width: contentWidth - 80, height: headerHeight)
        closeButton.frame = CGRect(x: x0 + contentWidth - 72, y: 4, width: 72, height: headerHeight)

        // 底部操作栏恒定：发送钮在任何高度下可达（F4）。
        let actionHeight: CGFloat = 52
        let actionY = bounds.height - actionHeight - 10
        let half = (contentWidth - 10) / 2
        fetchButton.frame = CGRect(x: x0, y: actionY, width: half, height: actionHeight)
        sendButton.frame = CGRect(x: x0 + half + 10, y: actionY, width: half, height: actionHeight)

        let scrollTop = headerHeight + 8
        scrollView.frame = CGRect(x: 0, y: scrollTop, width: width, height: max(0, actionY - 8 - scrollTop))

        var y: CGFloat = 0
        let row: CGFloat = 48
        let gap: CGFloat = 10
        modeControl.frame = CGRect(x: x0, y: y, width: contentWidth, height: 44)
        y += 44 + gap
        if !addressField.isHidden {
            addressField.frame = CGRect(x: x0, y: y, width: contentWidth, height: row)
            y += row + gap
        }
        if !relayField.isHidden {
            relayField.frame = CGRect(x: x0, y: y, width: contentWidth, height: row)
            y += row + gap
        }
        tokenField.frame = CGRect(x: x0, y: y, width: contentWidth, height: row)
        y += row + gap
        autoSendLabel.frame = CGRect(x: x0, y: y, width: contentWidth - 60, height: row)
        autoSendSwitch.frame = CGRect(x: x0 + contentWidth - 52, y: y + (row - 31) / 2, width: 52, height: 31)
        y += row + gap
        textView.frame = CGRect(x: x0, y: y, width: contentWidth, height: 76)
        y += 76 + gap
        imageButton.frame = CGRect(x: x0, y: y, width: contentWidth, height: row)
        y += row + gap
        progressView.frame = CGRect(x: x0, y: y, width: contentWidth, height: 6)
        y += 6 + gap
        let statusHeight = statusLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height
        statusLabel.frame = CGRect(x: x0, y: y, width: contentWidth, height: max(20, statusHeight))
        y += max(20, statusHeight) + gap
        let hintHeight = hintLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height
        hintLabel.frame = CGRect(x: x0, y: y, width: contentWidth, height: hintHeight)
        y += hintHeight + 12
        scrollView.contentSize = CGSize(width: width, height: y)
    }

    // MARK: 门禁探针

    var modSendButtonFrame: CGRect { sendButton.frame }
    var modActionBarVisible: Bool {
        bounds.contains(sendButton.frame) && bounds.contains(fetchButton.frame)
            && sendButton.frame.height >= 44
    }
    var modStatusText: String { statusLabel.text ?? "" }
    var modScrollContentHeight: CGFloat { scrollView.contentSize.height }

    // MARK: 动作

    @objc private func closeTapped() {
        endEditing(true)
        onClose?()
    }

    @objc private func modeChanged() {
        let mode = CrossDeviceStore.Mode.allCases[modeControl.selectedSegmentIndex]
        store.setMode(mode)
        refreshModeVisibility()
        statusLabel.text = nil
        refreshStatus()
        setNeedsLayout()
    }

    @objc private func fieldChanged(_ field: UITextField) {
        switch field {
        case addressField: store.setPCAddress(field.text ?? "")
        case relayField: store.setRelayURL(field.text ?? "")
        case tokenField: store.setToken(field.text ?? "")
        default: break
        }
        if store.isConfigured { statusLabel.text = nil }
        refreshStatus()
    }

    @objc private func autoSendChanged() {
        store.setAutoSend(autoSendSwitch.isOn)
        refreshStatus()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func refreshModeVisibility() {
        addressField.isHidden = store.mode != .lan
        relayField.isHidden = store.mode != .relay
    }

    private func refreshStatus() {
        if !hasFullAccess {
            statusLabel.text = String(localized: "跨屏发送需要完全访问（设置 › 通用 › 键盘 › Hex › 完全访问）")
        } else if let missing = store.missingDescription {
            statusLabel.text = missing
        } else if statusLabel.text?.isEmpty != false {
            // 只在无状态文案时填就绪提示，不覆盖发送结果。
            statusLabel.text = String(localized: "已配置，可发送")
        }
        sendButton.isEnabled = !sending
        fetchButton.isEnabled = !sending
        sendButton.alpha = sending ? 0.5 : 1
        fetchButton.alpha = sending ? 0.5 : 1
        setNeedsLayout()
    }

    private func setStatus(_ text: String) {
        statusLabel.text = text
        setNeedsLayout()
    }

    @objc private func sendTapped() {
        guard !sending else { return }
        guard hasFullAccess else { refreshStatus(); return }
        let text = textView.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setStatus(CrossDeviceResult.emptyText.userMessage)
            return
        }
        sending = true
        refreshStatus()
        setStatus(String(localized: "发送中…"))
        Task { [weak self] in
            guard let self else { return }
            let result = await self.client.sendText(text, kind: "input")
            self.sending = false
            self.setStatus(result.userMessage)
            self.refreshStatus()
        }
    }

    @objc private func fetchTapped() {
        guard !sending else { return }
        guard hasFullAccess else { refreshStatus(); return }
        sending = true
        refreshStatus()
        setStatus(String(localized: "拉取中…"))
        Task { [weak self] in
            guard let self else { return }
            let (text, result) = await self.client.fetchPCClipboard()
            self.sending = false
            if let text {
                self.textView.text = text
                self.onInsertText?(text)
                self.setStatus(String(localized: "已拉取并上屏"))
            } else {
                self.setStatus(result.userMessage)
            }
            self.refreshStatus()
        }
    }

    @objc private func imageTapped() {
        guard !sending else { return }
        guard hasFullAccess else { refreshStatus(); return }
        guard let image = UIPasteboard.general.image, let data = image.pngData() else {
            setStatus(String(localized: "剪贴板里没有图片"))
            return
        }
        guard data.count <= CrossDeviceClient.maxFileBytes else {
            setStatus(CrossDeviceResult.tooLarge.userMessage)
            return
        }
        sending = true
        progressView.isHidden = false
        progressView.progress = 0
        refreshStatus()
        setStatus(String(localized: "图片发送中…"))
        Task { [weak self] in
            guard let self else { return }
            let result = await self.client.sendFile(data: data, name: "clipboard-image.png") { fraction in
                self.progressView.progress = Float(fraction)
            }
            self.sending = false
            self.progressView.isHidden = true
            self.setStatus(result.userMessage)
            self.refreshStatus()
        }
    }
}

// MARK: - 键盘接线（FullKeyboardView 扩展，新文件承载）

extension ModPanelKind {
    static let crossdevice = ModPanelKind("crossdevice")
}

@MainActor
extension FullKeyboardView {
    /// M8 装配：工具目录 + 动作 + 面板工厂 + 设置行 + 自动同步接线。
    func modSetUpCrossDevice() {
        ModToolCatalog.register(ModToolDescriptor(
            id: "crossdevice", title: "发送到电脑", symbolName: "paperplane", needsFullAccess: true
        ))
        ModToolActions.register(id: "crossdevice") { view in
            view.modPresentCrossDevicePanel()
        }
        modPanels.factories[.crossdevice] = { [weak self] in
            let panel = CrossDevicePanelView(palette: self?.palette ?? FullKeyboardPalette(isDark: false))
            panel.hasFullAccess = self?.model.hasFullAccess ?? false
            let selected = self?.engine.target.selectedText ?? ""
            panel.initialText = selected.isEmpty
                ? (self?.engine.target.documentContextBeforeInput ?? "") : selected
            panel.onClose = { [weak self] in self?.modPanels.dismiss() }
            panel.onInsertText = { [weak self] text in self?.modInsertFromPanel(text) }
            return panel
        }
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "crossdevice", title: "跨设备传输") { [weak self] in
            [.action(id: "crossdevice-open", title: "发送到电脑", detail: "文本与剪贴板图片，局域网或中继", buttonTitle: "打开") {
                self?.modPresentCrossDevicePanel()
            }]
        })
        modWireCrossDevice()
    }

    func modPresentCrossDevicePanel() {
        guard ModSwitch.crossDevice else { return }
        modPresentPanel(.crossdevice)
        if let panel = modPanels.presentedView as? CrossDevicePanelView {
            panel.apply(palette: palette)
            panel.hasFullAccess = model.hasFullAccess
        }
    }

    /// 上屏自动同步接线：链式包装 engine.onEdit，去抖后发送新增上屏片段。
    /// 开关关（ModSwitch 或 autoSend）时回调直通原 onEdit，行为与原版一致。
    func modWireCrossDevice() {
        let previous = engine.onEdit
        engine.onEdit = { [weak self] in
            previous?()
            self?.modCrossDeviceNoteEdit()
        }
    }

    private static var crossDeviceSyncKey: UInt8 = 0

    private var crossDeviceSync: CrossDeviceAutoSync {
        if let sync = objc_getAssociatedObject(self, &Self.crossDeviceSyncKey) as? CrossDeviceAutoSync {
            return sync
        }
        let sync = CrossDeviceAutoSync()
        objc_setAssociatedObject(self, &Self.crossDeviceSyncKey, sync, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return sync
    }

    private func modCrossDeviceNoteEdit() {
        guard ModSwitch.crossDevice else { return }
        let store = CrossDeviceStore.shared
        guard store.autoSend, store.isConfigured, model.hasFullAccess else { return }
        crossDeviceSync.noteEdit(currentBefore: engine.target.documentContextBeforeInput ?? "") { segment in
            Task { _ = await CrossDeviceClient().sendText(segment, kind: "input") }
        }
    }
}

/// 自动同步的片段计算：以光标前文本快照求新增后缀，去抖 1.2s 后发送。
@MainActor
final class CrossDeviceAutoSync {
    private var lastBefore = ""
    private var work: DispatchWorkItem?

    func noteEdit(currentBefore: String, send: @escaping @MainActor (String) -> Void) {
        let segment: String
        if currentBefore.hasPrefix(lastBefore) {
            segment = String(currentBefore.dropFirst(lastBefore.count))
        } else {
            // 字段切换或删除：以当前全文为新基线，不补发历史。
            lastBefore = currentBefore
            return
        }
        guard !segment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            lastBefore = currentBefore
            return
        }
        work?.cancel()
        let pending = segment
        let baseline = currentBefore
        let item = DispatchWorkItem { [weak self] in
            self?.lastBefore = baseline
            send(pending)
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }
}
