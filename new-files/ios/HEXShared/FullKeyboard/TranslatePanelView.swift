import NaturalLanguage
import Translation
import UIKit

// hex-mod: 离线翻译。用 iOS 原生 Translation 框架的端侧语言包
// （TranslationSession(installedSource:target:)），不联网。
// 键盘扩展边界：已下载的语言包可直接用；未下载时扩展内无法可靠弹出系统
// 下载界面，面板给出引导（去系统「翻译」App 或设置里下载语言包）。
// 原文来源优先级：选中文本 > 剪贴板（需完全访问）> 光标前最后一句。
@MainActor
final class TranslatePanelView: UIView {
    enum SourceKind {
        case selection
        case clipboard
        case context
    }

    var onInsert: ((String) -> Void)?
    var onReplace: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let style = PanelStyle.current()
    private let sourceLabel = UILabel()
    private let resultLabel = UILabel()
    private let statusLabel = UILabel()
    private let insertButton = UIButton(type: .system)
    private let replaceButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)

    private var sourceText = ""
    private var sourceKind: SourceKind = .context
    private var translatedText: String?
    private var task: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = style.background // hex-mod v2: 跟随主题

        let title = UILabel()
        title.text = String(localized: "离线翻译")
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

        sourceLabel.font = .systemFont(ofSize: 14)
        sourceLabel.textColor = style.secondaryText
        sourceLabel.numberOfLines = 3
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sourceLabel)

        resultLabel.font = .systemFont(ofSize: 17)
        resultLabel.textColor = style.text
        resultLabel.numberOfLines = 0
        resultLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resultLabel)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = style.secondaryText
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusLabel)

        let buttons = UIStackView(arrangedSubviews: [insertButton, replaceButton, copyButton])
        buttons.axis = .horizontal
        buttons.spacing = 8
        buttons.distribution = .fillEqually
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)

        configure(insertButton, title: String(localized: "上屏译文"), action: #selector(insertTapped))
        configure(replaceButton, title: String(localized: "替换原文"), action: #selector(replaceTapped))
        configure(copyButton, title: String(localized: "复制译文"), action: #selector(copyTapped))

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            header.heightAnchor.constraint(equalToConstant: 32),
            sourceLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            sourceLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            sourceLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            resultLabel.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 8),
            resultLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            resultLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            statusLabel.topAnchor.constraint(equalTo: resultLabel.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            buttons.heightAnchor.constraint(equalToConstant: 44),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        setButtonsEnabled(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func configure(_ button: UIButton, title: String, action: Selector) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        button.backgroundColor = style.key
        button.setTitleColor(style.keyText, for: .normal)
        button.layer.cornerRadius = 10
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func setButtonsEnabled(_ enabled: Bool) {
        insertButton.isEnabled = enabled
        replaceButton.isEnabled = enabled && sourceKind == .selection
        copyButton.isEnabled = enabled
    }

    /// 打开面板时调用：给原文并开始翻译。
    func start(source: String, kind: SourceKind) {
        sourceText = source
        sourceKind = kind
        translatedText = nil
        setButtonsEnabled(false)
        sourceLabel.text = source.isEmpty ? String(localized: "没有可翻译的文本：先选中文本，或复制一段文字。") : source
        resultLabel.text = ""
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusLabel.text = ""
            return
        }
        statusLabel.text = String(localized: "翻译中…")
        task?.cancel()
        task = Task { [weak self] in
            await self?.translate()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func translate() async {
        let (sourceLanguage, targetLanguage) = Self.languages(for: sourceText)
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLanguage, to: targetLanguage)
        guard !Task.isCancelled else { return }
        switch status {
        case .installed:
            break
        case .supported:
            statusLabel.text = String(localized: "语言包未下载：打开系统「翻译」App 选择对应语言下载，或在「设置 → 通用 → 语言与地区」里下载后重试。")
            return
        case .unsupported:
            statusLabel.text = String(localized: "该语言方向暂不支持离线翻译。")
            return
        @unknown default:
            statusLabel.text = String(localized: "语言包状态未知，请稍后重试。")
            return
        }
        // hex-mod: TranslationSession(installedSource:) 需 iOS 26+；低版本给出提示。
        guard #available(iOS 26.0, *) else {
            statusLabel.text = String(localized: "离线翻译需要 iOS 26 或更新版本。")
            return
        }
        do {
            let session = TranslationSession(installedSource: sourceLanguage, target: targetLanguage)
            let response = try await session.translate(sourceText)
            guard !Task.isCancelled else { return }
            let text = response.targetText
            guard !text.isEmpty else {
                statusLabel.text = String(localized: "翻译失败，请重试。")
                return
            }
            translatedText = text
            resultLabel.text = text
            statusLabel.text = ""
            setButtonsEnabled(true)
        } catch {
            guard !Task.isCancelled else { return }
            statusLabel.text = String(localized: "翻译失败：语言包可能未就绪，请下载后重试。")
        }
    }

    /// 中文（含汉字）→ 英文；其他语言 → 简体中文。
    private static func languages(for text: String) -> (Locale.Language, Locale.Language) {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let dominant = recognizer.dominantLanguage
        let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        if hasCJK || dominant == .simplifiedChinese || dominant == .traditionalChinese {
            return (Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "en"))
        }
        let source = dominant.map { Locale.Language(identifier: $0.rawValue) } ?? Locale.Language(identifier: "en")
        return (source, Locale.Language(identifier: "zh-Hans"))
    }

    @objc private func insertTapped() {
        guard let translatedText else { return }
        onInsert?(translatedText)
    }

    @objc private func replaceTapped() {
        guard let translatedText else { return }
        onReplace?(translatedText)
    }

    @objc private func copyTapped() {
        guard let translatedText else { return }
        UIPasteboard.general.string = translatedText
        statusLabel.text = String(localized: "已复制译文。")
    }

    @objc private func doneTapped() {
        cancel()
        onClose?()
    }
}
