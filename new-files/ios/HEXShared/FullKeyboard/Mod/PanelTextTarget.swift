import UIKit

// hex-mod route2 M5: 翻译面板的文本目标——包一个永不成为第一响应者的
// UITextView，引擎经 KeyboardTextTarget 把组字与输入都打进面板文本，
// 宿主字段在面板打开期间不受影响（target override，见 FullKeyboardEngine 钩子）。

@MainActor
final class PanelTextTarget: KeyboardTextTarget {
    let textView = UITextView()
    /// 面板文本变化回调（组字落盘/插入/删除后）。
    var onChange: (() -> Void)?

    static let documentID = UUID(uuidString: "5EED5EED-0000-4000-8000-000000000106")!

    init() {
        textView.isUserInteractionEnabled = false // 永不成为第一响应者，引擎驱动编辑
        textView.isScrollEnabled = true
        textView.font = .systemFont(ofSize: 16)
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        textView.accessibilityLabel = "翻译输入"
    }

    /// 已落盘文本（不含组字中的 marked 段），翻译的源文本。
    var committedText: String {
        let full = textView.text ?? ""
        guard let marked = textView.markedTextRange else { return full }
        let start = textView.offset(from: textView.beginningOfDocument, to: marked.start)
        let end = textView.offset(from: textView.beginningOfDocument, to: marked.end)
        let ns = full as NSString
        guard start >= 0, end >= start, end <= ns.length else { return full }
        return ns.substring(to: start) + ns.substring(from: end)
    }

    func replaceAll(_ text: String) {
        textView.unmarkText()
        textView.text = text
        let end = (text as NSString).length
        textView.selectedRange = NSRange(location: end, length: 0)
        onChange?()
    }

    // MARK: KeyboardTextTarget

    var documentContextBeforeInput: String? {
        let full = textView.text ?? ""
        let ns = full as NSString
        let boundary: Int
        if let marked = textView.markedTextRange {
            boundary = textView.offset(from: textView.beginningOfDocument, to: marked.start)
        } else {
            boundary = textView.selectedRange.location
        }
        guard boundary >= 0, boundary <= ns.length else { return full }
        return ns.substring(to: boundary)
    }

    var documentContextAfterInput: String? {
        let full = textView.text ?? ""
        let ns = full as NSString
        let boundary: Int
        if let marked = textView.markedTextRange {
            boundary = textView.offset(from: textView.beginningOfDocument, to: marked.end)
        } else {
            boundary = NSMaxRange(textView.selectedRange)
        }
        guard boundary >= 0, boundary <= ns.length else { return "" }
        return ns.substring(from: boundary)
    }

    var hasText: Bool { !(textView.text ?? "").isEmpty }
    var autocapitalizationType: UITextAutocapitalizationType? { .none }
    var autocorrectionType: UITextAutocorrectionType? { .no }
    var keyboardType: UIKeyboardType? { .default }
    var returnKeyType: UIReturnKeyType? { .default }
    var enablesReturnKeyAutomatically: Bool? { false }
    var keyboardAppearance: UIKeyboardAppearance? { nil }
    var textContentType: UITextContentType? { nil }
    var isSecureTextEntry: Bool? { false }
    var smartQuotesType: UITextSmartQuotesType? { .no }
    var smartDashesType: UITextSmartDashesType? { .no }

    var selectedText: String? {
        let range = textView.selectedRange
        guard range.length > 0 else { return nil }
        return (textView.text as NSString?)?.substring(with: range)
    }

    var documentIdentifier: UUID? { Self.documentID }
    var pinyinDocumentIdentity: PinyinDocumentIdentity? { .document(Self.documentID) }
    var pinyinTextInput: UITextInput? { textView }

    func setMarkedText(_ text: String, selectedRange: NSRange) {
        textView.setMarkedText(text, selectedRange: selectedRange)
        onChange?()
    }

    func unmarkText() {
        textView.unmarkText()
        onChange?()
    }

    func insertText(_ text: String) {
        textView.insertText(text)
        onChange?()
    }

    func deleteBackward() {
        textView.deleteBackward()
        onChange?()
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        let range = textView.selectedRange
        let length = (textView.text as NSString?)?.length ?? 0
        let location = min(max(range.location + offset, 0), length)
        textView.selectedRange = NSRange(location: location, length: 0)
        onChange?()
    }
}
