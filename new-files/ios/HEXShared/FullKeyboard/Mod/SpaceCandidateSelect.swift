import UIKit

// hex-mod route2 M4: 空格滑动选候选状态机（B⑤：横滑移高亮、下滑选候选）。
// 守卫 R-05：仅组字且候选可见时接管空格滑动；无候选时直通原版
// 语言滑动/触控板路径（FullKeyboardEngine+Trackpad 钩子在原版分支之前判定）。
// 下滑两段：dy>=26 选中文高亮候选；dy>=52 且该词有译文时选译文上屏。

@MainActor
struct SpaceCandidateSelect {
    private(set) var isActive = false
    private(set) var highlightIndex: Int?
    /// 本次滑动已下滑选词（空格抬起不得再触发 typeSpace）。
    private(set) var didSelect = false
    private var revision: UInt64 = 0
    private var conversionCount = 0

    static let activationDistance: CGFloat = 18
    static let stepDistance: CGFloat = 28
    static let selectDistance: CGFloat = 26
    static let translationSelectDistance: CGFloat = 52

    /// 空格触摸移动：返回 true 表示已接管（原版语言滑动/触控板不再处理）。
    mutating func move(
        dx: CGFloat, dy: CGFloat, candidates: PinyinCandidates?,
        translations: [String: String], engine: FullKeyboardEngine
    ) -> Bool {
        guard ModSwitch.bilingual, let candidates, candidates.itemCount > 0 else {
            reset()
            return false
        }
        if revision != candidates.revision {
            revision = candidates.revision
            conversionCount = Self.conversionCount(in: candidates)
            highlightIndex = nil
            isActive = false
        }
        guard conversionCount > 0 else { return false }
        if !isActive {
            guard abs(dx) >= Self.activationDistance, abs(dx) > abs(dy) else { return false }
            isActive = true
            didSelect = false
        }
        let stepped = Int(dx / Self.stepDistance)
        let next = min(max(stepped, 0), conversionCount - 1)
        if next != highlightIndex {
            highlightIndex = next
            // 142: 高亮通知延到下一 runloop——同步 onChange 在
            // touchMoved 内重入 refreshStrip/layout，场景在 dx20
            // 激活步挂死（141 rearm 守卫后仍停 dx20-preMove）。
            // 真机手指滑动同理：高亮下一帧同步即可。
            DispatchQueue.main.async { engine.onChange?() }
        }
        if dy >= Self.translationSelectDistance, let index = highlightIndex,
           let action = Self.action(forConversion: index, in: candidates) {
            let text = candidates.conversion(at: index).text
            if let translation = translations[text], !translation.isEmpty,
               engine.commitPinyinTranslation(translation, action: action, revision: candidates.revision) {
                finish(engine: engine)
                return true
            }
        }
        if dy >= Self.selectDistance, let index = highlightIndex,
           let action = Self.action(forConversion: index, in: candidates) {
            if engine.choosePinyinCandidate(action, revision: candidates.revision) {
                finish(engine: engine)
                return true
            }
        }
        return true
    }

    /// 空格抬起：已下滑选词则吞掉本次空格；未选词则复位并放行原版空格行为。
    mutating func lift(consumed: Bool) -> Bool {
        let wasActive = isActive
        reset()
        return wasActive && consumed
    }

    mutating func reset() {
        isActive = false
        highlightIndex = nil
    }

    private mutating func finish(engine: FullKeyboardEngine) {
        didSelect = true
        reset()
        DispatchQueue.main.async { engine.onChange?() }
    }

    mutating func clearDidSelect() {
        didSelect = false
    }

    static func conversionCount(in candidates: PinyinCandidates) -> Int {
        candidates.barEndIndex
    }

    static func action(forConversion index: Int, in candidates: PinyinCandidates) -> PinyinCandidateAction? {
        guard (0..<candidates.barEndIndex).contains(index) else { return nil }
        return candidates.conversion(at: index).action
    }
}
