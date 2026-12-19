import Foundation

// hex-mod route2 M-T: 扩展主题色表（深棕/墨青，采矿旧 27）。
// 纪律（keycolor-original-diff.md）：原版是整面板主题，无「按键颜色」
// 概念；扩展主题走原版整面板路径——纯黑底与原版深色一致，只换按键
// 色系与回车动作色，层级关系对齐原版主题。勃艮第红为旧 mod 自创、
// 原版无此色，不引入。
// 本文件是 111 中「扩展主题可选 hunk」的另一半：删 KeyboardTheme 的
// cocoa/inkTeal case 与本文件，主题绘制路径触碰即回到 0 行（见审计）。
nonisolated enum ModThemes {
    /// 深棕：纯黑面板，深棕按键，琥珀回车。
    static let cocoa = KeyboardThemeColors(
        isDark: true,
        background: 0x000000,
        keyFill: 0x2D1509,
        keyPressedFill: 0x472613,
        keyHeldFill: 0x53301B,
        functionHeldFill: 0x5D3620,
        spaceHeldFill: 0x3A1D0D,
        keyShadow: nil,
        popupFill: 0x2A1A10,
        bubbleFill: 0x3E2010,
        accentSelectFill: 0x6B4129,
        actionFill: 0xB45309,
        actionPressedFill: 0x92400E
    )

    /// 墨青：纯黑面板，墨青按键，青色回车。
    static let inkTeal = KeyboardThemeColors(
        isDark: true,
        background: 0x000000,
        keyFill: 0x384A4A,
        keyPressedFill: 0x465C5C,
        keyHeldFill: 0x506666,
        functionHeldFill: 0x5A7070,
        spaceHeldFill: 0x425656,
        keyShadow: nil,
        popupFill: 0x2E3B3B,
        bubbleFill: 0x425656,
        accentSelectFill: 0x67807F,
        actionFill: 0x1F766E,
        actionPressedFill: 0x185E57
    )
}
