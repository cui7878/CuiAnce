import Foundation

// hex-mod route2 M2 (B7): 折叠/展开键盘类型分别选——每形态独立存储、切换形态自动套用。
//
// 与旧 patch13 的区别（REWORK）：旧版只有「宽度阈值单选 + 锁定」，展开/折叠共用一个
// 选择；本版按 governing B7 每形态各存一份选择（foldedType / unfoldedType），
// 形态判定以原版 KeyboardPosture 为准（cover=折叠，unfoldedWide/Tall=展开），
// 宽度只在 posture 为 .phone 的非折叠设备上兜底为 phone 形态（默认全键盘，
// 不改变普通 iPhone 的开箱行为）。
// 存储：扩展容器 Library/FoldForm.json，不依赖 App Group。
// 模拟器门禁覆盖：`--mod-foldform folded=full|t9`（可重复，unfolded/phone 同理）。

nonisolated enum FoldForm: String, Sendable {
    case folded
    case unfolded
    case phone

    init(posture: KeyboardPosture) {
        switch posture {
        case .cover: self = .folded
        case .unfoldedWide, .unfoldedTall: self = .unfolded
        case .phone: self = .phone
        }
    }
}

nonisolated enum FoldKeyboardType: String, Sendable {
    case t9
    case full
}

@MainActor
final class FoldFormStore {
    static let shared = FoldFormStore()

    private struct File: Codable {
        var folded: String = FoldKeyboardType.t9.rawValue
        var unfolded: String = FoldKeyboardType.full.rawValue
        var phone: String = FoldKeyboardType.full.rawValue
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FoldForm.json")
    }

    func type(for form: FoldForm) -> FoldKeyboardType {
        if let override = Self.argumentOverrides[form.rawValue],
           let type = FoldKeyboardType(rawValue: override) {
            return type
        }
        loadIfNeeded()
        let raw: String
        switch form {
        case .folded: raw = file.folded
        case .unfolded: raw = file.unfolded
        case .phone: raw = file.phone
        }
        return FoldKeyboardType(rawValue: raw) ?? .full
    }

    func setType(_ type: FoldKeyboardType, for form: FoldForm) {
        loadIfNeeded()
        switch form {
        case .folded: file.folded = type.rawValue
        case .unfolded: file.unfolded = type.rawValue
        case .phone: file.phone = type.rawValue
        }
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

    private static let argumentOverrides: [String: String] = {
        #if targetEnvironment(simulator)
        var out: [String: String] = [:]
        let args = ProcessInfo.processInfo.arguments
        for (index, arg) in args.enumerated() where arg == "--mod-foldform" && index + 1 < args.count {
            let pair = args[index + 1].split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            out[String(pair[0])] = String(pair[1])
        }
        return out
        #else
        return [:]
        #endif
    }()
}
