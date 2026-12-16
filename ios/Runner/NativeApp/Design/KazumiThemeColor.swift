//
//  KazumiThemeColor.swift
//  Kazumi
//
//  原版可更换的配色方案（lib/bean/settings/color_type.dart）。
//
//  每套方案的颜色分两组，都取自原版 Flutter：
//
//  1. 强调色 —— `ColorScheme.fromSeed(seedColor:)` 得到的 primary：`lightPrimary`
//     是浅色外观那颗（原版 T40，深的）、`darkPrimary` 是深色外观那颗（原版 T80，
//     浅的），跟名字一致，取用时按外观直接取，没有第二层转换。
//     **强调色是固定色**：不带明暗参数的取色入口已经删掉（任务 3f66494f，LP 1112
//     「动态取色不要恢复，还是固定色」），明暗由调用点显式传进来。
//     （2026-10-23 曾经把两张表的 light/dark 对调过一版，LP 1112 说「是我搞错了，
//     这个颜色改回吧」，已全部退回，`tool/palette_probe` 的期望值也是原值。）
//  2. 配色卡片的三色 —— 原版 `lib/bean/card/palette_card.dart` 直接用
//     `Hct.from(hue, ...)` 从种子色的色相算出来的 primary / tertiary /
//     primaryContainer，外加一枚勾选圆的底色。这三色与 ColorScheme 无关，
//     原版就是这个算法，这里照搬。
//
//  表里的每个数值都由 `tool/palette_probe` 用 Flutter 自己的
//  `ColorScheme.fromSeed` 与 `material_color_utilities` 现算现比；升级
//  Flutter 或调整配色方案后跑一次那个校验，就能确认这张表没有走样。
//

import Foundation
import SwiftUI
import Synchronization
import UIKit

/// 一套配色：种子色 + 强调色（浅 / 深）+ 配色卡片的三色。
struct KazumiThemeColor: Identifiable, Hashable, Sendable {
    /// 持久化用的标识（不落 UIColor，保证 Codable / 备份可读）。
    let id: String
    /// 设置页显示的名字，与原版 `colorThemeTypes` 的 label 一致。
    let title: String
    /// 原版 `colorThemeTypes` 里的种子色。
    let seed: UInt32
    /// 浅色外观下的强调色（原版 `fromSeed` 的 T40，深的那颗）。
    let lightPrimary: UInt32
    /// 深色外观下的强调色（原版 `fromSeed` 的 T80，浅的那颗）。
    let darkPrimary: UInt32
    /// 配色卡片上半块的色调（HCT：种子色相、彩度 20、明度 90）。
    let cardPrimary: UInt32
    /// 配色卡片左下块的色调（HCT：色相 +50、彩度 20、明度 85）。
    let cardTertiary: UInt32
    /// 配色卡片右下块的色调（HCT：种子色相、彩度 30、明度 50）。
    let cardPrimaryContainer: UInt32
    /// 选中时中间那枚勾选圆的底色（HCT：种子色相、彩度 30、明度 40）。
    let cardCheckbox: UInt32

    /// 默认项：原版 `Colors.green`，label 为「默认」。
    static let standard = KazumiThemeColor(
        id: "default",
        title: String(localized: "默认"),
        seed: 0xFF4CAF50,
        lightPrimary: 0xFF3B6939,
        darkPrimary: 0xFFA1D39A,
        cardPrimary: 0xFFD1E9C9,
        cardTertiary: 0xFFB6DCDA,
        cardPrimaryContainer: 0xFF5B8057,
        cardCheckbox: 0xFF436740
    )

    /// 与 lib/bean/settings/color_type.dart 的 `colorThemeTypes` 顺序、标签、色值一致。
    static let all: [KazumiThemeColor] = [
        .standard,
        KazumiThemeColor(
            id: "teal",
            title: String(localized: "青色"),
            seed: 0xFF009688,
            lightPrimary: 0xFF006A60,
            darkPrimary: 0xFF82D5C8,
            cardPrimary: 0xFFC5EAE3,
            cardTertiary: 0xFFBDD8EB,
            cardPrimaryContainer: 0xFF428278,
            cardCheckbox: 0xFF276860
        ),
        KazumiThemeColor(
            id: "blue",
            title: String(localized: "蓝色"),
            seed: 0xFF2196F3,
            lightPrimary: 0xFF36618E,
            darkPrimary: 0xFFA0CAFD,
            cardPrimary: 0xFFD2E4FE,
            cardTertiary: 0xFFDDCFEF,
            cardPrimaryContainer: 0xFF5A799F,
            cardCheckbox: 0xFF416084
        ),
        KazumiThemeColor(
            id: "indigo",
            title: String(localized: "靛蓝色"),
            seed: 0xFF3F51B5,
            lightPrimary: 0xFF515B92,
            darkPrimary: 0xFFBAC3FF,
            cardPrimary: 0xFFDEE0FF,
            cardTertiary: 0xFFEACBE7,
            cardPrimaryContainer: 0xFF6D74A2,
            cardCheckbox: 0xFF555C88
        ),
        KazumiThemeColor(
            id: "violet",
            title: String(localized: "紫罗兰色"),
            seed: 0xFF6750A4,
            lightPrimary: 0xFF65558F,
            darkPrimary: 0xFFCFBDFE,
            cardPrimary: 0xFFE9DDFF,
            cardTertiary: 0xFFF4C9DC,
            cardPrimaryContainer: 0xFF7D709F,
            cardCheckbox: 0xFF645785
        ),
        KazumiThemeColor(
            id: "pink",
            title: String(localized: "粉红色"),
            seed: 0xFFE91E63,
            lightPrimary: 0xFF8E4957,
            darkPrimary: 0xFFFFB2BE,
            cardPrimary: 0xFFFFD9DE,
            cardTertiary: 0xFFF8CCAA,
            cardPrimaryContainer: 0xFFA36670,
            cardCheckbox: 0xFF874E58
        ),
        KazumiThemeColor(
            id: "yellow",
            title: String(localized: "黄色"),
            seed: 0xFFFFEB3B,
            lightPrimary: 0xFF685F12,
            darkPrimary: 0xFFD4C871,
            cardPrimary: 0xFFECE4B3,
            cardTertiary: 0xFFBFDCC1,
            cardPrimaryContainer: 0xFF80783A,
            cardCheckbox: 0xFF675F23
        ),
        KazumiThemeColor(
            id: "orange",
            title: String(localized: "橙色"),
            seed: 0xFFFF9800,
            lightPrimary: 0xFF855318,
            darkPrimary: 0xFFFDB975,
            cardPrimary: 0xFFFFDCBE,
            cardTertiary: 0xFFD6D7AA,
            cardPrimaryContainer: 0xFF9C6D3C,
            cardCheckbox: 0xFF805527
        ),
        KazumiThemeColor(
            id: "deepOrange",
            title: String(localized: "深橙色"),
            seed: 0xFFFF5722,
            lightPrimary: 0xFF8F4C38,
            darkPrimary: 0xFFFFB5A0,
            cardPrimary: 0xFFFFDBD1,
            cardTertiary: 0xFFEBD1A3,
            cardPrimaryContainer: 0xFFA56755,
            cardCheckbox: 0xFF894F3E
        ),
        // iOS 原生配色：强调色直接用 UIColor system 颜色的浅/深变体
        // （lightPrimary = 浅色外观值，darkPrimary = 深色外观值）；
        // 卡片三色按种子色相推算，算法与上面各套一致。
        KazumiThemeColor(
            id: "iosBlue",
            title: String(localized: "系统蓝"),
            seed: 0xFF007AFF,
            lightPrimary: 0xFF007AFF,
            darkPrimary: 0xFF0A84FF,
            cardPrimary: 0xFFDAE5F1,
            cardTertiary: 0xFFD4C8EA,
            cardPrimaryContainer: 0xFF397CC6,
            cardCheckbox: 0xFF2463A8
        ),
        KazumiThemeColor(
            id: "iosGreen",
            title: String(localized: "系统绿"),
            seed: 0xFF34C759,
            lightPrimary: 0xFF34C759,
            darkPrimary: 0xFF30D158,
            cardPrimary: 0xFFDAF1E0,
            cardTertiary: 0xFFC8E7EA,
            cardPrimaryContainer: 0xFF39C65D,
            cardCheckbox: 0xFF24A845
        ),
        KazumiThemeColor(
            id: "iosIndigo",
            title: String(localized: "系统靛蓝"),
            seed: 0xFF5856D6,
            lightPrimary: 0xFF5856D6,
            darkPrimary: 0xFF5E5CE6,
            cardPrimary: 0xFFDADAF1,
            cardTertiary: 0xFFE5C8EA,
            cardPrimaryContainer: 0xFF3C39C6,
            cardCheckbox: 0xFF2624A8
        ),
        KazumiThemeColor(
            id: "iosOrange",
            title: String(localized: "系统橙"),
            seed: 0xFFFF9500,
            lightPrimary: 0xFFFF9500,
            darkPrimary: 0xFFFF9F0A,
            cardPrimary: 0xFFF1E7DA,
            cardTertiary: 0xFFDCEAC8,
            cardPrimaryContainer: 0xFFC68B39,
            cardCheckbox: 0xFFA87124
        ),
        KazumiThemeColor(
            id: "iosPink",
            title: String(localized: "系统粉"),
            seed: 0xFFFF2D55,
            lightPrimary: 0xFFFF2D55,
            darkPrimary: 0xFFFF375F,
            cardPrimary: 0xFFF1DADE,
            cardTertiary: 0xFFEADEC8,
            cardPrimaryContainer: 0xFFC63954,
            cardCheckbox: 0xFFA8243D
        ),
        KazumiThemeColor(
            id: "iosPurple",
            title: String(localized: "系统紫"),
            seed: 0xFFAF52DE,
            lightPrimary: 0xFFAF52DE,
            darkPrimary: 0xFFBF5AF2,
            cardPrimary: 0xFFE9DAF1,
            cardTertiary: 0xFFEAC8D9,
            cardPrimaryContainer: 0xFF9739C6,
            cardCheckbox: 0xFF7C24A8
        ),
        KazumiThemeColor(
            id: "iosRed",
            title: String(localized: "系统红"),
            seed: 0xFFFF3B30,
            lightPrimary: 0xFFFF3B30,
            darkPrimary: 0xFFFF453A,
            cardPrimary: 0xFFF1DBDA,
            cardTertiary: 0xFFEAE6C8,
            cardPrimaryContainer: 0xFFC64139,
            cardCheckbox: 0xFFA82B24
        ),
        KazumiThemeColor(
            id: "iosTeal",
            title: String(localized: "系统青"),
            seed: 0xFF30B0C7,
            lightPrimary: 0xFF30B0C7,
            darkPrimary: 0xFF40C8E0,
            cardPrimary: 0xFFDAEDF1,
            cardTertiary: 0xFFC8C8EA,
            cardPrimaryContainer: 0xFF39B0C6,
            cardCheckbox: 0xFF2494A8
        ),
        KazumiThemeColor(
            id: "iosCyan",
            title: String(localized: "系统天蓝"),
            seed: 0xFF32ADE6,
            lightPrimary: 0xFF32ADE6,
            darkPrimary: 0xFF64D2FF,
            cardPrimary: 0xFFDAEAF1,
            cardTertiary: 0xFFCDC8EA,
            cardPrimaryContainer: 0xFF3999C6,
            cardCheckbox: 0xFF247EA8
        ),
        KazumiThemeColor(
            id: "iosMint",
            title: String(localized: "系统薄荷"),
            seed: 0xFF00C7BE,
            lightPrimary: 0xFF00C7BE,
            darkPrimary: 0xFF63E6BE,
            cardPrimary: 0xFFDAF1F0,
            cardTertiary: 0xFFC8CFEA,
            cardPrimaryContainer: 0xFF39C6BF,
            cardCheckbox: 0xFF24A8A2
        ),
        KazumiThemeColor(
            id: "iosYellow",
            title: String(localized: "系统黄"),
            seed: 0xFFFFCC00,
            lightPrimary: 0xFFFFCC00,
            darkPrimary: 0xFFFFD60A,
            cardPrimary: 0xFFF1ECDA,
            cardTertiary: 0xFFD4EAC8,
            cardPrimaryContainer: 0xFFC6AA39,
            cardCheckbox: 0xFFA88E24
        ),
    ]

    // MARK: - 强调色前景色

    /// 按实例查 onPrimary。
    func onPrimary(dark: Bool) -> UInt32 {
        let tones = Self.onPrimaryTones[id] ?? Self.onPrimaryTones[KazumiThemeColor.standard.id]
        guard let tones else { return dark ? 0xFF000000 : 0xFFFFFFFF }
        return dark ? tones.dark : tones.light
    }

    private static let onPrimaryTones: [String: (light: UInt32, dark: UInt32)] = [
        "default": (light: 0xFFFFFFFF, dark: 0xFF0A390F),
        "teal": (light: 0xFFFFFFFF, dark: 0xFF003731),
        "blue": (light: 0xFFFFFFFF, dark: 0xFF003258),
        "indigo": (light: 0xFFFFFFFF, dark: 0xFF222C61),
        "violet": (light: 0xFFFFFFFF, dark: 0xFF36275D),
        "pink": (light: 0xFFFFFFFF, dark: 0xFF561D2A),
        "yellow": (light: 0xFFFFFFFF, dark: 0xFF363100),
        "orange": (light: 0xFFFFFFFF, dark: 0xFF4A2800),
        "deepOrange": (light: 0xFFFFFFFF, dark: 0xFF561F0F),
        "iosBlue": (light: 0xFFFFFFFF, dark: 0xFFFFFFFF),
        "iosGreen": (light: 0xFF000000, dark: 0xFF000000),
        "iosIndigo": (light: 0xFFFFFFFF, dark: 0xFFFFFFFF),
        "iosOrange": (light: 0xFF000000, dark: 0xFF000000),
        "iosPink": (light: 0xFFFFFFFF, dark: 0xFFFFFFFF),
        "iosPurple": (light: 0xFFFFFFFF, dark: 0xFFFFFFFF),
        "iosRed": (light: 0xFFFFFFFF, dark: 0xFFFFFFFF),
        "iosTeal": (light: 0xFF000000, dark: 0xFF000000),
        "iosCyan": (light: 0xFF000000, dark: 0xFF000000),
        "iosMint": (light: 0xFF000000, dark: 0xFF000000),
        "iosYellow": (light: 0xFF000000, dark: 0xFF000000),
    ]

    // MARK: - ARGB 工具

    /// 0xAARRGGBB -> SwiftUI Color。
    /// 供需要非动态色（例如配色卡片里的三块色）的调用点使用，避免每次手写 UIColor 包装。
    static func swiftUIColor(_ argb: UInt32) -> Color {
        Color(uiColor: color(argb))
    }

    /// 按持久化标识查找；未知标识回落到默认绿色。
    ///
    /// 旧版（Flutter）备份里存的是 ARGB 十六进制（见 app_theme.dart 的
    /// _storedThemeColor：'default' 或 'ff4caf50' 这样的字符串），
    /// 这里按种子色匹配回对应的配色方案。
    static func named(_ id: String) -> KazumiThemeColor {
        if let match = all.first(where: { $0.id == id }) {
            return match
        }
        if let argb = parseARGB(id), let match = all.first(where: { $0.seed == argb }) {
            return match
        }
        return Self.standard
    }

    /// 解析 "0xff4caf50" / "ff4caf50" / "#4caf50" 形式的颜色字符串。
    /// 六位按不透明处理，补上 alpha；解析不出来返回 nil。
    private static func parseARGB(_ text: String) -> UInt32? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("#") { value.removeFirst() }
        if value.hasPrefix("0x") { value.removeFirst(2) }
        guard value.count == 6 || value.count == 8 else { return nil }
        guard let parsed = UInt32(value, radix: 16) else { return nil }
        return value.count == 6 ? 0xFF00_0000 | parsed : parsed
    }

    /// 当前选中的配色。由 `SettingsStore` 在读写设置时同步，
    /// `KazumiPalette.accent(for:)` 据此取色；只允许在主线程访问。
    @MainActor
    static var current: KazumiThemeColor = .standard

    /// 深色模式是否使用纯黑（对应原版 `SettingsKeys.oledEnhance`）。
    /// `KazumiPalette` 的背景色在 `View` 体系之外也可能被求值，因此不做 actor 隔离
    /// （改成 @MainActor 会让 `KazumiPalette.background` 等非隔离入口编不过）；
    /// 用 `Mutex` 守着（NSLock 守不住 Swift 6 的 MutableGlobalVariable 检查），
    /// 写入仍只允许主线程（设置页与启动装配都在主线程）。
    private static let oledEnhanceStorage = Mutex(false)
    static var oledEnhance: Bool {
        get { oledEnhanceStorage.withLock { $0 } }
        set { oledEnhanceStorage.withLock { $0 = newValue } }
    }

    /// 0xAARRGGBB -> UIColor。
    static func color(_ argb: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}
