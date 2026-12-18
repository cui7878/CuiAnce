import UIKit

// hex-mod: 计算器。表达式求值（四则、括号、百分比、负号）供计算器面板与
// 输入框算式候选共用；面板点「上屏」把结果插入输入框。
nonisolated enum CalculatorEngine {
    /// 求值成功返回格式化结果字符串；非法表达式返回 nil。
    static func evaluate(_ expression: String) -> String? {
        var parser = Parser(expression)
        guard let value = parser.parseExpression(), parser.atEnd, value.isFinite else { return nil }
        return format(value)
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.10f", value)
        while text.contains("."), text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 输入框光标前文本的末尾若构成合法算式，返回 (算式, 结果)。
    /// 要求：以数字或右括号结尾、含至少一个运算符、括号配平、算式前不是
    /// 字母/数字/小数点（避免把日期、电话、版本号误判成算式）。
    static func trailingExpression(in text: String) -> (expression: String, result: String)? {
        let allowed = Set("0123456789+-×÷*/%().")
        var start = text.endIndex
        while start > text.startIndex {
            let prev = text.index(before: start)
            guard allowed.contains(text[prev]) else { break }
            start = prev
        }
        guard start < text.endIndex else { return nil }
        var expr = String(text[start...])
        // 算式必须以数字或右括号开头（允许负号开头由求值器处理，这里要求数字开头更稳妥）。
        guard let first = expr.first, first.isNumber else { return nil }
        // 去掉末尾未完成的运算符/小数点（如 "10-"、"10."），按已完成部分求值。
        while let last = expr.last, "+-×÷*/(.".contains(last) { expr.removeLast() }
        guard expr.count >= 3 else { return nil }
        guard expr.contains(where: { "+-×÷*/".contains($0) }) || expr.contains("%") else { return nil }
        // 括号配平。
        var depth = 0
        for ch in expr {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1; if depth < 0 { return nil } }
        }
        guard depth == 0 else { return nil }
        // 形如 2026-12-18 的日期三段式不算算式：三段纯数字且中间段 ≤ 2 位时跳过。
        let parts = expr.split(separator: "-")
        if parts.count == 3, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }), parts[1].count <= 2 {
            return nil
        }
        guard let result = evaluate(expr) else { return nil }
        return (expr, result)
    }

    private struct Parser {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) {
            chars = Array(text.replacingOccurrences(of: " ", with: ""))
        }

        var atEnd: Bool { index >= chars.count }

        private func peek() -> Character? { atEnd ? nil : chars[index] }

        mutating func parseExpression() -> Double? {
            guard var value = parseTerm() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let rhs = parseTerm() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func parseTerm() -> Double? {
            guard var value = parseFactor() else { return nil }
            while let op = peek(), op == "×" || op == "*" || op == "÷" || op == "/" {
                index += 1
                guard let rhs = parseFactor() else { return nil }
                if op == "×" || op == "*" { value *= rhs } else {
                    guard rhs != 0 else { return nil }
                    value /= rhs
                }
            }
            return value
        }

        private mutating func parseFactor() -> Double? {
            if peek() == "-" {
                index += 1
                guard let value = parseFactor() else { return nil }
                return -value
            }
            if peek() == "+" {
                index += 1
                return parseFactor()
            }
            guard var value = parsePrimary() else { return nil }
            while peek() == "%" {
                index += 1
                value /= 100
            }
            return value
        }

        private mutating func parsePrimary() -> Double? {
            if peek() == "(" {
                index += 1
                guard let value = parseExpression(), peek() == ")" else { return nil }
                index += 1
                return value
            }
            var number = ""
            var seenDot = false
            while let ch = peek(), ch.isNumber || ch == "." {
                if ch == "." {
                    if seenDot { return nil }
                    seenDot = true
                }
                number.append(ch)
                index += 1
            }
            guard !number.isEmpty, number != "." else { return nil }
            return Double(number)
        }
    }
}

// hex-mod: 计算器面板。按键输入算式，实时显示结果；「上屏」插入结果到输入框。
@MainActor
final class CalculatorPanelView: UIView {
    var onInsert: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let style = PanelStyle.current()
    private let expressionLabel = UILabel()
    private let resultLabel = UILabel()
    private var expression = ""
    private var justEvaluated = false

    private static let rows: [[String]] = [
        ["C", "(", ")", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "-"],
        ["1", "2", "3", "+"],
        ["⌫", "0", ".", "%"],
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = style.background // hex-mod v2: 跟随主题

        let title = UILabel()
        title.text = String(localized: "计算器")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = style.text

        let done = UIButton(type: .system)
        done.setTitle(String(localized: "完成"), for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        done.tintColor = style.accent
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [title, UIView(), done])
        header.axis = .horizontal
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        expressionLabel.font = .systemFont(ofSize: 22)
        expressionLabel.textColor = style.text
        expressionLabel.textAlignment = .right
        expressionLabel.adjustsFontSizeToFitWidth = true
        expressionLabel.minimumScaleFactor = 0.5
        expressionLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(expressionLabel)

        resultLabel.font = .systemFont(ofSize: 16)
        resultLabel.textColor = style.secondaryText
        resultLabel.textAlignment = .right
        resultLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resultLabel)

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 8
        grid.distribution = .fillEqually
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)

        for row in Self.rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 8
            rowStack.distribution = .fillEqually
            for key in row {
                rowStack.addArrangedSubview(makeKey(key))
            }
            grid.addArrangedSubview(rowStack)
        }

        let bottom = UIStackView()
        bottom.axis = .horizontal
        bottom.spacing = 8
        bottom.distribution = .fillEqually
        bottom.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottom)
        let equals = makeKey("=")
        equals.backgroundColor = style.key
        equals.setTitleColor(style.accent, for: .normal)
        bottom.addArrangedSubview(equals)
        let insert = UIButton(type: .system)
        insert.setTitle(String(localized: "上屏结果"), for: .normal)
        insert.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        insert.backgroundColor = style.accent
        insert.setTitleColor(.white, for: .normal)
        insert.layer.cornerRadius = 10
        insert.addTarget(self, action: #selector(insertTapped), for: .touchUpInside)
        bottom.addArrangedSubview(insert)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            expressionLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            expressionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            expressionLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            expressionLabel.heightAnchor.constraint(equalToConstant: 30),
            resultLabel.topAnchor.constraint(equalTo: expressionLabel.bottomAnchor, constant: 2),
            resultLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            resultLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            resultLabel.heightAnchor.constraint(equalToConstant: 22),
            grid.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 8),
            // hex-mod v3: 宽屏时网格居中限宽，按键尺寸保持原版比例。
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            grid.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            grid.widthAnchor.constraint(equalTo: widthAnchor, constant: -24).withPriority(750),
            // hex-mod v2: 网格底边锚到底部按钮行，行高均分填满，不再塌陷重叠。
            grid.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -8),
            bottom.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottom.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            bottom.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            bottom.widthAnchor.constraint(equalTo: widthAnchor, constant: -24).withPriority(750),
            bottom.heightAnchor.constraint(equalToConstant: 44),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func makeKey(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.backgroundColor = style.key
        let operators: Set<String> = ["÷", "×", "-", "+", "%", "C", "⌫", "(", ")"]
        button.setTitleColor(operators.contains(title) ? style.accent : style.keyText, for: .normal)
        button.layer.cornerRadius = 10
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    private func refresh() {
        expressionLabel.text = expression.isEmpty ? "0" : expression
        if let result = CalculatorEngine.evaluate(expression), !expression.isEmpty {
            resultLabel.text = "= \(result)"
        } else {
            resultLabel.text = expression.isEmpty ? "" : String(localized: "算式不完整")
        }
    }

    @objc private func keyTapped(_ sender: UIButton) {
        guard let key = sender.currentTitle else { return }
        switch key {
        case "C":
            expression = ""
            justEvaluated = false
        case "⌫":
            if !expression.isEmpty { expression.removeLast() }
            justEvaluated = false
        case "=":
            if let result = CalculatorEngine.evaluate(expression) {
                expression = result
                justEvaluated = true
            }
        default:
            if justEvaluated {
                // 刚算完：按运算符接着算，按数字重新开始。
                if key.first?.isNumber == true || key == "." || key == "(" {
                    expression = ""
                }
                justEvaluated = false
            }
            expression += key
        }
        refresh()
    }

    @objc private func insertTapped() {
        guard let result = CalculatorEngine.evaluate(expression) else { return }
        onInsert?(result)
    }

    @objc private func doneTapped() { onClose?() }
}
