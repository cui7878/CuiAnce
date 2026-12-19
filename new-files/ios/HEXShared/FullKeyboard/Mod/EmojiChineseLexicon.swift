import Foundation

// hex-mod route2 M9: 表情中文搜索词表（R-10，默认关）。开启时分类名
// 显示中文、中文查询译为上游英文搜索词再走原版 EmojiLibrary.search；
// 关闭时 EmojiLibrary 钩子直通原文，行为与原版逐位一致。词表只做
// 常用高频词（约 120 条），未覆盖的中文查询原样交给上游（搜不到即
// 空结果，与原版对未知词的行为一致，不报错）。
nonisolated enum EmojiChineseLexicon {
    /// 上游 EmojiCategory case 名 → 中文分类名（上游为 Int 原始值枚举，
    /// 钩子以 "\(self)" 取 case 名）。
    static let categoryTitles: [String: String] = [
        "smileysPeople": "表情与人物",
        "animalsNature": "动物与自然",
        "foodDrink": "食物与饮品",
        "activity": "活动",
        "travelPlaces": "旅行与地点",
        "objects": "物品",
        "symbols": "符号",
        "flags": "旗帜",
    ]

    /// 表情中文开关（nonisolated 直读扩展侧 JSON，供 EmojiLibrary 的
    /// nonisolated 钩子使用；与 KeyboardAdjustStore 同一文件同一键）。
    static func isEnabled() -> Bool {
        guard ModSwitch.emojiChinese else { return false }
        guard let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("KeyboardAdjust.json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return (object["emojiChinese"] as? NSNumber)?.boolValue ?? false
    }

    /// 中文查询 → 上游英文搜索词（键为用户输入的中文词或其常用简称）。
    static let searchTerms: [String: String] = [
        "笑": "smile", "大笑": "laugh", "开心": "happy", "哭": "cry", "大哭": "sob",
        "爱": "love", "喜欢": "like", "心": "heart", "爱心": "heart", "红心": "heart",
        "生气": "angry", "怒": "angry", "怕": "fear", "害怕": "scared", "惊讶": "surprise",
        "累": "tired", "困": "sleepy", "睡觉": "sleep", "睡": "sleep", "晕": "dizzy",
        "病": "sick", "生病": "sick", "口罩": "mask", "发烧": "fever", "吐": "vomit",
        "赞": "thumbs up", "点赞": "thumbs up", "好": "good", "棒": "great", "鼓掌": "clap",
        "祈祷": "pray", "合十": "pray", "握手": "handshake", "挥手": "wave", "拳头": "fist",
        "猫": "cat", "狗": "dog", "熊猫": "panda", "熊": "bear", "兔": "rabbit", "兔子": "rabbit",
        "鸟": "bird", "鱼": "fish", "马": "horse", "猪": "pig", "猴": "monkey", "猴子": "monkey",
        "花": "flower", "玫瑰": "rose", "树": "tree", "太阳": "sun", "月亮": "moon", "星星": "star",
        "雨": "rain", "雪": "snow", "火": "fire", "水": "water", "彩虹": "rainbow",
        "咖啡": "coffee", "茶": "tea", "啤酒": "beer", "酒": "wine", "蛋糕": "cake",
        "生日": "birthday", "礼物": "gift", "苹果": "apple", "香蕉": "banana", "西瓜": "watermelon",
        "饭": "rice", "面": "noodles", "汉堡": "burger", "披萨": "pizza", "寿司": "sushi",
        "车": "car", "汽车": "car", "飞机": "airplane", "火车": "train", "船": "ship",
        "房子": "house", "家": "home", "学校": "school", "医院": "hospital", "钱": "money",
        "手机": "phone", "电脑": "computer", "书": "book", "笔": "pen", "钥匙": "key",
        "球": "ball", "足球": "soccer", "篮球": "basketball", "音乐": "music", "吉他": "guitar",
        "电影": "movie", "相机": "camera", "照片": "photo", "游戏": "game", "奖杯": "trophy",
        "眼睛": "eyes", "看": "look", "耳朵": "ear", "嘴": "mouth", "脸": "face",
        "男人": "man", "女人": "woman", "宝宝": "baby", "婴儿": "baby", "老人": "old",
        "警察": "police", "医生": "doctor", "老师": "teacher", "圣诞": "christmas", "新年": "new year",
        "红包": "red envelope", "灯笼": "lantern", "鞭炮": "firecracker", "月饼": "mooncake", "粽子": "zongzi",
        "ok": "ok", "好的": "ok", "谢谢": "thank", "对不起": "sorry", "拜拜": "bye",
        "加油": "cheer", "干杯": "cheers", "庆祝": "celebrate", "派对": "party", "气球": "balloon",
        "问号": "question", "感叹号": "exclamation", "对": "check", "错": "cross", "禁止": "prohibited",
    ]

    /// 分类中文名（开关开时由 EmojiLibrary.title 钩子调用）。
    static func categoryTitle(for rawValue: String) -> String? {
        categoryTitles[rawValue]
    }

    /// 中文查询翻译：逐字/整词命中词表则译为英文搜索词组；未命中返回 nil
    /// （调用方用原文搜索）。多词查询逐词翻译、空格连接。
    static func translatedQuery(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let whole = searchTerms[trimmed] { return whole }
        // 无空格中文串：贪心最长匹配切分，能译的词译、其余丢弃；
        // 一词未译返回 nil 走原文。
        var translated: [String] = []
        var rest = trimmed[...]
        while !rest.isEmpty {
            var matched: (String, Int)?
            let maxLen = min(4, rest.count)
            for length in stride(from: maxLen, through: 1, by: -1) {
                let piece = String(rest.prefix(length))
                if let term = searchTerms[piece] {
                    matched = (term, length)
                    break
                }
            }
            if let matched {
                translated.append(matched.0)
                rest = rest.dropFirst(matched.1)
            } else {
                rest = rest.dropFirst()
            }
        }
        return translated.isEmpty ? nil : translated.joined(separator: " ")
    }
}
