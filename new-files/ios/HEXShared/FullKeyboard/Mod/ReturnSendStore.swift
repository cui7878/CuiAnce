import Foundation
import UIKit

// hex-mod route2 M10 (B9): 回车发送文案存储（扩展侧 Library/ReturnSend.json，
// 默认开）。开：回车键按 returnKeyType 显示中文动作词（发送/前往/搜索…），
// 动作型蓝底；关：恒为普通 return 箭头、非动作色。只改样式不改行为：
// 组字中回车上屏原文由上游路径保证（R-09），本模块无按键行为钩子。
final class ReturnSendStore: @unchecked Sendable {
    static let shared = ReturnSendStore()

    private struct File: Codable {
        var enabled: Bool = true
    }

    private let lock = NSLock()
    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ReturnSend.json")
    }

    var enabled: Bool {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return file.enabled
    }

    func setEnabled(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        file.enabled = value
        save()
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

extension FullKeyboardView {
    /// 当前回车文案（M2 的 T9 回车键绘制消费；nil 时 T9 走原版符号）。
    var modReturnTextLabel: String? { plane.returnStyle.textLabel }

    /// 当前回车是否动作型（T9 同步蓝底判定）。
    var modReturnIsAction: Bool { plane.returnStyle.isAction }
}

// MARK: - M10 装配

@MainActor
extension FullKeyboardView {
    func modSetUpReturnSend() {
        ModSettingsRegistry.shared.register(ModSettingsSection(id: "returnSend", title: "回车") { [weak self] in
            let on = ReturnSendStore.shared.enabled
            return [.action(
                id: "returnsend-toggle",
                title: "回车显示发送",
                detail: on ? "按输入框类型显示发送/前往/搜索等文案" : "恒为换行箭头",
                buttonTitle: on ? "已开" : "已关"
            ) {
                ReturnSendStore.shared.setEnabled(!ReturnSendStore.shared.enabled)
                self?.refreshReturnKey()
                self?.plane.setNeedsDisplay()
                if let settings = self?.modPanels.presentedView as? ModSettingsPanelView {
                    settings.reload()
                }
            }]
        })
    }
}
