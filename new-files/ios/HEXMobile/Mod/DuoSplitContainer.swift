import SwiftUI

// hex-mod route2 M1: 主 App 最小双列容器（regular 态专用）。
//
// 设计（route2-module-map M1，消解 R-06）：
// - 左列是原版 homeView 本体（不复制、不改行），右列是承接
//   `settingsPath` 的 NavigationStack；home 行的 Button 程序化写
//   `settingsPath = [page]` 后，右列栈的 navigationDestination 承接——
//   从第一行起就不存在「NavigationLink(value:) 无承接栈」的旧病（21/38b 教训）。
// - 未选页时右列显示品牌占位（原版 HexMarkView + "Hex"，不新增文案面）。
// - compact 态不进此容器，ContentView 的钩子在开关关或 compact 时
//   走原版单栏 NavigationStack，逐位一致。
struct DuoSplitContainer<Sidebar: View, Detail: View>: View {
    @Binding var settingsPath: [SettingsPage]
    @ViewBuilder var sidebar: () -> Sidebar
    @ViewBuilder var detail: (SettingsPage) -> Detail

    var body: some View {
        NavigationSplitView {
            sidebar()
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 400)
        } detail: {
            NavigationStack(path: $settingsPath) {
                placeholder
                    .navigationDestination(for: SettingsPage.self) { page in
                        detail(page)
                    }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    /// 右列未选设置页时的占位：原版品牌样式，不新增文案。
    private var placeholder: some View {
        VStack(spacing: 10) {
            HexMarkView(size: 28, color: HexTheme.textBase)
            Text("Hex")
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.2)
                .foregroundStyle(HexTheme.textBase)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HexTheme.bgDeep.ignoresSafeArea())
    }
}
