import SwiftUI

/// 双栏设置页右栏里，没有对应 `AppRoute` 的二级设置页。
enum SettingsDetailPage: Hashable {
    case bangumiSync
    case webDAV
    case deepLinks
    case thirdPartyLicenses
    case licenseText(LicenseDocument)
    case rulesRepository
}

/// 双栏右栏独立导航栈里的一个条目。
/// 右栏 `NavigationStack` 只注册 `SettingsDetailEntry.self` 这一种目的地，
/// 绝不注册 `AppRoute.self`（外层「我的」导航栈已经注册了它，重复注册会导致一进双栏就退出设置页）。
enum SettingsDetailEntry: Hashable {
    case route(AppRoute)
    case page(SettingsDetailPage)
}

/// 宽屏双栏设置页里右栏自己的二级跳转入口。
/// 注入后，设置详情页把二级页推进右栏独立的 `NavigationStack`，不会盖住双栏；
/// 未注入时（窄屏单栏、播放器内设置等）继续走外层 `router.push` 或原有的 `NavigationLink`。
struct SettingsDetailPush {
    let pushEntry: @MainActor (SettingsDetailEntry) -> Void
    var pop: @MainActor () -> Void = {}

    @MainActor
    func push(_ route: AppRoute) {
        pushEntry(.route(route))
    }

    @MainActor
    func push(_ page: SettingsDetailPage) {
        pushEntry(.page(page))
    }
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

/// 双栏右栏的页面都由右栏自己的原生 `NavigationStack` 承接标题：
/// 压入的二级页恢复原生 `.navigationTitle` / `.navigationBarTitleDisplayMode(.inline)`（原生返回按钮、
/// 原生工具栏与搜索框）；根页由左侧选中项表达当前分类，同样用紧凑的 inline 标题，避免与外层「设置」大标题叠成双大标题。
/// 未注入右栏时（窄屏单栏、播放器内）保持原有导航标题与显示模式不变。
private struct SettingsDetailNavigationTitleModifier: ViewModifier {
    let title: LocalizedStringKey
    let displayMode: NavigationBarItem.TitleDisplayMode

    @Environment(\.settingsDetailPush) private var settingsDetailPush

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(settingsDetailPush == nil ? displayMode : .inline)
    }
}

extension View {
    func settingsDetailNavigationTitle(
        _ title: LocalizedStringKey,
        _ displayMode: NavigationBarItem.TitleDisplayMode = .large
    ) -> some View {
        modifier(SettingsDetailNavigationTitleModifier(title: title, displayMode: displayMode))
    }
}

/// 双栏右栏的二级页面视图（没有 `AppRoute` 的那几个）。
struct SettingsDetailPageView: View {
    let page: SettingsDetailPage

    var body: some View {
        switch page {
        case .bangumiSync:
            BangumiSyncScreen()
        case .webDAV:
            WebDAVScreen()
        case .deepLinks:
            DeepLinksScreen()
        case .thirdPartyLicenses:
            ThirdPartyLicensesScreen()
        case .licenseText(let document):
            LicenseTextScreen(document: document)
        case .rulesRepository:
            RulesRepositoryScreen()
        }
    }
}
