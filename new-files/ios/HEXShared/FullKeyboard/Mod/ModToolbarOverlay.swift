import UIKit

// hex-mod route2 M-TB: 工具栏 overlay（新文件承载，原版条带三槽路径零改动）。
// overlay 挂在 KeyboardStripView 内左侧；组字/提示/芯片态自动让位隐藏；
// 可见时建议槽经 strip 的 modLeadingInset 右移让位（槽位几何仍归原版）。
// 长按仲裁 F3：overlay 几何上不与槽位重叠（槽位已右移），其长按只开编辑；
// 条带层长按听写由 FullKeyboardView.takesBarHold 钩子排除 overlay 区域。

@MainActor
final class ModToolbarOverlay: UIView {
    var onTool: ((String) -> Void)?
    var onEditTools: (() -> Void)?

    var palette = FullKeyboardPalette(isDark: false) {
        didSet { if palette != oldValue { applyPalette() } }
    }

    private var tools: [ModToolDescriptor] = []
    private var buttons: [UIButton] = []
    private var yielding = true

    static let buttonSize: CGFloat = 36
    static let spacing: CGFloat = 4
    static let leadingPadding: CGFloat = 6
    static let maxInlineTools = 5

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.5
        addGestureRecognizer(hold)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// overlay 占用的左侧宽度（隐藏时为 0，槽位不右移）。
    var leadingInset: CGFloat {
        guard !isHidden, !tools.isEmpty else { return 0 }
        let count = CGFloat(min(tools.count, Self.maxInlineTools))
        return Self.leadingPadding + count * Self.buttonSize + (count - 1) * Self.spacing + 8
    }

    /// 由 strip 在每次 update 后调用：yielding=true 时让位隐藏（组字/芯片/提示态）。
    func refresh(yielding: Bool, hasFullAccess: Bool) {
        self.yielding = yielding
        let next = ModToolStore.shared.visibleTools(hasFullAccess: hasFullAccess)
        if next != tools {
            tools = next
            rebuildButtons()
        }
        let show = ModSwitch.toolbar && ModSwitch.idleStrip
            && ModToolStore.shared.idleMode == .tools
            && !yielding && !tools.isEmpty
        if isHidden == show {
            isHidden = !show
            superview?.setNeedsLayout()
        }
    }

    private func rebuildButtons() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = tools.prefix(Self.maxInlineTools).map { tool in
            let button = UIButton(type: .custom)
            var config = UIButton.Configuration.plain()
            config.image = UIImage(
                systemName: tool.symbolName,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            )
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            button.configuration = config
            button.accessibilityLabel = tool.title
            button.accessibilityIdentifier = "mod-tool-\(tool.id)"
            button.addAction(UIAction { [weak self] _ in self?.onTool?(tool.id) }, for: .touchUpInside)
            addSubview(button)
            return button
        }
        applyPalette()
        setNeedsLayout()
    }

    private func applyPalette() {
        for button in buttons {
            button.configuration?.baseForegroundColor = palette.stripPillText
            button.configuration?.background.backgroundColor = palette.stripPillFill
            button.configuration?.background.cornerRadius = Self.buttonSize / 2
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let y = (bounds.height - Self.buttonSize) / 2
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(
                x: Self.leadingPadding + CGFloat(index) * (Self.buttonSize + Self.spacing),
                y: y, width: Self.buttonSize, height: Self.buttonSize
            )
        }
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        onEditTools?()
    }

    #if targetEnvironment(simulator)
    // hex-mod route2: 普查访问器——工具钮逐个（id/按钮），舞台做 window hitTest。
    var modToolButtons: [(id: String, button: UIButton)] {
        zip(tools, buttons).map { ($0.id, $1) }
    }
    var modIsYielding: Bool { get { yielding } }
    #endif
}

// MARK: - 更多网格

/// 「更多」网格面板：全部已注册工具（含被隐藏项），点按触发并关闭。
@MainActor
final class ModMoreGridView: UIView, ModLiftPanel {
    var onTool: ((String) -> Void)?
    var onCollapse: (() -> Void)?

    var palette = FullKeyboardPalette(isDark: false) {
        didSet { if palette != oldValue { applyPalette() } }
    }

    var modRequiredHeight: CGFloat { 168 }

    private let titleLabel = UILabel()
    private let collapseButton = UIButton(type: .custom)
    private var buttons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.text = "工具"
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
        rebuild()
        applyPalette()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func rebuild() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = ModToolStore.shared.orderedTools.map { tool in
            let button = UIButton(type: .custom)
            var config = UIButton.Configuration.plain()
            config.image = UIImage(
                systemName: tool.symbolName,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            )
            config.title = tool.title
            config.imagePlacement = .top
            config.imagePadding = 4
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .systemFont(ofSize: 11)
                return attributes
            }
            button.configuration = config
            button.accessibilityLabel = tool.title
            button.accessibilityIdentifier = "mod-more-\(tool.id)"
            button.addAction(UIAction { [weak self] _ in self?.onTool?(tool.id) }, for: .touchUpInside)
            addSubview(button)
            return button
        }
        applyPalette()
        setNeedsLayout()
    }

    private func applyPalette() {
        backgroundColor = palette.backdrop.withAlphaComponent(0.98)
        titleLabel.textColor = palette.stripPillText
        collapseButton.configuration?.baseForegroundColor = palette.stripPillText
        for button in buttons {
            button.configuration?.baseForegroundColor = palette.stripPillText
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 16, y: 8, width: 120, height: 24)
        collapseButton.frame = CGRect(x: bounds.width - 76, y: 6, width: 60, height: 28)
        let columns = max(1, Int(bounds.width / 76))
        let cellWidth = bounds.width / CGFloat(columns)
        for (index, button) in buttons.enumerated() {
            let column = index % columns
            let row = index / columns
            button.frame = CGRect(
                x: CGFloat(column) * cellWidth, y: 40 + CGFloat(row) * 64,
                width: cellWidth, height: 60
            )
        }
    }

    #if targetEnvironment(simulator)
    var modCollapseButton: UIButton { collapseButton }
    var modGridButtons: [UIButton] { buttons }
    #endif
}
