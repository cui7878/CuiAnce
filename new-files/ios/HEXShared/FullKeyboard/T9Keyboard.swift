import UIKit

// hex-mod: 折叠自动切换 + 九宫格（T9）拼音。
// iPhone Duo 折叠时键盘宽度窄，自动切九宫格；展开切回全键盘。
// 判定信号：键盘视图宽度（iOS 无公开折叠姿态 API，宽度是最可靠信号），
// 阈值可调（默认 560pt）。切换不丢组字：T9 数字先转成拼音音节再喂给
// 同一个 Rime 引擎组字，引擎组字在两种布局间连续。
// 设置存扩展容器（Library/FoldLayout.json）：自动切换开关（默认开）、
// 布局锁定（自动/九宫格/全键盘）、宽度阈值。
@MainActor
final class FoldLayoutSettingsStore {
    static let shared = FoldLayoutSettingsStore()

    enum Lock: String, CaseIterable {
        case auto
        case t9
        case full

        var title: String {
            switch self {
            case .auto: return String(localized: "自动")
            case .t9: return String(localized: "九宫格")
            case .full: return String(localized: "全键盘")
            }
        }
    }

    /// hex-mod v4: 折叠/展开两种形态各自可选九宫格或全键盘（用户设计）。
    enum Form: String, CaseIterable {
        case t9
        case full

        var title: String {
            switch self {
            case .t9: return String(localized: "九宫格")
            case .full: return String(localized: "全键盘")
            }
        }
    }

    private struct File: Codable {
        var autoSwitch: Bool = true
        var lock: String = Lock.auto.rawValue
        var widthThreshold: Double = 560
        // hex-mod v4: 默认折叠=九宫格、展开=全键盘。
        var foldedForm: String = Form.t9.rawValue
        var unfoldedForm: String = Form.full.rawValue

        enum CodingKeys: String, CodingKey {
            case autoSwitch, lock, widthThreshold, foldedForm, unfoldedForm
        }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            autoSwitch = try container.decodeIfPresent(Bool.self, forKey: .autoSwitch) ?? true
            lock = try container.decodeIfPresent(String.self, forKey: .lock) ?? Lock.auto.rawValue
            widthThreshold = try container.decodeIfPresent(Double.self, forKey: .widthThreshold) ?? 560
            // 旧版锁定迁移：锁九宫格→两态皆九宫格；锁全键盘→两态皆全键盘。
            let migrated: (String, String) = switch Lock(rawValue: lock) ?? .auto {
            case .t9: (Form.t9.rawValue, Form.t9.rawValue)
            case .full: (Form.full.rawValue, Form.full.rawValue)
            case .auto: (Form.t9.rawValue, Form.full.rawValue)
            }
            foldedForm = try container.decodeIfPresent(String.self, forKey: .foldedForm) ?? migrated.0
            unfoldedForm = try container.decodeIfPresent(String.self, forKey: .unfoldedForm) ?? migrated.1
        }
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FoldLayout.json")
    }

    var autoSwitch: Bool { loadIfNeeded(); return file.autoSwitch }
    var lock: Lock { loadIfNeeded(); return Lock(rawValue: file.lock) ?? .auto }
    var widthThreshold: CGFloat { loadIfNeeded(); return CGFloat(file.widthThreshold) }
    /// hex-mod v4: 折叠时形态 / 展开时形态，各自独立设置。
    var foldedForm: Form { loadIfNeeded(); return Form(rawValue: file.foldedForm) ?? .t9 }
    var unfoldedForm: Form { loadIfNeeded(); return Form(rawValue: file.unfoldedForm) ?? .full }

    func setAutoSwitch(_ value: Bool) { loadIfNeeded(); file.autoSwitch = value; save() }
    func setLock(_ value: Lock) { loadIfNeeded(); file.lock = value.rawValue; save() }
    func setWidthThreshold(_ value: CGFloat) { loadIfNeeded(); file.widthThreshold = Double(value); save() }
    func setFoldedForm(_ value: Form) { loadIfNeeded(); file.foldedForm = value.rawValue; save() }
    func setUnfoldedForm(_ value: Form) { loadIfNeeded(); file.unfoldedForm = value.rawValue; save() }

    /// 当前宽度是否折叠态（宽度阈值判定，与既有信号一致）。
    func isFolded(width: CGFloat) -> Bool { width < widthThreshold }

    /// 当前宽度下是否应使用九宫格：按折叠/展开各自的形态设置自动切换。
    func usesT9(width: CGFloat) -> Bool {
        isFolded(width: width) ? foldedForm == .t9 : unfoldedForm == .t9
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = decoded
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// hex-mod: T9 音节切分。数字串 → 拼音音节候选（标准普通话音节表）。
// 数字映射：2=ABC 3=DEF 4=GHI 5=JKL 6=MNO 7=PQRS 8=TUV 9=WXYZ。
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
    /// 且剩余部分也能切分（或为空）。按剩余长度升序（长音节优先）。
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

    /// 完整切分（音节数最少、长音节优先）；切不完返回 nil。
    static func bestSegmentation(for digits: String) -> [String]? {
        guard !digits.isEmpty else { return [] }
        // DP: dp[i] = digits[i...] 的最佳切分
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

// hex-mod: 九宫格键盘面板。数字键累积数字串，顶部音节行选音节喂引擎组字；
// 空格选首选（无组字时先按最佳切分喂音节）；删除先删数字、再删组字。
@MainActor
final class T9PanelView: UIView {
    var onDigit: ((String) -> Void)?
    var onSyllable: ((String) -> Void)?
    var onSpace: (() -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onPunctuation: ((String) -> Void)?
    var onSwitchToFull: (() -> Void)?

    private let style = PanelStyle.current()
    private var returnButton: UIButton? // hex-mod v4: 回车键（文案随回车发送开关）
    private let syllableRow = UIScrollView()
    private let syllableStack = UIStackView()
    private let digitsLabel = UILabel()
    private var punctuationIndex = 0
    private static let punctuations = ["，", "。", "？", "！", "、", "；", "："]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = style.background // hex-mod v2: 跟随主题

        digitsLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        digitsLabel.textColor = style.secondaryText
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
        let space = makeKey(main: "空格", sub: "")
        bottom.addArrangedSubview(space)
        let returnKey = makeKey(main: "回车", sub: "")
        returnButton = returnKey // hex-mod v4
        bottom.addArrangedSubview(returnKey)
        bottom.addArrangedSubview(makeKey(main: "全键盘", sub: ""))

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
        var title = AttributedString(main)
        title.font = .systemFont(ofSize: 20, weight: .medium)
        title.foregroundColor = style.keyText
        if !sub.isEmpty {
            var subText = AttributedString("\n" + sub)
            subText.font = .systemFont(ofSize: 10)
            subText.foregroundColor = style.secondaryText
            title.append(subText)
        }
        button.configuration = .plain()
        button.configuration?.attributedTitle = title
        button.titleLabel?.numberOfLines = 2
        button.titleLabel?.textAlignment = .center
        button.backgroundColor = style.key
        button.layer.cornerRadius = 10
        button.accessibilityLabel = main
        button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
        return button
    }

    // hex-mod v4: 回车发送——九宫格回车键文案跟随宿主 App（发送/搜索…/回车）。
    // accessibilityLabel 保持「回车」作点按路由标识，只换可见标题。
    func setReturnLabel(_ label: String) {
        guard let returnButton else { return }
        var title = AttributedString(label)
        title.font = .systemFont(ofSize: 20, weight: .medium)
        title.foregroundColor = style.keyText
        returnButton.configuration?.attributedTitle = title
    }

    func update(digits: String, syllableOptions: [String]) {
        digitsLabel.text = digits.isEmpty ? String(localized: "九宫格") : digits
        syllableStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for syllable in syllableOptions.prefix(12) {
            let button = UIButton(type: .system)
            button.setTitle(syllable, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15)
            button.backgroundColor = style.card
            button.setTitleColor(style.keyText, for: .normal)
            button.layer.cornerRadius = 8
            button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            button.addTarget(self, action: #selector(syllableTapped(_:)), for: .touchUpInside)
            syllableStack.addArrangedSubview(button)
        }
    }

    @objc private func syllableTapped(_ sender: UIButton) {
        guard let syllable = sender.currentTitle else { return }
        onSyllable?(syllable)
    }

    @objc private func keyTapped(_ sender: UIButton) {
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
        case "'", "重输":
            onDigit?(label)
        default:
            onDigit?(label)
        }
    }
}
