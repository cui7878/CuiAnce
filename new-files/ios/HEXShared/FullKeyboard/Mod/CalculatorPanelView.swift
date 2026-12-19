import UIKit

// hex-mod route2 M11: 计算器面板。确定性帧布局：头部/显示区/5 行键区/
// 上屏动作行，行高名义 48（≥44 门禁）；宿主高度不足时等比压缩并以
// modRowHeight 探针暴露（门可测失败，不静默裁剪）。「=」后显示完整
// 算式（10-2=8）；「上屏算式」插入完整算式，「上屏结果」只插结果；
// 非法算式抖动 + 红色文案可见反馈。
@MainActor
final class CalculatorPanelView: UIView, ModLiftPanel {
    var onClose: (() -> Void)?
    var onInsert: ((String) -> Void)?

    var modRequiredHeight: CGFloat { 340 }
    static let requiredHeight: CGFloat = 340

    private var palette: FullKeyboardPalette
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let expressionLabel = UILabel()
    private let resultLabel = UILabel()
    private let errorLabel = UILabel()
    private var keyButtons: [UIButton] = []
    private let insertEquationButton = UIButton(type: .system)
    private let insertResultButton = UIButton(type: .system)
    private let equalsButton = UIButton(type: .system)

    private var expression = ""
    private var evaluated: String?
    private(set) var modRowHeight: CGFloat = 48

    private static let keyRows: [[String]] = [
        ["C", "⌫", "%", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "-"],
        ["1", "2", "3", "+"],
        ["0", ".", "(", ")"],
    ]

    init(palette: FullKeyboardPalette) {
        self.palette = palette
        super.init(frame: .zero)
        clipsToBounds = true
        accessibilityIdentifier = "mod-calculator-panel"

        titleLabel.text = String(localized: "计算器")
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        addSubview(titleLabel)
        closeButton.setTitle(String(localized: "关闭"), for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        closeButton.accessibilityIdentifier = "mod-calc-close"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        expressionLabel.font = .systemFont(ofSize: 13)
        expressionLabel.textAlignment = .right
        expressionLabel.accessibilityIdentifier = "mod-calc-expression"
        addSubview(expressionLabel)
        resultLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        resultLabel.textAlignment = .right
        resultLabel.accessibilityIdentifier = "mod-calc-result"
        addSubview(resultLabel)
        errorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        errorLabel.textAlignment = .right
        errorLabel.textColor = .systemRed
        errorLabel.accessibilityIdentifier = "mod-calc-error"
        addSubview(errorLabel)

        for row in Self.keyRows {
            for key in row {
                let button = UIButton(type: .system)
                button.setTitle(key, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 20, weight: key == "=" ? .semibold : .regular)
                button.layer.cornerRadius = 10
                button.accessibilityIdentifier = "mod-calc-key-\(key)"
                button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
                addSubview(button)
                keyButtons.append(button)
            }
        }

        insertEquationButton.setTitle(String(localized: "上屏算式"), for: .normal)
        insertEquationButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        insertEquationButton.setTitleColor(.white, for: .normal)
        insertEquationButton.layer.cornerRadius = 10
        insertEquationButton.accessibilityIdentifier = "mod-calc-insert-equation"
        insertEquationButton.addTarget(self, action: #selector(insertEquationTapped), for: .touchUpInside)
        addSubview(insertEquationButton)

        insertResultButton.setTitle(String(localized: "上屏结果"), for: .normal)
        insertResultButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        insertResultButton.layer.cornerRadius = 10
        insertResultButton.accessibilityIdentifier = "mod-calc-insert-result"
        insertResultButton.addTarget(self, action: #selector(insertResultTapped), for: .touchUpInside)
        addSubview(insertResultButton)

        equalsButton.setTitle("=", for: .normal)
        equalsButton.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
        equalsButton.setTitleColor(.white, for: .normal)
        equalsButton.layer.cornerRadius = 10
        equalsButton.accessibilityIdentifier = "mod-calc-key-="
        equalsButton.addTarget(self, action: #selector(equalsTapped), for: .touchUpInside)
        addSubview(equalsButton)

        applyPalette()
        refreshDisplay()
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
        expressionLabel.textColor = palette.textMuted
        resultLabel.textColor = palette.textBase
        for button in keyButtons {
            button.backgroundColor = palette.keyFill
            button.setTitleColor(palette.textBase, for: .normal)
        }
        insertEquationButton.backgroundColor = palette.actionFill
        insertResultButton.backgroundColor = palette.keyFill
        insertResultButton.setTitleColor(palette.textBase, for: .normal)
        equalsButton.backgroundColor = palette.actionFill
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin: CGFloat = 16
        let contentWidth = min(bounds.width - margin * 2, 560)
        let x0 = (bounds.width - contentWidth) / 2

        // 带高 340 内排布：头部 30 + 显示 46 + 6 行键 ×44（行高门禁 ≥44）。
        // 宿主高度不足时行高按剩余等比压缩，modRowHeight 探针暴露（门可测）。
        let headerHeight: CGFloat = 30
        let displayHeight: CGFloat = 46
        modRowHeight = min(44, max(0, bounds.height - headerHeight - displayHeight) / 6)

        titleLabel.frame = CGRect(x: x0, y: 0, width: contentWidth - 64, height: headerHeight)
        closeButton.frame = CGRect(x: x0 + contentWidth - 64, y: 0, width: 64, height: headerHeight)
        expressionLabel.frame = CGRect(x: x0, y: headerHeight, width: contentWidth, height: 16)
        resultLabel.frame = CGRect(x: x0, y: headerHeight + 14, width: contentWidth, height: 30)
        errorLabel.frame = CGRect(x: x0, y: headerHeight + 14, width: contentWidth, height: 30)

        let gap: CGFloat = 6
        let keyWidth = (contentWidth - gap * 3) / 4
        let keyTop = headerHeight + displayHeight
        for (index, button) in keyButtons.enumerated() {
            let row = index / 4
            let col = index % 4
            button.frame = CGRect(
                x: x0 + CGFloat(col) * (keyWidth + gap),
                y: keyTop + CGFloat(row) * modRowHeight,
                width: keyWidth, height: modRowHeight)
        }
        // 第 6 行：上屏算式（2 单位）/ 上屏结果（2 单位）/ =（1 单位）。
        let unit = (contentWidth - gap * 2) / 5
        let actionY = keyTop + 5 * modRowHeight
        insertEquationButton.frame = CGRect(x: x0, y: actionY, width: unit * 2, height: modRowHeight)
        insertResultButton.frame = CGRect(x: x0 + unit * 2 + gap, y: actionY, width: unit * 2, height: modRowHeight)
        equalsButton.frame = CGRect(x: x0 + unit * 4 + gap * 2, y: actionY, width: unit, height: modRowHeight)
    }

    // MARK: 门禁探针

    var modExpressionText: String { expressionLabel.text ?? "" }
    var modResultText: String { resultLabel.text ?? "" }
    var modErrorText: String { errorLabel.text ?? "" }
    var modKeyFrames: [CGRect] { keyButtons.map(\.frame) }

    /// 舞台/门禁直接驱动按键（与点按同一路径）。
    func modTapKey(_ key: String) {
        handleKey(key)
    }

    // MARK: 输入

    @objc private func closeTapped() { onClose?() }

    @objc private func keyTapped(_ sender: UIButton) {
        guard let key = sender.title(for: .normal) else { return }
        handleKey(key)
    }

    private func handleKey(_ key: String) {
        errorLabel.text = nil
        switch key {
        case "⌫":
            backspaceTapped()
            return
        case "C":
            expression = ""
            evaluated = nil
        case "=":
            evaluateNow()
        default:
            if evaluated != nil {
                // 已求值后按运算符续算，按数字开新算式。
                if "+-×÷%".contains(key) {
                    expression = (evaluated ?? "") + key
                } else {
                    expression = key
                }
                evaluated = nil
            } else {
                expression += key
            }
        }
        refreshDisplay()
    }

    @objc private func equalsTapped() { handleKey("=") }

    @objc private func backspaceTapped() {
        errorLabel.text = nil
        if evaluated != nil {
            evaluated = nil
        } else if !expression.isEmpty {
            expression.removeLast()
        }
        refreshDisplay()
    }

    private func evaluateNow() {
        guard !expression.isEmpty else { return }
        if let value = CalculatorEngine.evaluate(expression) {
            evaluated = CalculatorEngine.format(value)
        } else {
            evaluated = nil
            errorLabel.text = String(localized: "算式不完整")
            resultLabel.text = "" 
            shake()
        }
    }

    private func refreshDisplay() {
        if let evaluated {
            expressionLabel.text = expression
            resultLabel.text = "\(expression)=\(evaluated)"
        } else {
            expressionLabel.text = expression.isEmpty ? "0" : expression
            if let value = CalculatorEngine.evaluate(expression), !expression.isEmpty {
                resultLabel.text = "= \(CalculatorEngine.format(value))"
            } else {
                resultLabel.text = ""
            }
        }
        setNeedsLayout()
    }

    private func shake() {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -8, 8, -5, 5, 0]
        animation.duration = 0.3
        resultLabel.layer.add(animation, forKey: "mod-calc-shake")
    }

    @objc private func insertEquationTapped() {
        if evaluated == nil { evaluateNow() }
        guard let evaluated else { return }
        onInsert?("\(expression)=\(evaluated)")
        onClose?()
    }

    @objc private func insertResultTapped() {
        if evaluated == nil { evaluateNow() }
        guard let evaluated else { return }
        onInsert?(evaluated)
        onClose?()
    }
}

// MARK: - M11 装配

extension ModPanelKind {
    static let calculator = ModPanelKind("calculator")
}

@MainActor
extension FullKeyboardView {
    func modSetUpCalculator() {
        ModToolCatalog.register(ModToolDescriptor(
            id: "calculator", title: "计算器", symbolName: "plus.forwardslash.minus", needsFullAccess: false
        ))
        ModToolActions.register(id: "calculator") { view in
            view.modPresentCalculatorPanel()
        }
        modPanels.factories[.calculator] = { [weak self] in
            let panel = CalculatorPanelView(palette: self?.palette ?? FullKeyboardPalette(isDark: false))
            panel.onClose = { [weak self] in self?.modPanels.dismiss() }
            panel.onInsert = { [weak self] text in self?.modInsertFromPanel(text) }
            return panel
        }
    }

    func modPresentCalculatorPanel() {
        guard ModSwitch.calculator else { return }
        modPresentPanel(.calculator)
        if let panel = modPanels.presentedView as? CalculatorPanelView {
            panel.apply(palette: palette)
        }
    }
}
