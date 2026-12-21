import UIKit

// hex-mod route2 M2 (B7): 九宫格（T9）拼音面板 + 控制器。
//
// 采矿说明：音节表与面板布局复用旧 patch13 的逻辑（已验证的切分 DP 与键位），
// 接线按路线 2 重写——旧版接线混在 patch11 的工具面板状态机里（toolPanelOpen
// 耦合），本版由独立 T9Controller 承载，FullKeyboardView 只留两行钩子。
// 组字路径与旧版一致且只走原版引擎 API：数字→音节→typePinyinLetter 喂同一
// Rime 引擎，候选/上屏/删除全走原版组字通道，切换形态不丢组字。
// F1：形态或类型切换（面板显隐翻转）前先 engine.cancelAllTouches()，
// 避免在途触摸落到已隐藏的键面上。

// MARK: - 音节切分

nonisolated enum T9Syllables {
    static let digitLetters: [Character: String] = [
        "2": "abc", "3": "def", "4": "ghi", "5": "jkl",
        "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz",
    ]

    static func code(for syllable: String) -> String {
        String(syllable.map { letter in
            digitLetters.first { $0.value.contains(letter) }?.key ?? "0"
        })
    }

    /// 能完整切分的首音节选项：音节的数字码是 digits 的前缀，
    /// 且剩余部分也能切分（或为空）。
    static func firstSyllableOptions(for digits: String) -> [String] {
        var result: [String] = []
        for syllable in syllables {
            let code = code(for: syllable)
            guard digits.hasPrefix(code) else { continue }
            let rest = String(digits.dropFirst(code.count))
            if rest.isEmpty || bestSegmentation(for: rest) != nil {
                result.append(syllable)
            }
        }
        return result
    }

    /// 完整切分（音节数最少）；切不完返回 nil。
    static func bestSegmentation(for digits: String) -> [String]? {
        guard !digits.isEmpty else { return [] }
        var dp: [Int: [String]?] = [digits.count: []]
        func solve(_ start: Int) -> [String]? {
            if let cached = dp[start] { return cached }
            let rest = String(digits.dropFirst(start))
            var best: [String]?
            for syllable in syllables {
                let code = code(for: syllable)
                guard rest.hasPrefix(code) else { continue }
                if let tail = solve(start + code.count) {
                    let candidate = [syllable] + tail
                    if best == nil || candidate.count < best!.count {
                        best = candidate
                    }
                }
            }
            dp[start] = best
            return best
        }
        return solve(0)
    }

    /// 标准普通话拼音音节（无声调，ü 以 v 表示，与 Rime 输入一致）。
    static let syllables: [String] = [
        "a", "ai", "an", "ang", "ao",
        "ba", "bai", "ban", "bang", "bao", "bei", "ben", "beng", "bi", "bian", "biao", "bie", "bin", "bing", "bo", "bu",
        "ca", "cai", "can", "cang", "cao", "ce", "cen", "ceng", "cha", "chai", "chan", "chang", "chao", "che", "chen", "cheng", "chi", "chong", "chou", "chu", "chua", "chuai", "chuan", "chuang", "chui", "chun", "chuo", "ci", "cong", "cou", "cu", "cuan", "cui", "cun", "cuo",
        "da", "dai", "dan", "dang", "dao", "de", "dei", "den", "deng", "di", "dian", "diao", "die", "ding", "diu", "dong", "dou", "du", "duan", "dui", "dun", "duo",
        "e", "ei", "en", "eng", "er",
        "fa", "fan", "fang", "fei", "fen", "feng", "fo", "fou", "fu",
        "ga", "gai", "gan", "gang", "gao", "ge", "gei", "gen", "geng", "gong", "gou", "gu", "gua", "guai", "guan", "guang", "gui", "gun", "guo",
        "ha", "hai", "han", "hang", "hao", "he", "hei", "hen", "heng", "hong", "hou", "hu", "hua", "huai", "huan", "huang", "hui", "hun", "huo",
        "ji", "jia", "jian", "jiang", "jiao", "jie", "jin", "jing", "jiong", "jiu", "ju", "juan", "jue", "jun",
        "ka", "kai", "kan", "kang", "kao", "ke", "ken", "keng", "kong", "kou", "ku", "kua", "kuai", "kuan", "kuang", "kui", "kun", "kuo",
        "la", "lai", "lan", "lang", "lao", "le", "lei", "leng", "li", "lia", "lian", "liang", "liao", "lie", "lin", "ling", "liu", "long", "lou", "lu", "luan", "lue", "lun", "luo", "lv",
        "ma", "mai", "man", "mang", "mao", "me", "mei", "men", "meng", "mi", "mian", "miao", "mie", "min", "ming", "miu", "mo", "mou", "mu",
        "na", "nai", "nan", "nang", "nao", "ne", "nei", "nen", "neng", "ni", "nian", "niang", "niao", "nie", "nin", "ning", "niu", "nong", "nou", "nu", "nuan", "nue", "nun", "nuo", "nv",
        "o", "ou",
        "pa", "pai", "pan", "pang", "pao", "pei", "pen", "peng", "pi", "pian", "piao", "pie", "pin", "ping", "po", "pou", "pu",
        "qi", "qia", "qian", "qiang", "qiao", "qie", "qin", "qing", "qiong", "qiu", "qu", "quan", "que", "qun",
        "ran", "rang", "rao", "re", "ren", "reng", "ri", "rong", "rou", "ru", "rua", "ruan", "rui", "run", "ruo",
        "sa", "sai", "san", "sang", "sao", "se", "sen", "seng", "sha", "shai", "shan", "shang", "shao", "she", "shei", "shen", "sheng", "shi", "shou", "shu", "shua", "shuai", "shuan", "shuang", "shui", "shun", "shuo", "si", "song", "sou", "su", "suan", "sui", "sun", "suo",
        "ta", "tai", "tan", "tang", "tao", "te", "teng", "ti", "tian", "tiao", "tie", "ting", "tong", "tou", "tu", "tuan", "tui", "tun", "tuo",
        "wa", "wai", "wan", "wang", "wei", "wen", "weng", "wo", "wu",
        "xi", "xia", "xian", "xiang", "xiao", "xie", "xin", "xing", "xiong", "xiu", "xu", "xuan", "xue", "xun",
        "ya", "yan", "yang", "yao", "ye", "yi", "yin", "ying", "yo", "yong", "you", "yu", "yuan", "yue", "yun",
        "za", "zai", "zan", "zang", "zao", "ze", "zei", "zen", "zeng", "zha", "zhai", "zhan", "zhang", "zhao", "zhe", "zhei", "zhen", "zheng", "zhi", "zhong", "zhou", "zhu", "zhua", "zhuai", "zhuan", "zhuang", "zhui", "zhun", "zhuo", "zi", "zong", "zou", "zu", "zuan", "zui", "zun", "zuo",
    ]
}

// MARK: - 面板

@MainActor
final class T9PanelView: UIView {
    var onDigit: ((String) -> Void)?
    var onSyllable: ((String) -> Void)?
    var onSpace: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onPunctuation: ((String) -> Void)?
    var onSwitchToFull: (() -> Void)?

    private let syllableRow = UIScrollView()
    private let syllableStack = UIStackView()
    private let digitsLabel = UILabel()
    private var keyButtons: [(button: UIButton, main: String, sub: String)] = []
    // 126: T9 回车键面与全键盘回车判定同步（M10 文案/动作色）。
    private weak var returnButton: UIButton?
    private var returnTextLabel: String?
    private var returnIsAction = false

    /// 122: T9 keys follow the Hex theme palette (whole-panel themes),
    /// not system colors.
    var palette = FullKeyboardPalette(isDark: false) {
        didSet { applyPaletteColors() }
    }

    private func applyPaletteColors() {
        backgroundColor = palette.backdrop
        digitsLabel.textColor = palette.textMuted
        for entry in keyButtons {
            if entry.button === returnButton {
                entry.button.backgroundColor = returnIsAction ? palette.actionFill : palette.keyFill
                entry.button.configuration?.attributedTitle = Self.keyTitle(main: returnTextLabel ?? "↵", sub: "", palette: palette, isAction: returnIsAction)
            } else {
                entry.button.backgroundColor = palette.keyFill
                entry.button.configuration?.attributedTitle = Self.keyTitle(main: entry.main, sub: entry.sub, palette: palette)
            }
        }
        for case let button as UIButton in syllableStack.arrangedSubviews {
            button.backgroundColor = palette.chipFill
            button.setTitleColor(palette.textBase, for: .normal)
        }
    }

    private static func keyTitle(main: String, sub: String, palette: FullKeyboardPalette, isAction: Bool = false) -> AttributedString {
        var title = AttributedString(main)
        title.font = .systemFont(ofSize: 20, weight: .medium)
        title.foregroundColor = isAction ? UIColor.white : palette.textBase
        if !sub.isEmpty {
            var subText = AttributedString("\n" + sub)
            subText.font = .systemFont(ofSize: 10)
            subText.foregroundColor = isAction ? UIColor.white.withAlphaComponent(0.75) : palette.textMuted
            title.append(subText)
        }
        return title
    }

    /// 126: 回车键面同步全键盘判定——文案取 modReturnTextLabel
    /// （nil 时原版符号 ↵），动作型用 actionFill 蓝底；标识恒
    /// mod-t9-key-回车（普查按标识定位，不随文案变化）。
    func updateReturnKey(textLabel: String?, isAction: Bool) {
        returnTextLabel = textLabel
        returnIsAction = isAction
        guard let returnButton else { return }
        let face = textLabel ?? "↵"
        returnButton.accessibilityLabel = face
        returnButton.accessibilityIdentifier = "mod-t9-key-回车"
        returnButton.backgroundColor = isAction ? palette.actionFill : palette.keyFill
        returnButton.configuration?.attributedTitle = Self.keyTitle(main: face, sub: "", palette: palette, isAction: isAction)
    }
    private var punctuationIndex = 0
    private static let punctuations = ["，", "。", "？", "！", "、", "；", "："]

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "mod-t9-panel"
        backgroundColor = palette.backdrop

        digitsLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        digitsLabel.textColor = palette.textMuted
        digitsLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(digitsLabel)

        syllableRow.showsHorizontalScrollIndicator = false
        syllableRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(syllableRow)
        syllableStack.axis = .horizontal
        syllableStack.spacing = 8
        syllableStack.alignment = .center
        syllableStack.translatesAutoresizingMaskIntoConstraints = false
        syllableRow.addSubview(syllableStack)

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 8
        grid.distribution = .fillEqually
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)

        let rows: [[(String, String)]] = [
            [("1", "，。？"), ("2", "ABC"), ("3", "DEF"), ("⌫", "")],
            [("4", "GHI"), ("5", "JKL"), ("6", "MNO"), ("'", "分词")],
            [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("重输", "")],
        ]
        for row in rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 8
            rowStack.distribution = .fillEqually
            for (main, sub) in row {
                rowStack.addArrangedSubview(makeKey(main: main, sub: sub))
            }
            grid.addArrangedSubview(rowStack)
        }

        let bottom = UIStackView()
        bottom.axis = .horizontal
        bottom.spacing = 8
        bottom.distribution = .fillEqually
        bottom.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottom)
        bottom.addArrangedSubview(makeKey(main: "符号", sub: ""))
        bottom.addArrangedSubview(makeKey(main: "空格", sub: ""))
        bottom.addArrangedSubview(makeKey(main: "回车", sub: ""))
        bottom.addArrangedSubview(makeKey(main: "全键盘", sub: ""))
        updateReturnKey(textLabel: nil, isAction: false)

        NSLayoutConstraint.activate([
            digitsLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            digitsLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            digitsLabel.heightAnchor.constraint(equalToConstant: 20),
            syllableRow.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            syllableRow.leadingAnchor.constraint(equalTo: digitsLabel.trailingAnchor, constant: 12),
            syllableRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            syllableRow.heightAnchor.constraint(equalToConstant: 28),
            syllableStack.leadingAnchor.constraint(equalTo: syllableRow.contentLayoutGuide.leadingAnchor),
            syllableStack.trailingAnchor.constraint(equalTo: syllableRow.contentLayoutGuide.trailingAnchor),
            syllableStack.topAnchor.constraint(equalTo: syllableRow.contentLayoutGuide.topAnchor),
            syllableStack.bottomAnchor.constraint(equalTo: syllableRow.contentLayoutGuide.bottomAnchor),
            syllableStack.heightAnchor.constraint(equalTo: syllableRow.frameLayoutGuide.heightAnchor),
            grid.topAnchor.constraint(equalTo: syllableRow.bottomAnchor, constant: 6),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bottom.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 8),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            bottom.heightAnchor.constraint(equalToConstant: 48),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func makeKey(main: String, sub: String) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = .plain()
        button.configuration?.attributedTitle = Self.keyTitle(main: main, sub: sub, palette: palette)
        button.titleLabel?.numberOfLines = 2
        button.titleLabel?.textAlignment = .center
        button.backgroundColor = palette.keyFill
        keyButtons.append((button, main, sub))
        if main == "回车" { returnButton = button }
        button.layer.cornerRadius = 10
        button.accessibilityLabel = main
        button.accessibilityIdentifier = "mod-t9-key-\(main)"
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    func update(digits: String, syllableOptions: [String]) {
        digitsLabel.text = digits.isEmpty ? String(localized: "九宫格") : digits
        syllableStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for syllable in syllableOptions.prefix(12) {
            let button = UIButton(type: .system)
            button.setTitle(syllable, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15)
            button.backgroundColor = palette.chipFill
            button.setTitleColor(palette.textBase, for: .normal)
            button.layer.cornerRadius = 8
            button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            button.accessibilityIdentifier = "mod-t9-syllable-\(syllable)"
            button.addTarget(self, action: #selector(syllableTapped(_:)), for: .touchUpInside)
            syllableStack.addArrangedSubview(button)
        }
    }

    @objc private func syllableTapped(_ sender: UIButton) {
        guard let syllable = sender.currentTitle else { return }
        onSyllable?(syllable)
    }

    @objc private func keyTapped(_ sender: UIButton) {
        // 126: 回车键面文案随 M10 同步变化（发送/↵…），按稳定标识
        // 分发，不按 accessibilityLabel。
        if sender.accessibilityIdentifier == "mod-t9-key-回车" {
            onReturn?()
            return
        }
        guard let label = sender.accessibilityLabel else { return }
        switch label {
        case "⌫":
            onDelete?()
        case "空格":
            onSpace?()
        case "回车":
            onReturn?()
        case "全键盘":
            onSwitchToFull?()
        case "符号", "1":
            let punctuation = Self.punctuations[punctuationIndex % Self.punctuations.count]
            punctuationIndex += 1
            onPunctuation?(punctuation)
        default:
            onDigit?(label)
        }
    }
}

// MARK: - 控制器

@MainActor
final class T9Controller {
    private(set) var isActive = false
    // hex-mod route2 fix139: 普查探针读数（数字键响应证据）。
    var digitsText: String { digits }
    var syllableCount: Int { T9Syllables.firstSyllableOptions(for: digits).count }
    private var panel: T9PanelView?
    private var toggleButton: UIButton?
    private var digits = ""
    private var currentForm: FoldForm = .phone
    private weak var engine: FullKeyboardEngine?
    private weak var host: UIView?
    private var feedback: (() -> Void)?
    private var refresh: (() -> Void)?

    /// 122: theme palette propagation (FullKeyboardView palette hook).
    func applyPalette(_ palette: FullKeyboardPalette) {
        panel?.palette = palette
        toggleButton?.backgroundColor = palette.chipFill
        toggleButton?.setTitleColor(palette.textBase, for: .normal)
    }

    /// 126: 回车键面同步（FullKeyboardView.refreshReturnKey 调用）。
    func syncReturnKey(textLabel: String?, isAction: Bool) {
        panel?.updateReturnKey(textLabel: textLabel, isAction: isAction)
    }

    /// FullKeyboardView.layoutSubviews 的唯一接线点：按当前形态的选择挂载/隐藏
    /// T9 面板（frame 由 M1 F7 的 modPanelFrame 推导），全键盘态显示「九宫格」入口钮。
    func sync(host: UIView, engine: FullKeyboardEngine, plane: UIView, frame: CGRect,
              feedback: @escaping () -> Void, refresh: @escaping () -> Void) {
        self.host = host
        self.engine = engine
        self.feedback = feedback
        self.refresh = refresh
        guard ModSwitch.foldForms, engine.isPinyinMode else {
            if isActive { engine.cancelAllTouches() }
            isActive = false
            panel?.isHidden = true
            toggleButton?.isHidden = true
            plane.isHidden = false
            return
        }
        currentForm = engine.layout.modFoldForm
        let wantT9 = FoldFormStore.shared.type(for: currentForm) == .t9
        if wantT9 != isActive {
            engine.cancelAllTouches()
            if !wantT9 { feedDigits() }
            isActive = wantT9
        }
        ensurePanel(in: host, above: plane)
        ensureToggle(in: host, above: plane)
        // 126: 面板挂载/形态切换时回车键面跟随全键盘判定。
        if let hostView = host as? FullKeyboardView {
            panel?.updateReturnKey(textLabel: hostView.modReturnTextLabel, isAction: hostView.modReturnIsAction)
        }
        panel?.frame = frame
        panel?.isHidden = !isActive
        plane.isHidden = isActive
        // 102b: entry button sits in the strip band above the plane, clear of
        // the top-row end keys (p/0) it previously covered.
        toggleButton?.frame = CGRect(x: frame.maxX - 112, y: frame.minY - 34, width: 60, height: 28)
        // 122: the toggle sits in the strip band; hide it while the
        // recording panel owns that band (it overlapped cancel).
        toggleButton?.isHidden = isActive || (host as? FullKeyboardView)?.modRecordingPanelVisible == true
        if isActive { refreshPanel() }
    }

    private func ensurePanel(in host: UIView, above plane: UIView) {
        if panel == nil {
            let panel = T9PanelView()
            panel.onDigit = { [weak self] digit in self?.digit(digit) }
            panel.onSyllable = { [weak self] syllable in self?.pickSyllable(syllable) }
            panel.onSpace = { [weak self] in self?.space() }
            panel.onDelete = { [weak self] in self?.deleteBackward() }
            panel.onReturn = { [weak self] in self?.returnKey() }
            panel.onPunctuation = { [weak self] mark in self?.punctuation(mark) }
            panel.onSwitchToFull = { [weak self] in self?.switchType(.full) }
            self.panel = panel
        }
        if let panel, panel.superview !== host {
            host.insertSubview(panel, aboveSubview: plane)
        }
        if let hostPalette = (host as? FullKeyboardView)?.palette {
            panel?.palette = hostPalette
        }
    }

    private func ensureToggle(in host: UIView, above plane: UIView) {
        if toggleButton == nil {
            let button = UIButton(type: .system)
            button.setTitle(String(localized: "九宫格"), for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            button.backgroundColor = (host as? FullKeyboardView)?.palette.chipFill ?? .secondarySystemBackground
            button.setTitleColor((host as? FullKeyboardView)?.palette.textBase ?? .label, for: .normal)
            button.layer.cornerRadius = 8
            button.accessibilityIdentifier = "mod-t9-toggle"
            button.addTarget(self, action: #selector(toggleTapped), for: .touchUpInside)
            toggleButton = button
        }
        if let toggleButton, toggleButton.superview !== host {
            host.insertSubview(toggleButton, aboveSubview: plane)
        }
    }

    @objc private func toggleTapped() {
        switchType(.t9)
    }

    private func switchType(_ type: FoldKeyboardType) {
        feedback?()
        FoldFormStore.shared.setType(type, for: currentForm)
        host?.setNeedsLayout()
    }

    private func refreshPanel() {
        panel?.update(digits: digits, syllableOptions: T9Syllables.firstSyllableOptions(for: digits))
    }

    private func digit(_ digit: String) {
        feedback?()
        if digit == "重输" {
            digits = ""
        } else if digit == "'" {
            if let first = T9Syllables.firstSyllableOptions(for: digits).first {
                pickSyllable(first)
                return
            }
        } else {
            digits += digit
        }
        refreshPanel()
    }

    private func pickSyllable(_ syllable: String) {
        feedback?()
        guard let engine else { return }
        for letter in syllable {
            _ = engine.typePinyinLetter(String(letter))
        }
        digits = String(digits.dropFirst(T9Syllables.code(for: syllable).count))
        refreshPanel()
        refresh?()
    }

    private func feedDigits() {
        guard !digits.isEmpty, let engine else { return }
        if let segmentation = T9Syllables.bestSegmentation(for: digits) {
            for syllable in segmentation {
                for letter in syllable { _ = engine.typePinyinLetter(String(letter)) }
            }
        }
        digits = ""
        refreshPanel()
        refresh?()
    }

    private func space() {
        feedback?()
        guard let engine else { return }
        feedDigits()
        if engine.pinyin.candidates != nil {
            _ = engine.commitPinyinFirstCandidate()
        } else {
            engine.target.insertText(" ")
            _ = engine.textDidChange()
        }
        refresh?()
    }

    private func deleteBackward() {
        feedback?()
        guard let engine else { return }
        if !digits.isEmpty {
            digits.removeLast()
            refreshPanel()
            return
        }
        if engine.pinyin.candidates != nil {
            _ = engine.deletePinyinBackward()
        } else {
            engine.target.deleteBackward()
            _ = engine.textDidChange()
        }
        refresh?()
    }

    private func returnKey() {
        feedback?()
        guard let engine else { return }
        feedDigits()
        if engine.commitPinyinRaw() {
            refresh?()
            return
        }
        engine.target.insertText("\n")
        _ = engine.textDidChange()
        refresh?()
    }

    private func punctuation(_ mark: String) {
        feedback?()
        guard let engine else { return }
        feedDigits()
        _ = engine.commitPinyinFirstCandidate()
        engine.target.insertText(mark)
        _ = engine.textDidChange()
        refresh?()
    }
}
