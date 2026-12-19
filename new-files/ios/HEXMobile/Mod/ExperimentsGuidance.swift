import SwiftUI

// hex-mod route2 ME: 实验页指引卡（主 App）。全能签（App Group 不可用）
// 时主 App 与键盘不共享存储：此页开关只影响主 App 听写，键盘侧实验在
// 键盘内「键盘设置 › 实验」调整。App Group 可用时本卡隐藏，页面结构
// 与上游一致。插入点：ExperimentsSettingsPage body 首行（112 钩子）。
struct ExperimentsGuidanceCard: View {
    var body: some View {
        if ExperimentStore.isStrictMode {
            SettingsCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "键盘实验在键盘内设置"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(String(localized: "当前签名下主 App 与键盘不共享存储：本页开关只影响主 App 听写。键盘的实验开关（主题、布局、滑行等）在键盘内长按设置 › 实验里调整，各存一份。多语言模型的键盘听写还需在键盘内下载模型。"))
                        .font(.system(size: 13))
                        .foregroundStyle(HexTheme.textMuted)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("mod-experiments-guidance")
        }
    }
}
