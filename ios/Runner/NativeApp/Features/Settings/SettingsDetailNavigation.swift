import SwiftUI

/// 宽屏双栏设置页里右栏自己的二级跳转入口。
/// 注入后，设置详情页把二级页推进右栏的 `NavigationStack`，不会盖住双栏；
/// 未注入时（窄屏单栏、播放器内设置等）继续走外层 `router.push`。
struct SettingsDetailPush {
    let push: @MainActor (AppRoute) -> Void
}

private struct SettingsDetailPushKey: EnvironmentKey {
    static var defaultValue: SettingsDetailPush? { nil }
}

extension EnvironmentValues {
    var settingsDetailPush: SettingsDetailPush? {
        get { self[SettingsDetailPushKey.self] }
        set { self[SettingsDetailPushKey.self] = newValue }
    }
}
