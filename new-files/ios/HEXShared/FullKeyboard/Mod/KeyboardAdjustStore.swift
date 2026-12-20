import Foundation
import UIKit

// hex-mod route2 M9: 键盘调节存储（扩展侧 Library/KeyboardAdjust.json）。
// 高度系数 0.7–1.3（默认 1.0）、触控板光标逐格震动（默认开，旧 05 行为）、
// 表情中文搜索（默认关，R-10）。布局数学经引擎显式重建读取（F5），
// 滑杆取消/抬起均落盘（F6，见 KeyboardAdjustSettingsView）。
final class KeyboardAdjustStore: @unchecked Sendable {
    // nonisolated + lock: read from settings structs and SwiftUI state inits alike.
    private let lock = NSLock()
    static let shared = KeyboardAdjustStore()

    static let scaleRange: ClosedRange<Double> = 0.7...1.3

    private struct File: Codable {
        var heightScale: Double = 1
        var hapticCursor: Bool = true
        var emojiChinese: Bool = false
    }

    private var file = File()
    private var loaded = false

    private var fileURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("KeyboardAdjust.json")
    }

    var heightScale: Double {
        lock.lock(); defer { lock.unlock() }; loadIfNeeded()
        return min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, file.heightScale))
    }

    var hapticCursor: Bool { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.hapticCursor }
    var emojiChinese: Bool { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return file.emojiChinese }

    /// 生效高度系数：模块开关关时恒 1（回上游高度）。
    var effectiveScale: CGFloat {
        ModSwitch.keyboardAdjust ? CGFloat(heightScale) : 1
    }

    func setHeightScale(_ value: Double) {
        lock.lock(); defer { lock.unlock() }; loadIfNeeded()
        file.heightScale = min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, value))
        save()
    }

    func setHapticCursor(_ value: Bool) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.hapticCursor = value; save() }
    func setEmojiChinese(_ value: Bool) { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); file.emojiChinese = value; save() }

    /// 滑杆拖动中的预览系数（瞬态，不落盘）：拖动期间 syncSettings 的
    /// modSyncKeyboardAdjust 必须以预览为准，不得用存储值把预览打回去
    /// （F6 预览在任何同步/布局回合后都须保持，直到抬起/取消提交）。
    private var preview: Double?
    var previewScale: Double? {
        lock.lock(); defer { lock.unlock() }
        return preview
    }
    func setPreviewScale(_ value: Double?) {
        lock.lock(); defer { lock.unlock() }
        preview = value.map { min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, $0)) }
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

// MARK: - 高度缩放（新文件扩展，原版布局数学零改动）

extension KeyboardMetrics {
    /// 键高、行距、数字行与底行裁剪等比缩放；候选条与侧边距不变。
    /// scale == 1 时逐位返回 self（上游几何不变）。
    func modScaled(by scale: CGFloat) -> KeyboardMetrics {
        guard abs(scale - 1) > 0.001 else { return self }
        var scaled = KeyboardMetrics(
            side: side, gap: gap, rowGap: rowGap * scale, keyHeight: keyHeight * scale,
            stripTop: stripTop, stripHeight: stripHeight, stripBottom: stripBottom,
            keysTop: keysTop, keysBottom: keysBottom, cornerRadius: cornerRadius,
            bottomRowTrim: bottomRowTrim * scale, bottomRowReturnColumn: bottomRowReturnColumn,
            bottomRowLeadColumn: bottomRowLeadColumn,
            modifierLetterRatio: modifierLetterRatio, pad: pad, accentCellWidth: accentCellWidth,
            numberRowHeight: numberRowHeight * scale
        )
        scaled.appleBar = appleBar
        return scaled
    }
}

// MARK: - 键盘接线（FullKeyboardView 扩展）

extension FullKeyboardView {
    /// syncSettings 钩子：高度系数显式重建（F5：先取消触摸再重建，
    /// 无一帧混排）+ 光标震动回调按开关接线。
    func modSyncKeyboardAdjust() {
        let store = KeyboardAdjustStore.shared
        // 预览优先：拖动中同步回合不得以存储值覆盖预览（F6）。
        let scale = ModSwitch.keyboardAdjust
            ? (store.previewScale.map { CGFloat($0) } ?? store.effectiveScale)
            : 1
        if engine.modHeightScale != scale {
            plane.cancelAllTouches()
            engine.modHeightScale = scale
            onPreferredHeightChange?()
            setNeedsLayout()
            // 同步落定本视图布局：引擎布局与平面几何同一回合对齐，
            // 不留「新布局 + 旧平面帧」的混排窗口（F5）。
            layoutIfNeeded()
        }
        if ModSwitch.keyboardAdjust, store.hapticCursor {
            engine.onCursorStep = { [weak self] in self?.modCursorStepFeedback() }
        } else {
            engine.onCursorStep = nil
        }
    }

    /// 触控板光标每移动一格一次中等强度震动（旧 05 行为，开关守卫）。
    func modCursorStepFeedback() {
        guard allowsHaptics() else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred(intensity: 1)
    }

    /// 设置面板滑杆实时预览：拖动中只重建不落盘，落盘由设置视图在
    /// touchUpInside/touchUpOutside/touchCancel 时统一提交（F6）。
    func modPreviewHeightScale(_ scale: CGFloat) {
        guard ModSwitch.keyboardAdjust else { return }
        let clamped = min(CGFloat(KeyboardAdjustStore.scaleRange.upperBound),
                          max(CGFloat(KeyboardAdjustStore.scaleRange.lowerBound), scale))
        KeyboardAdjustStore.shared.setPreviewScale(Double(clamped))
        guard engine.modHeightScale != clamped else { return }
        plane.cancelAllTouches()
        engine.modHeightScale = clamped
        onPreferredHeightChange?()
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// 设置面板提交：清预览、落盘后以存储值为准重建（取消拖动亦走此路，F6）。
    func modCommitHeightScale(_ scale: Double) {
        KeyboardAdjustStore.shared.setPreviewScale(nil)
        KeyboardAdjustStore.shared.setHeightScale(scale)
        modSyncKeyboardAdjust()
    }
}
