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

/// 双栏右栏轻量页面栈里的一个条目。
enum SettingsDetailEntry: Hashable {
    case route(AppRoute)
    case page(SettingsDetailPage)
}

/// 宽屏双栏设置页里右栏自己的二级跳转入口。
/// 注入后，设置详情页把二级页推进右栏的轻量页面栈（纯 SwiftUI 数组，不再嵌套 `NavigationStack`），
/// 不会盖住双栏；未注入时（窄屏单栏、播放器内设置等）继续走外层 `router.push` 或原有的 `NavigationLink`。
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

/// 双栏右栏里的页面不需要再向外层导航栏上报标题和显示模式（外层是「设置」自己的导航栏），
/// 标题统一由右栏头部栏显示；未注入右栏页面栈时（窄屏单栏、播放器内）保持原有导航标题。
private struct SettingsDetailNavigationTitleModifier: ViewModifier {
    let title: LocalizedStringKey
    let displayMode: NavigationBarItem.TitleDisplayMode

    @Environment(\.settingsDetailPush) private var settingsDetailPush

    @ViewBuilder
    func body(content: Content) -> some View {
        if settingsDetailPush == nil {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(displayMode)
        } else {
            content
        }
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

/// 双栏右栏里，贴着中间分隔线的列表卡片补上和外侧一致的 16pt 内边距；
/// 窄屏单栏与播放器内面板未注入 `settingsDetailPush`，保持系统默认边距不变。
private struct SettingsDetailSplitMarginModifier: ViewModifier {
    @Environment(\.settingsDetailPush) private var settingsDetailPush

    @ViewBuilder
    func body(content: Content) -> some View {
        if settingsDetailPush == nil {
            content
        } else {
            content.contentMargins(.horizontal, 16, for: .scrollContent)
        }
    }
}

extension View {
    func settingsDetailSplitMargin() -> some View {
        modifier(SettingsDetailSplitMarginModifier())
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
