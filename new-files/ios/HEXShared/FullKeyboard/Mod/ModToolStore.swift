import UIKit

// hex-mod route2 M-TB: 工具目录 + 工具栏状态存储。
// 存储：扩展侧 Library/ModTools.json（顺序/显隐/空闲模式），不依赖 App Group。
// 工具由各模块在启动时注册（FullKeyboardView 钩子一行 register），
// 未注册模块的工具不出现在目录中——单模块批次可独立编译运行。

struct ModToolDescriptor: Equatable {
    let id: String
    let title: String
    let symbolName: String
    let needsFullAccess: Bool

    static func == (lhs: ModToolDescriptor, rhs: ModToolDescriptor) -> Bool { lhs.id == rhs.id }
}

@MainActor
enum ModToolCatalog {
    private(set) static var registered: [ModToolDescriptor] = []

    static func register(_ tool: ModToolDescriptor) {
        guard !registered.contains(tool) else { return }
        registered.append(tool)
    }

    static func descriptor(id: String) -> ModToolDescriptor? {
        registered.first { $0.id == id }
    }

    // 内置工具（M-TB 自有：设置与更多网格）。
    static let settings = ModToolDescriptor(
        id: "settings", title: "设置", symbolName: "gearshape", needsFullAccess: false
    )
    static let more = ModToolDescriptor(
        id: "more", title: "更多", symbolName: "ellipsis.circle", needsFullAccess: false
    )

    static func registerBuiltIns() {
        register(settings)
        register(more)
    }
}

enum ModIdleStripMode: String, Codable {
    /// 空闲态显示工具行（建议槽右移让位）。
    case tools
    /// 空闲态留白：工具行隐藏，条带与原版一致。
    case blank
}

@MainActor
final class ModToolStore {
    static let shared = ModToolStore()

    private struct File: Codable {
        var order: [String] = []
        var hidden: [String] = []
        var idleMode: ModIdleStripMode = .tools
    }

    private var file = File()
    private var loaded = false
    private let fileName = "ModTools.json"

    /// 工具默认顺序（未注册的 id 自动跳过，注册后按此序插入）。
    static let defaultOrder = ["clipboard", "translate", "dismiss", "settings", "more"]

    var idleMode: ModIdleStripMode {
        loadIfNeeded()
        return file.idleMode
    }

    func setIdleMode(_ mode: ModIdleStripMode) {
        loadIfNeeded()
        file.idleMode = mode
        save()
    }

    /// 全部已注册工具按用户顺序（新注册工具按 defaultOrder 位置补入）。
    var orderedTools: [ModToolDescriptor] {
        loadIfNeeded()
        var ids = file.order.filter { ModToolCatalog.descriptor(id: $0) != nil }
        for id in Self.defaultOrder where ModToolCatalog.descriptor(id: id) != nil && !ids.contains(id) {
            ids.append(id)
        }
        for tool in ModToolCatalog.registered where !ids.contains(tool.id) {
            ids.append(tool.id)
        }
        return ids.compactMap { ModToolCatalog.descriptor(id: $0) }
    }

    func isHidden(_ id: String) -> Bool {
        loadIfNeeded()
        return file.hidden.contains(id)
    }

    func setHidden(_ hidden: Bool, for id: String) {
        loadIfNeeded()
        if hidden {
            if !file.hidden.contains(id) { file.hidden.append(id) }
        } else {
            file.hidden.removeAll { $0 == id }
        }
        save()
    }

    /// 工具行内联显示的工具（过滤隐藏与无完全访问不可用项）。
    func visibleTools(hasFullAccess: Bool) -> [ModToolDescriptor] {
        orderedTools.filter { tool in
            !isHidden(tool.id) && (!tool.needsFullAccess || hasFullAccess)
        }
    }

    func move(id: String, by offset: Int) {
        loadIfNeeded()
        var ids = orderedTools.map(\.id)
        guard let index = ids.firstIndex(of: id) else { return }
        let target = index + offset
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        file.order = ids
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = ModFileStore.read(fileName),
           let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(file) {
            ModFileStore.write(data, to: fileName)
        }
    }
}
