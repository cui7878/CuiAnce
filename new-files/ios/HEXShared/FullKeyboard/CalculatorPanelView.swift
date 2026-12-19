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
// hex-mod v4 patch28: 确定性帧布局——内容居中限宽 560pt，显示区紧凑一行
// 大字 + 一行结果，6 行按键按面板实际高度均分（不再用约束堆叠，内屏/
// 折叠都不会溢出裁剪）；面板占满键盘高度（含工具条区）。
@MainActor
final class CalculatorPanelView: UIView {
    var onInsert: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let style = PanelStyle.current()
    private let titleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let expressionLabel = UILabel()
    private let resultLabel = UILabel()
    private var keyRows: [[UIButton]] = []
    private var expression = ""
    private var justEvaluated = false

    private static let rows: [[String]] = [
        ["C", "(", ")", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "-"],
        ["1", "2", "3", "+"],
        ["⌫", "0", ".", "%"],
        ["=", "上屏结果"],
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = style.background
        clipsToBounds = true

        titleLabel.text = String(localized: "计算器")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = style.text
        addSubview(titleLabel)

        doneButton.setTitle(String(localized: "完成"), for: .normal)
        doneButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        doneButton.tintColor = style.accent
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        addSubview(doneButton)

        expressionLabel.font = .systemFont(ofSize: 21)
        expressionLabel.textColor = style.text
        expressionLabel.textAlignment = .right
        expressionLabel.adjustsFontSizeToFitWidth = true
        expressionLabel.minimumScaleFactor = 0.5
        expressionLabel.numberOfLines = 1
        addSubview(expressionLabel)

        resultLabel.font = .systemFont(ofSize: 14)
        resultLabel.textColor = style.secondaryText
        resultLabel.textAlignment = .right
        resultLabel.numberOfLines = 1
        addSubview(resultLabel)

        for row in Self.rows {
            var buttons: [UIButton] = []
            for key in row {
                let button = makeKey(key)
                addSubview(button)
                buttons.append(button)
            }
            keyRows.append(buttons)
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let contentWidth = min(bounds.width - 24, 560)
        let x0 = (bounds.width - contentWidth) / 2
        // hex-mod v4 patch35: 矮面板（高度系数 70% 等）压缩固定区，保证 6 行全可见。
        let compact = bounds.height < 240
        let top: CGFloat = compact ? 2 : 6
        let headerHeight: CGFloat = compact ? 20 : 26
        let displayHeight: CGFloat = compact ? 20 : 28
        let resultHeight: CGFloat = compact ? 14 : 18
        let bottomInset: CGFloat = compact ? 4 : 8
        let gap: CGFloat = compact ? 4 : 6

        titleLabel.frame = CGRect(x: x0 + 4, y: top, width: 120, height: headerHeight)
        doneButton.frame = CGRect(x: x0 + contentWidth - 64, y: top, width: 60, height: headerHeight)
        var y = top + headerHeight + 2
        expressionLabel.frame = CGRect(x: x0 + 4, y: y, width: contentWidth - 8, height: displayHeight)
        y += displayHeight + 1
        resultLabel.frame = CGRect(x: x0 + 4, y: y, width: contentWidth - 8, height: resultHeight)
        y += resultHeight + 6

        let rowsArea = bounds.height - y - bottomInset
        let rowCount = CGFloat(keyRows.count)
        let rowHeight = max(12, (rowsArea - gap * (rowCount - 1)) / rowCount)
        let fontSize = min(20, max(13, rowHeight * 0.5))
        for (r, row) in keyRows.enumerated() {
            let rowY = y + CGFloat(r) * (rowHeight + gap)
            let cols = CGFloat(row.count)
            let keyWidth = (contentWidth - gap * (cols - 1)) / cols
            for (c, button) in row.enumerated() {
                button.frame = CGRect(
                    x: x0 + CGFloat(c) * (keyWidth + gap), y: rowY,
                    width: keyWidth, height: rowHeight)
                button.titleLabel?.font = .systemFont(ofSize: fontSize, weight: button.currentTitle == "上屏结果" ? .semibold : .regular)
                button.layer.cornerRadius = min(10, rowHeight * 0.28)
            }
        }
    }

    // hex-mod v4 patch28: 模拟器验证几何——面板宽度、行高、行数、全部
    // 按键 frame 是否在面板 bounds 内（无裁剪断言）、显示区高度。
    var modContentWidth: CGFloat { min(bounds.width - 24, 560) }
    var modRowCount: Int { keyRows.count }
    var modRowHeight: CGFloat { keyRows.first?.first?.frame.height ?? 0 }
    var modDisplayHeight: CGFloat { expressionLabel.frame.height + resultLabel.frame.height }
    var modAllKeysInBounds: Bool {
        keyRows.flatMap { $0 }.allSatisfy { bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) && $0.frame.width > 10 && $0.frame.height >= 20 }
    }
    var modExpression: String { expression }
    var modResultText: String { resultLabel.text ?? "" }

    /// hex-mod v4 patch28: 模拟器验证用程序化点按。
    func modTap(_ title: String) {
        for row in keyRows {
            for button in row where button.currentTitle == title {
                keyTapped(button)
                return
            }
        }
    }

    private func makeKey(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        let operators: Set<String> = ["÷", "×", "-", "+", "%", "C", "⌫", "(", ")", "="]
        if title == "上屏结果" {
            button.backgroundColor = style.accent
            button.setTitleColor(.white, for: .normal)
        } else {
            button.backgroundColor = style.key
            button.setTitleColor(operators.contains(title) ? style.accent : style.keyText, for: .normal)
        }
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
        case "上屏结果":
            insertTapped()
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

    private func insertTapped() {
        guard let result = CalculatorEngine.evaluate(expression) else { return }
        onInsert?(result)
    }

    @objc private func doneTapped() { onClose?() }
}
