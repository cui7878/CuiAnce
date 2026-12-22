#if targetEnvironment(simulator)
import UIKit

// hex-mod v5 patch39a: 全量点击普查引擎（census-harness-design.md 落地）。
// 坐标级注入：目标点换算到 window 坐标做 window.hitTest 全链证明，
// 再按控件类型投递（UIControl sendActions / 引擎触摸 / AX activate）；
// 每项连点 3 次统计成功率（<100% 即红），响应归属 miss/swallowed/wrong
// 逐项记录；before/after 状态快照 diff 作 oracle；失败项 drawHierarchy
// 截图落 Documents/census-<面>-<态>-<id>.png。仅模拟器构建包含。

@MainActor
final class CensusEngine {
    let surface: String
    let mode: String
    /// 路线 2 基线标注：true = 只用上游已有入口（干净上游树可跑基线）；
    /// false = mod 专属面（设置面板/剪贴板/翻译/计算器/跨屏/T9 等）。
    var baseline = false
    /// 失败截图渲染根（舞台键盘视图）。
    var rootView: UIView?
    /// 布局代次探针（engine rebuildLayout 计数），由舞台注入。
    var layoutGeneration: (() -> Int)?

    private(set) var items: [[String: Any]] = []
    var recordedIdsList: [String] { Array(recordedIds) }
    private var recordedIds: Set<String> = []
    /// 源码清单期望 ID（防缩水）；finalize 时与运行时枚举对照。
    var expectedIds: [String] = []
    private(set) var unexpectedIds: [String] = []

    init(surface: String, mode: String) {
        self.surface = surface
        self.mode = mode
    }

    // MARK: - settle（runloop 轮询，替代固定 sleep）

    @discardableResult
    func settle(timeout: TimeInterval = 2.0, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    func settleFixed(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    // MARK: - window hitTest 全链

    func windowPoint(of view: UIView, fraction: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> CGPoint {
        let local = CGPoint(x: view.bounds.width * fraction.x, y: view.bounds.height * fraction.y)
        return view.convert(local, to: nil)
    }

    func windowFrame(of view: UIView) -> [Double] {
        let r = view.convert(view.bounds, to: nil)
        return [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)]
    }

    /// 自 window 起逐级 hitTest 的类名链 + 链末端视图。
    func hitChain(at point: CGPoint, in window: UIWindow) -> (chain: [String], hit: UIView?) {
        guard let hit = window.hitTest(point, with: nil) else { return (["UIWindow"], nil) }
        var chain: [String] = []
        var cursor: UIView? = hit
        while let view = cursor {
            chain.append(String(describing: type(of: view)))
            cursor = view.superview
        }
        return (Array(chain.reversed()), hit)
    }

    func hitDesc(_ view: UIView?) -> String {
        guard let view else { return "nil" }
        if let id = view.accessibilityIdentifier, !id.isEmpty { return id }
        if let label = view.accessibilityLabel, !label.isEmpty { return label }
        return String(describing: type(of: view))
    }

    /// 整窗布局落定：宿主按 preferredHeight 增高键盘是异步的，面板呈现后
    /// 立即量帧/点按会读到高度未达的过渡帧（120-panel-settle-fix，M11 同症
    /// 推广）。轮询至目标窗口 frame 非零且两遍布局间稳定后才量/点。
    @discardableResult
    func settleLayout(for view: UIView, timeout: TimeInterval = 1.5) -> Bool {
        guard view.window != nil else { return false }
        var previous: CGRect?
        return settle(timeout: timeout) {
            view.window?.layoutIfNeeded()
            view.layoutIfNeeded()
            let frame = view.convert(view.bounds, to: nil)
            let stable = previous.map {
                abs($0.minX - frame.minX) < 0.5 && abs($0.minY - frame.minY) < 0.5
                    && abs($0.width - frame.width) < 0.5 && abs($0.height - frame.height) < 0.5
            } ?? false
            previous = frame
            return stable && frame.width > 0 && frame.height > 0
        }
    }

    /// 落定后命中检查：先整窗落定再取落点（调用方预先算的 point 在
    /// 宿主增高后过期，hitCheck 内部布局救不回过期落点）。
    func hitCheckSettled(target: UIView) -> (ok: Bool, chain: [String], desc: String, hit: UIView?) {
        _ = settleLayout(for: target)
        return hitCheck(target: target, point: windowPoint(of: target))
    }

    /// 命中须为 target 或其后代（面板错位/被遮挡时落到祖先或兄弟即 miss）。
    func hitCheck(target: UIView, point: CGPoint) -> (ok: Bool, chain: [String], desc: String, hit: UIView?) {
        // Settle layout first: freshly presented panels report zero/stale
        // frames until the window lays out, which read as hit misses.
        target.window?.layoutIfNeeded()
        target.window?.layoutIfNeeded()
        guard let window = target.window else { return (false, [], "no-window", nil) }
        let (chain, hit) = hitChain(at: point, in: window)
        var ok = false
        var cursor: UIView? = hit
        while let view = cursor {
            if view === target { ok = true; break }
            cursor = view.superview
        }
        return (ok, chain, hitDesc(hit), hit)
    }

    /// UIControl 投递：window hitTest 落点证明后 sendActions。
    /// UISwitch/UISegmentedControl/UISlider 的值翻转由调用方在 action 内完成
    /// （sendActions 本身不翻转开关，detail 须注明）。
    func tapControl(_ control: UIControl, fraction: CGPoint = CGPoint(x: 0.5, y: 0.5),
                    action: (UIControl) -> Void) -> (hit: Bool, chain: [String], desc: String) {
        // 落定重试：宿主增高/面板展开未落定时落点过期或落在面板 bounds 外，
        // 轮询整窗布局至命中成立后才投递动作（动作只投递一次）。
        var lastCheck = (ok: false, chain: [String](), desc: "no-window", hit: UIView?.none)
        // 139: 落点稳定两轮才投递——条带 re-offer/面板展开重排中帧
        // 漂移时单轮命中成立、投递瞬间已过期（strip paste 间歇 miss）。
        var lastPoint = CGPoint(x: -1, y: -1)
        let landed = settle(timeout: 4.0) {
            control.window?.layoutIfNeeded()
            control.layoutIfNeeded()
            let point = self.windowPoint(of: control, fraction: fraction)
            lastCheck = self.hitCheck(target: control, point: point)
            defer { lastPoint = point }
            return lastCheck.ok && point == lastPoint
        }
        guard landed else { return (false, lastCheck.chain, lastCheck.desc) }
        action(control)
        return (true, lastCheck.chain, lastCheck.desc)
    }

    func tapControl(_ control: UIControl, fraction: CGPoint = CGPoint(x: 0.5, y: 0.5),
                    event: UIControl.Event = .touchUpInside) -> (hit: Bool, chain: [String], desc: String) {
        // 123: 只发一次。UIButton 对 primaryActionTriggered 注册的
        // UIAction 在 touchUpInside 派发时同样触发，双发会让这类按钮
        // 动作执行两次（清空二段确认被一次点按走完 arm+confirm、翻译
        // 交换钮交换两次复原、工具序移动两次）——123 修复轮多项
        // swallowed/miss 的共同根因。target-action 的 touchUpInside
        // 接线与 UIAction 两路均由单发覆盖。
        tapControl(control, fraction: fraction) {
            $0.sendActions(for: event)
        }
    }

    /// 任意视图点按（自定义动作版）：hitTest 落点证明后执行调用方动作
    /// （如集合视图 didSelect、表格行选择等真实路径）。
    func tapView(_ view: UIView, fraction: CGPoint = CGPoint(x: 0.5, y: 0.5),
                 action: () -> Void) -> (hit: Bool, chain: [String], desc: String) {
        var lastCheck = (ok: false, chain: [String](), desc: "no-window", hit: UIView?.none)
        let landed = settle(timeout: 2.5) {
            view.window?.layoutIfNeeded()
            view.layoutIfNeeded()
            let point = self.windowPoint(of: view, fraction: fraction)
            lastCheck = self.hitCheck(target: view, point: point)
            return lastCheck.ok
        }
        guard landed else { return (false, lastCheck.chain, lastCheck.desc) }
        action()
        return (true, lastCheck.chain, lastCheck.desc)
    }

    // hex-mod route2 101h: AX 标识定位 + 坐标点按（M2 T9 面板键/音节钮经
    // accessibilityIdentifier 定位，落点仍走 window hitTest 全链证明后投递）。
    static func axView(identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for subview in root.subviews {
            if let found = axView(identifier: identifier, in: subview) { return found }
        }
        return nil
    }

    func tapAx(identifier: String, in root: UIView) -> (hit: Bool, chain: [String], desc: String) {
        var found: UIView?
        _ = settle(timeout: 2.0) {
            root.window?.layoutIfNeeded()
            root.layoutIfNeeded()
            found = Self.axView(identifier: identifier, in: root)
            return found != nil && found?.isHidden == false
        }
        guard let view = found, !view.isHidden else {
            return (false, [], "ax-missing:\(identifier)")
        }
        if let control = view as? UIControl {
            return tapControl(control)
        }
        return tapView(view)
    }

    // hex-mod route2 104h: AX 文案定位（提示 ✕/弹窗动作等只有
    // accessibilityLabel 的控件）+ 慢点按（touchDown 后停留再抬起，
    // 证明 0.6s 慢点按仍归属被点控件）+ 任意点命中归属查询。
    static func axView(label: String, in root: UIView) -> UIView? {
        if root.accessibilityLabel == label, !root.isHidden { return root }
        for subview in root.subviews {
            if let found = axView(label: label, in: subview) { return found }
        }
        return nil
    }

    func tapAxLabel(label: String, in root: UIView) -> (hit: Bool, chain: [String], desc: String) {
        var found: UIView?
        _ = settle(timeout: 2.0) {
            root.window?.layoutIfNeeded()
            root.layoutIfNeeded()
            found = Self.axView(label: label, in: root)
            return found != nil
        }
        guard let view = found else {
            return (false, [], "ax-label-missing:\(label)")
        }
        if let control = view as? UIControl {
            return tapControl(control)
        }
        return tapView(view)
    }

    /// 慢点按：window hitTest 落点证明后 touchDown → 停留 hold 秒 →
    /// touchUpInside（工具钮/槽位 0.6s 慢点按归属证明）。
    func slowTapControl(_ control: UIControl, hold: TimeInterval,
                        fraction: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> (hit: Bool, chain: [String], desc: String) {
        var check = (ok: false, chain: [String](), desc: "no-window", hit: UIView?.none)
        let landed = settle(timeout: 2.5) {
            control.window?.layoutIfNeeded()
            control.layoutIfNeeded()
            let point = self.windowPoint(of: control, fraction: fraction)
            check = self.hitCheck(target: control, point: point)
            return check.ok
        }
        guard landed else { return (false, check.chain, check.desc) }
        control.sendActions(for: .touchDown)
        settleFixed(hold)
        // 123: 单发（同 tapControl 双发根因）。
        control.sendActions(for: .touchUpInside)
        return (true, check.chain, check.desc)
    }

    /// 任意 window 点的命中归属（链末端描述 + 是否落在 target 内）。
    func hitOwner(at point: CGPoint, in root: UIView) -> (desc: String, chain: [String], insideRoot: Bool) {
        guard let window = root.window else { return ("no-window", [], false) }
        let (chain, hit) = hitChain(at: point, in: window)
        var inside = false
        var cursor: UIView? = hit
        while let view = cursor {
            if view === root { inside = true; break }
            cursor = view.superview
        }
        return (hitDesc(hit), chain, inside)
    }

    // hex-mod route2 109h: 开关/文本字段坐标投递（M8 面板填地址、ME 逐项拨动、
    // M9 滑杆三路落盘共用）。落点仍先走 window hitTest 全链证明，再按控件
    // 真实事件投递：UISwitch 以 setOn+valueChanged（sendActions 不翻转值，
    // 与 tapControl 注记一致）；UITextField 以 set text+editingChanged（产品
    // fieldChanged 监听 editingChanged 落盘）；UISlider 以 set value+事件组合。
    func tapSwitch(identifier: String, in root: UIView, on: Bool) -> (hit: Bool, chain: [String], desc: String) {
        root.layoutIfNeeded()
        guard let view = Self.axView(identifier: identifier, in: root),
              let toggle = view as? UISwitch, !toggle.isHidden else {
            return (false, [], "ax-missing:\(identifier)")
        }
        return tapControl(toggle) { _ in
            toggle.setOn(on, animated: false)
            toggle.sendActions(for: .valueChanged)
        }
    }

    func setFieldText(identifier: String, in root: UIView, text: String) -> (hit: Bool, chain: [String], desc: String) {
        root.layoutIfNeeded()
        guard let view = Self.axView(identifier: identifier, in: root),
              let field = view as? UITextField, !field.isHidden else {
            return (false, [], "ax-missing:\(identifier)")
        }
        return tapControl(field) { _ in
            field.text = text
            field.sendActions(for: .editingChanged)
        }
    }

    /// 滑杆投递：hitTest 证明后设值并按事件集发送（valueChanged 预览、
    /// touchUpInside/touchUpOutside/touchCancel 落盘三路各测一次，F6）。
    func driveSlider(identifier: String, in root: UIView, value: Float,
                     events: UIControl.Event) -> (hit: Bool, chain: [String], desc: String) {
        root.layoutIfNeeded()
        guard let view = Self.axView(identifier: identifier, in: root),
              let slider = view as? UISlider, !slider.isHidden else {
            return (false, [], "ax-missing:\(identifier)")
        }
        return tapControl(slider) { _ in
            slider.setValue(value, animated: false)
            slider.sendActions(for: events)
        }
    }

    /// AX 元素当前 frame（窗口坐标）与可见性（面板滚动区末行可达断言用）。
    func axFrame(identifier: String, in root: UIView) -> (frame: [Double], visible: Bool) {
        _ = settleLayout(for: root)
        root.layoutIfNeeded()
        guard let view = Self.axView(identifier: identifier, in: root) else {
            return ([0, 0, 0, 0], false)
        }
        let frame = windowFrame(of: view)
        var visible = !view.isHidden && view.alpha > 0.01 && frame[2] > 0 && frame[3] > 0
        // 滚动容器内元素：须与滚动视口相交才算可见。
        var cursor: UIView? = view
        while let current = cursor {
            if let scroll = current as? UIScrollView {
                let visibleRect = CGRect(x: scroll.contentOffset.x, y: scroll.contentOffset.y,
                                         width: scroll.bounds.width, height: scroll.bounds.height)
                let local = view.convert(view.bounds, to: scroll)
                if !visibleRect.intersects(local) { visible = false }
                break
            }
            cursor = current.superview
        }
        return (frame, visible)
    }

    /// 把 AX 元素滚入其滚动视口（面板内容滚至末行断言的前置动作）。
    @discardableResult
    func scrollAxToVisible(identifier: String, in root: UIView) -> Bool {
        root.layoutIfNeeded()
        guard let view = Self.axView(identifier: identifier, in: root) else { return false }
        var cursor: UIView? = view.superview
        while let current = cursor {
            if let scroll = current as? UIScrollView {
                let rect = view.convert(view.bounds, to: scroll)
                scroll.scrollRectToVisible(rect.insetBy(dx: 0, dy: -8), animated: false)
                root.layoutIfNeeded()
                _ = settleLayout(for: view)
                let settledRect = view.convert(view.bounds, to: scroll)
                scroll.scrollRectToVisible(settledRect.insetBy(dx: 0, dy: -8), animated: false)
                root.layoutIfNeeded()
                return true
            }
            cursor = current.superview
        }
        return false
    }

    /// 任意视图点按：hitTest 落点证明后对命中 UIControl 投递 touchUpInside，
    /// 非控件则走 accessibilityActivate。
    func tapView(_ view: UIView, fraction: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> (hit: Bool, chain: [String], desc: String) {
        var check = (ok: false, chain: [String](), desc: "no-window", hit: UIView?.none)
        let landed = settle(timeout: 2.5) {
            view.window?.layoutIfNeeded()
            view.layoutIfNeeded()
            let point = self.windowPoint(of: view, fraction: fraction)
            check = self.hitCheck(target: view, point: point)
            return check.ok
        }
        guard landed, let hit = check.hit else { return (false, check.chain, check.desc) }
        if let control = hit as? UIControl {
            control.sendActions(for: .touchUpInside)
        } else if let control = view as? UIControl {
            control.sendActions(for: .touchUpInside)
        } else {
            _ = hit.accessibilityActivate()
        }
        return (true, check.chain, check.desc)
    }

    // MARK: - 三连点 + 状态 oracle

    /// 每项连点 3 次：tap 返回命中证明；probe 给 before/after 状态快照；
    /// expect(before, after) 判响应；reset 在每次尝试后复位（清字段/关面板/
    /// store 还原由调用方闭包负责）。成功率 <100% 即红。
    func triple(id: String, method: String, frame: [Double], expectName: String,
                tap: () -> (hit: Bool, chain: [String], desc: String),
                probe: () -> [String: String],
                expect: ([String: String], [String: String]) -> Bool,
                reset: () -> Void,
                expectedDead: Bool = false,
                note: String = "",
                settleTimeout: TimeInterval = 1.0) {
        var successes = 0
        var lastHit = false
        var lastChain: [String] = []
        var lastDesc = ""
        var failKind: String?
        var detailParts: [String] = []
        let generationAtStart = layoutGeneration?() ?? -1
        var generationStable = true
        for attempt in 1...3 {
            let generationBefore = layoutGeneration?() ?? -1
            let before = probe()
            let result = tap()
            lastHit = result.hit
            lastChain = result.chain
            lastDesc = result.desc
            _ = settle(timeout: settleTimeout) { expect(before, probe()) }
            let after = probe()
            let generationAfter = layoutGeneration?() ?? -1
            if generationBefore != generationAfter { generationStable = false }
            let responded = expect(before, after)
            if result.hit && responded {
                successes += 1
            } else if !result.hit {
                failKind = "miss"
            } else if before == after {
                failKind = "swallowed"
            } else {
                failKind = "wrong"
            }
            if attempt == 1 {
                detailParts.append(Self.diff(before, after))
            }
            reset()
            // 123: 复位后等探针稳定（两轮一致）再进下一轮，替代固定
            // 50ms——序移动/面板重开等复位动作的落定时间不一，固定
            // 短等使下一轮 before 探针读到复位中途状态（swallowed
            // 竞态根因）；稳定即走，慢模拟器上界 0.6s。
            var lastProbe = probe()
            _ = settle(timeout: 0.6) {
                let now = probe()
                let stable = now == lastProbe
                lastProbe = now
                return stable
            }
        }
        let passed = successes == 3
        if !passed { renderFailure(id: id) }
        record(id: id, method: method, frame: frame, hit: lastHit, chain: lastChain,
               desc: lastDesc, tapped: true, responded: passed, expectName: expectName,
               detail: (detailParts + [note]).filter { !$0.isEmpty }.joined(separator: " "),
               attempts: 3, successes: successes, failKind: passed ? nil : (failKind ?? "swallowed"),
               generation: generationAtStart, generationStable: generationStable,
               expectedDead: expectedDead)
    }

    /// 单次记录（结构性项/缺失项/时序项的单次判定也走此路，attempts 如实填）。
    func record(id: String, method: String, frame: [Double], hit: Bool, chain: [String],
                desc: String, tapped: Bool, responded: Bool, expectName: String,
                detail: String, attempts: Int = 1, successes: Int = 0,
                failKind: String? = nil, generation: Int = -1,
                generationStable: Bool = true, expectedDead: Bool = false) {
        let small = frame.count == 4 && min(frame[2], frame[3]) < 44
        var item: [String: Any] = [
            "id": id,
            "feature": Self.feature(for: id, surface: surface),
            "method": method,
            "frame": frame,
            "hit": hit,
            "hitChain": chain,
            "hitTarget": desc,
            "tapped": tapped,
            "responded": responded,
            "expect": expectName,
            "detail": detail,
            "attempts": attempts,
            "successes": successes,
            "layoutGeneration": generation,
            "generationStable": generationStable,
            "smallTarget": small,
            "expectedDead": expectedDead,
        ]
        if let failKind { item["failKind"] = failKind }
        items.append(item)
        recordedIds.insert(id)
        // 123: record 路径（设置普查等）此前不渲染失败截图，门禁
        // failPngMissing 恒红；与 triple/recordMissing 同口径补齐。
        if !responded { renderFailure(id: id) }
    }

    func recordMissing(id: String, detail: String) {
        record(id: id, method: "none", frame: [0, 0, 0, 0], hit: false, chain: [],
               desc: "missing", tapped: false, responded: false, expectName: "present",
               detail: detail, attempts: 0, successes: 0, failKind: "missing")
        renderFailure(id: id)
    }

    /// 双路对照：运行时枚举 foundIds 与源码清单 expectedIds 对照，
    /// 清单内缺失报 missing、清单外报 unexpected（防漏防缩水）。
    func finalize(foundIds: [String]) -> [String: Any] {
        let found = Set(foundIds)
        let expected = Set(expectedIds)
        var missing: [String] = []
        for id in expectedIds where !found.contains(id) && !recordedIds.contains(id) {
            missing.append(id)
            recordMissing(id: id, detail: "in source census list but not enumerated at runtime")
        }
        unexpectedIds = foundIds.filter { !expected.isEmpty && !expected.contains($0) }.sorted()
        for id in unexpectedIds where !recordedIds.contains(id) {
            record(id: id, method: "none", frame: [0, 0, 0, 0], hit: false, chain: [],
                   desc: "unexpected", tapped: false, responded: false, expectName: "enumerated",
                   detail: "runtime element not in source census list", attempts: 0,
                   successes: 0, failKind: "unexpected")
        }
        let failed = items.filter { ($0["responded"] as? Bool) != true }.map { $0["id"] as? String ?? "?" }
        return [
            "total": items.count,
            "passed": items.count - failed.count,
            "failedIds": failed,
            "missingIds": missing,
            "unexpectedIds": unexpectedIds,
        ]
    }

    // MARK: - 失败截图

    func renderFailure(id: String) {
        guard let rootView, rootView.bounds.width > 0 else { return }
        let renderer = UIGraphicsImageRenderer(bounds: rootView.bounds)
        let image = renderer.image { _ in
            rootView.drawHierarchy(in: rootView.bounds, afterScreenUpdates: true)
        }
        guard let data = image.pngData(),
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let safe = id.replacingOccurrences(of: "/", with: "_")
        try? data.write(to: docs.appendingPathComponent("census-\(surface)-\(mode)-\(safe).png"))
    }

    static func diff(_ before: [String: String], _ after: [String: String]) -> String {
        let keys = Set(before.keys).union(after.keys).sorted()
        let parts = keys.compactMap { key -> String? in
            let b = before[key] ?? "∅"
            let a = after[key] ?? "∅"
            return b == a ? nil : "\(key):'\(b)'->'\(a)'"
        }
        return parts.isEmpty ? "no-state-delta" : parts.joined(separator: " ")
    }

    /// 普查项 → 功能映射：A 清单 ID（upstream-feature-inventory.md）或
    /// governing B 九项（B1 拼音/B2 离线翻译/B3 剪贴板/B4 收起/B5 双候选空格/
    /// B6 跨设备/B7 折叠形态/B8 键盘调节/B9 回车发送）；计算器=extra（修不好删）；
    /// 按键颜色归 A-THEME（用户定版）。A 清单末尾的 B 归属为其自归并，不采用。
    static func feature(for id: String, surface: String) -> String {
        let s = id.lowercased()
        // B 九项优先。
        if s.contains("hidekeyboard") { return "B4" }
        if s.contains("kb.clip.") || s.contains("clipboard.") || s.contains("sendimage") { return "B3" }
        if s.contains("sendtopc") || s.contains("sendpc") || s.contains("crossdevice") || s.hasPrefix("settings.transfer") { return "B6" }
        if s.contains("kb.cand.translation") || s.contains("dualrow") || s.contains("kbsettings.translate.bilingual") { return "B5" }
        if s.contains("kb.translate") || s.hasPrefix("translate.") { return "B2" }
        if s.contains("kb.t9") || s.contains("folded-form") || s.contains("unfolded-form") || s.contains("fold-threshold") || s.contains("foldform") { return "B7" }
        if s.contains("return-send") { return "B9" }
        if s.contains("calc") { return "extra-calculator" }
        if s.contains("kbsettings.translate.voice") || s.contains("voicetranslate") { return "A-DICT-10" }
        if s.contains("kbsettings.translate.live") { return "A-DICT-09" }
        if s.contains("kbsettings.keycolor") || surface == "keycolor" { return "A-THEME-01" }
        if s.contains("kbsettings.haptics") { return "A-ENG-30" }
        if s.contains("kbsettings.layout.joins") { return "A-PLAT-03" }
        if s.contains("kbsettings.lab") { return "A-EXP" }
        if s.contains("kbsettings.status") { return "A-STRIP-07" }
        if s.contains("kbsettings.") || s.contains("kb.toolbar.") || s.contains("kb.more.") { return "B8" }
        // A 清单映射。
        if s.contains("kb.lang") { return "A-LANG" }
        if s.contains("kb.cand.toggle") || s.contains("kb.cand.panelitem") { return "A-PIN-03" }
        if s.contains("kb.cand") { return "A-PIN-02" }
        if s.contains("kb.strip.slot") || s.contains("kb.strip.suggestion") { return "A-STRIP-01" }
        if s.contains("kb.strip.pastedictation") { return "A-STRIP-06" }
        if s.contains("kb.strip.paste") { return "A-STRIP-04" }
        if s.contains("kb.strip.code") { return "A-STRIP-05" }
        if s.contains("kb.strip.nextkeyboard") { return "A-ENG-28" }
        if s.contains("kb.strip") { return "A-STRIP-08" }
        if s.contains("kb.emoji") || s == "kb.key.emoji" { return "A-EMO-01" }
        if s.contains("kb.voice") || s.contains("kb.hexkey") { return "A-HEX-09" }
        if s.contains("kb.menu") { return "A-HEX-04" }
        if s.contains("kb.bar") { return "A-BAR-01" }
        if s.contains("kb.selection") { return "A-ENG-39" }
        if s.contains("kb.key.shift") { return "A-ENG-04" }
        if s.contains("kb.key.delete") { return "A-ENG-16" }
        if s.contains("kb.key.space") { return "A-PIN-02" }
        if s.contains("kb.key.return") { return "A-ENG-26" }
        if s.contains("kb.key.layer") { return "A-ENG-21" }
        if s.contains("kb.key.custom") { return "A-ENG-32" }
        if s.contains("kb.key.globe") { return "A-ENG-28" }
        if s.contains("kb.key.dismiss") { return "A-ENG-29" }
        if s.contains("kb.key") { return "A-ENG-01" }
        if s.hasPrefix("settings.dictation") { return "A-SETD" }
        if s.hasPrefix("settings.keyboard") { return "A-SETK" }
        if s.hasPrefix("settings.privacy") { return "A-SETP" }
        if s.hasPrefix("settings.experiments") { return "A-EXP" }
        if s.hasPrefix("settings.home") { return "A-APP-08" }
        if s.hasPrefix("settings.") { return "A-APP" }
        if s.hasPrefix("behavior.") { return "A-ENG" }
        if s.hasPrefix("pinyin.") { return "A-PIN" }
        if s.hasPrefix("timing.") { return "A-PIN-02" }
        if s.hasPrefix("home.") { return "A-APP-01" }
        if s.hasPrefix("onboarding.") { return "A-APP-04" }
        return "A-\(surface.uppercased())"
    }

    /// slug 化（设置行标题 → settings.<page>.<slug> 标识段）。
    static func slug(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber { out.append(ch) }
            else if !out.hasSuffix("-") && !out.isEmpty { out.append("-") }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "row" : out
    }
}

/// 140: 合成真实触摸（KIF 路）——SwiftUI 设置行进程内 AX 树恒空
/// （139 实证 AxActionable/AxStatic/UILabel 全 0 而截图完整），
/// accessibilityActivate 与控件事件两路对 SwiftUI Button/Toggle/
/// NavigationLink 均无载体；唯一真实路径是向 window 投递 UITouch
/// 事件，SwiftUI 手势系统与真手指同路响应。仅模拟器普查夹具使用，
/// 私有选择器经 responds 检查、缺失即如实返回 false 不伪造。
@MainActor
enum SyntheticTouch {
    static func tap(at point: CGPoint, in window: UIWindow) -> Bool {
        guard let hit = window.hitTest(point, with: nil) else { return false }
        let touch = UITouch()
        let setWindow = NSSelectorFromString("_setWindow:")
        let setLocation = NSSelectorFromString("_setLocationInWindow:resetPrevious:")
        let setPhase = NSSelectorFromString("_setPhaseAndUpdateTimestamp:")
        let setFirst = NSSelectorFromString("_setIsFirstTouchForView:")
        guard touch.responds(to: setWindow), touch.responds(to: setLocation),
              touch.responds(to: setPhase) else { return false }
        typealias SetObject = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias SetLocation = @convention(c) (AnyObject, Selector, CGPoint, Bool) -> Void
        typealias SetPhase = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(touch.method(for: setWindow), to: SetObject.self)(touch, setWindow, window)
        unsafeBitCast(touch.method(for: setLocation), to: SetLocation.self)(touch, setLocation, point, true)
        if touch.responds(to: setFirst) {
            unsafeBitCast(touch.method(for: setFirst), to: SetObject.self)(touch, setFirst, hit)
        }
        let app = UIApplication.shared
        let touchesEventSel = NSSelectorFromString("_touchesEvent")
        guard app.responds(to: touchesEventSel),
              let event = app.perform(touchesEventSel)?.takeUnretainedValue() as? UIEvent
        else { return false }
        let clearSel = NSSelectorFromString("_clearTouches")
        let addSel = NSSelectorFromString("_addTouch:forDelayedDelivery:")
        guard event.responds(to: clearSel), event.responds(to: addSel) else { return false }
        typealias Clear = @convention(c) (AnyObject, Selector) -> Void
        typealias Add = @convention(c) (AnyObject, Selector, AnyObject, Bool) -> Void
        func send(phase: Int) {
            unsafeBitCast(touch.method(for: setPhase), to: SetPhase.self)(touch, setPhase, phase)
            unsafeBitCast(event.method(for: clearSel), to: Clear.self)(event, clearSel)
            unsafeBitCast(event.method(for: addSel), to: Add.self)(event, addSel, touch, false)
            app.sendEvent(event)
        }
        send(phase: UITouch.Phase.began.rawValue)
        let deadline = Date().addingTimeInterval(0.06)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        send(phase: UITouch.Phase.ended.rawValue)
        return true
    }
}
#endif
