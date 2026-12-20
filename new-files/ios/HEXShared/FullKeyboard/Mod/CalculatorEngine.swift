import Foundation

// hex-mod route2 M11: 计算器表达式引擎（解析器采矿旧 07/28，行为重定）。
// 支持 + - × ÷ 与括号、小数、百分号（x% = x/100）；结果格式化去尾零。
// trailingExpression 从光标前文本提取尾部算式（候选子项用）：算式须含
// 至少一个二元运算符且可求值；日期三段式（2026-12-19）与纯数字不触发。
nonisolated enum CalculatorEngine {
    /// 求值；非法返回 nil（面板以抖动+红色文案反馈，不静默）。
    static func evaluate(_ expression: String) -> Double? {
        var parser = Parser(expression)
        guard let value = parser.parseExpression(), parser.atEnd, value.isFinite else { return nil }
        return value
    }

    /// 结果格式化：整数去小数点，小数至多 10 位去尾零。
    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.10f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// 光标前文本的尾部算式与结果（候选子项「10-2=8」用）。
    /// 规则：从尾部回扫 [0-9.+\-×÷*/()% ] 连续段；须含二元运算符
    /// （首字符的负号不算）；日期三段式（\d{4}-\d{1,2}-\d{1,2}）排除；
    /// 求值成功才返回。
    static func trailingExpression(in text: String) -> (expression: String, result: String)? {
        guard !text.isEmpty else { return nil }
        let allowed = Set("0123456789.+-×÷*/()% ")
        var start = text.endIndex
        while start > text.startIndex {
            let previous = text.index(before: start)
            guard allowed.contains(text[previous]) else { break }
            start = previous
        }
        var candidate = String(text[start...]).trimmingCharacters(in: .whitespaces)
        // 段首可能是上一词的残留运算符/空格，逐个剥到数字或左括号或负号后跟数字。
        while let first = candidate.first, "+×÷*/%) ".contains(first) {
            candidate.removeFirst()
        }
        guard candidate.count >= 3 else { return nil }
        // 日期三段式排除：2026-12-19 / 12-19-2026 等纯连字符三段。
        let parts = candidate.split(separator: "-")
        if parts.count == 3, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return nil }
        // 须含二元运算符（跳过首字符负号）。
        let body = candidate.dropFirst()
        guard body.contains(where: { "+-×÷*/".contains($0) }) else { return nil }
        guard let value = evaluate(candidate) else { return nil }
        let normalized = candidate.replacingOccurrences(of: "*", with: "×")
            .replacingOccurrences(of: "/", with: "÷")
            .replacingOccurrences(of: " ", with: "")
        return (normalized, format(value))
    }

    /// 面板按键可输入的字符集（门禁断言用）。
    static let keyCharacters = "0123456789.+-×÷()%"

    private struct Parser {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) {
            characters = Array(text.filter { $0 != " " })
        }

        var atEnd: Bool { index >= characters.count }

        private mutating func peek() -> Character? {
            index < characters.count ? characters[index] : nil
        }

        private mutating func consume(_ expected: Character) -> Bool {
            guard peek() == expected else { return false }
            index += 1
            return true
        }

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
                if op == "×" || op == "*" {
                    value *= rhs
                } else {
                    guard rhs != 0 else { return nil }
                    value /= rhs
                }
            }
            return value
        }

        private mutating func parseFactor() -> Double? {
            var value: Double?
            if consume("-") {
                guard let inner = parseFactor() else { return nil }
                value = -inner
            } else if consume("+") {
                value = parseFactor()
            } else if consume("(") {
                guard let inner = parseExpression(), consume(")") else { return nil }
                value = inner
            } else {
                value = parseNumber()
            }
            guard var result = value else { return nil }
            while consume("%") { result /= 100 }
            return result
        }

        private mutating func parseNumber() -> Double? {
            var text = ""
            var sawDot = false
            while let c = peek(), c.isNumber || c == "." {
                if c == "." {
                    guard !sawDot else { return nil }
                    sawDot = true
                }
                text.append(c)
                index += 1
            }
            guard !text.isEmpty, text != "." else { return nil }
            return Double(text)
        }
    }
}

// MARK: - 候选子项接线

extension FullKeyboardView {
    /// refreshStrip 钩子：尾部算式成立时注入「10-2=8」候选（点按上屏
    /// 完整算式，用户裁定：候选上屏的是算式本身，不是只上屏结果）。
    /// 拼音模式不注入（拼音候选条归拼音，计算走面板）；隐藏建议实验
    /// 开时本注入在过滤之后执行——计算候选不属于词语建议，保留。
    func modInjectCalculatorSuggestion(_ suggestions: inout [KeyboardSuggestion]) {
        guard ModSwitch.calculator, ModSwitch.calcCandidate, !engine.isPinyinMode else { return }
        guard let trailing = CalculatorEngine.trailingExpression(
            in: engine.target.documentContextBeforeInput ?? "") else { return }
        let fullEquation = "\(trailing.expression)=\(trailing.result)"
        let suggestion = KeyboardSuggestion(
            displayText: fullEquation,
            replacement: fullEquation,
            kind: .secondary)
        guard !suggestions.contains(suggestion) else { return }
        suggestions.append(suggestion)
    }
}

extension FullKeyboardEngine {
    /// acceptSuggestion 头部守卫：候选与当前尾部算式重算匹配时，
    /// 删算式原文、上屏完整算式「10-2=8」（用户裁定；只上屏结果
    /// 走面板「上屏结果」）。
    func modAcceptCalculatorSuggestion(_ suggestion: KeyboardSuggestion) -> Bool {
        guard ModSwitch.calculator, ModSwitch.calcCandidate, !isPinyinMode else { return false }
        guard let trailing = CalculatorEngine.trailingExpression(
            in: target.documentContextBeforeInput ?? "") else { return false }
        let fullEquation = "\(trailing.expression)=\(trailing.result)"
        guard suggestion.displayText == fullEquation,
              suggestion.replacement == fullEquation else { return false }
        // 尾部算式在宿主文本中的实际长度（含空格/原始运算符字符）。
        let before = target.documentContextBeforeInput ?? ""
        var deleteCount = 0
        var rest = before[...]
        // 从尾部按规范化算式逐字匹配（×/÷ 与 */ 互通，空格跳过）。
        let normalized = Array(trailing.expression)
        var matched = normalized.count
        while matched > 0, let last = rest.last {
            if last == " " {
                deleteCount += 1
                rest = rest.dropLast()
                continue
            }
            let expected = normalized[matched - 1]
            let equivalent = last == expected
                || (expected == "×" && last == "*")
                || (expected == "÷" && last == "/")
            guard equivalent else { return false }
            deleteCount += 1
            matched -= 1
            rest = rest.dropLast()
        }
        guard matched == 0 else { return false }
        for _ in 0..<deleteCount { target.deleteBackward() }
        insert(fullEquation, source: nil)
        return true
    }
}
