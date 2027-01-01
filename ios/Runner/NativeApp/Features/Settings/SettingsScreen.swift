import SwiftUI

struct SettingsCategory: Identifiable, Hashable {
    enum Destination: Hashable {
        case player
        case danmaku
        case pluginList
        case pluginShop
        case download
        case notification
        case theme
        case syncBackup
        case network
        case update
        case logs
        case storage
        case about
    }

    let id: String
    let label: String
    let description: String
    let symbol: String
    /// 非 SF Symbols 的定制图标（目前只有「弹幕设置」）；有值时磁贴优先用它，忽略 `symbol`。
    var glyph: DanmakuGlyph? = nil
    let destination: Destination
}

extension SettingsCategory.Destination {
    /// 复用到 `AppRouteView` 的同一个路由，窄屏 push 与宽屏右栏根视图共用一套详情页。
    var route: AppRoute {
        switch self {
        case .player: .playerSettings
        case .danmaku: .danmakuSettings
        case .pluginList: .pluginList
        case .pluginShop: .pluginShop
        case .download: .downloadSettings
        case .notification: .notificationSettings
        case .theme: .themeSettings
        case .syncBackup: .syncBackup
        case .network: .networkSettings
        case .update: .updateSettings
        case .logs: .logs
        case .storage: .storage
        case .about: .about
        }
    }

    /// 右栏头部栏显示的页面标题，与各页面原有的导航标题一致。
    var title: String {
        switch self {
        case .player: String(localized: "播放设置")
        case .danmaku: String(localized: "弹幕设置")
        case .pluginList: String(localized: "规则管理")
        case .pluginShop: String(localized: "规则仓库")
        case .download: String(localized: "下载设置")
        case .notification: String(localized: "通知设置")
        case .theme: String(localized: "外观与界面")
        case .syncBackup: String(localized: "同步设置")
        case .network: String(localized: "网络设置")
        case .update: String(localized: "更新设置")
        case .logs: String(localized: "运行日志")
        case .storage: String(localized: "存储与日志")
        case .about: String(localized: "关于")
        }
    }
}

struct SettingsGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let categories: [SettingsCategory]
}

extension SettingsGroup {
    static let all: [SettingsGroup] = [
        SettingsGroup(
            id: "playback",
            title: String(localized: "播放"),
            categories: [
                SettingsCategory(
                    id: "player",
                    label: String(localized: "播放设置"),
                    description: String(localized: "解码、渲染与播放行为"),
                    symbol: "play.rectangle.on.rectangle",
                    destination: .player
                ),
                SettingsCategory(
                    id: "danmaku",
                    label: String(localized: "弹幕设置"),
                    description: String(localized: "弹幕来源与显示效果"),
                    symbol: "",
                    glyph: .settings,
                    destination: .danmaku
                ),
            ]
        ),
        SettingsGroup(
            id: "resource",
            title: String(localized: "资源"),
            categories: [
                SettingsCategory(
                    id: "plugin",
                    label: String(localized: "规则管理"),
                    description: String(localized: "番剧资源规则"),
                    symbol: "puzzlepiece.extension",
                    destination: .pluginList
                ),
                SettingsCategory(
                    id: "download",
                    label: String(localized: "下载设置"),
                    description: String(localized: "离线下载"),
                    symbol: "arrow.down.circle",
                    destination: .download
                ),
            ]
        ),
        SettingsGroup(
            id: "application",
            title: String(localized: "应用"),
            categories: [
                SettingsCategory(
                    id: "notification",
                    label: String(localized: "通知设置"),
                    description: String(localized: "追番更新提醒"),
                    symbol: "bell",
                    destination: .notification
                ),
                SettingsCategory(
                    id: "theme",
                    label: String(localized: "外观与界面"),
                    description: String(localized: "主题、显示效果与启动页"),
                    symbol: "paintpalette",
                    destination: .theme
                ),
                SettingsCategory(
                    id: "syncBackup",
                    label: String(localized: "同步设置"),
                    description: String(localized: "追番同步与多设备同步"),
                    symbol: "icloud",
                    destination: .syncBackup
                ),
                SettingsCategory(
                    id: "network",
                    label: String(localized: "网络设置"),
                    description: String(localized: "访问加速"),
                    symbol: "globe",
                    destination: .network
                ),
            ]
        ),
        SettingsGroup(
            id: "other",
            title: String(localized: "其他"),
            categories: [
                SettingsCategory(
                    id: "update",
                    label: String(localized: "更新设置"),
                    description: String(localized: "应用与规则更新"),
                    symbol: "arrow.down.app",
                    destination: .update
                ),
                SettingsCategory(
                    id: "storage",
                    label: String(localized: "存储与日志"),
                    description: String(localized: "图片缓存与错误日志"),
                    symbol: "externaldrive",
                    destination: .storage
                ),
                SettingsCategory(
                    id: "about",
                    label: String(localized: "关于"),
                    description: String(localized: "版本与开源信息"),
                    symbol: "info.circle",
                    destination: .about
                ),
            ]
        ),
    ]
}

struct SettingsScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @Environment(PluginsController.self) private var plugins

    @State private var containerSize: CGSize = .zero
    @State private var selectedDestination: SettingsCategory.Destination = .player
    @State private var detailStack: [SettingsDetailEntry] = []

    /// 双栏模式自绘顶栏的高度，左右两栏一致、底边对齐。
    private static let splitTopBarHeight: CGFloat = 44

    /// 宽且高（iPad、Mac Catalyst、宽分屏）：左栏 300pt。
    private var isWideTier: Bool {
        containerSize.width >= 700 && containerSize.height >= 600
    }

    /// 宽但矮（iPhone 横屏）：左栏收窄到 260pt，顶部标题用 inline。
    private var isShortTier: Bool {
        containerSize.width >= 700 && containerSize.height < 600
    }

    /// 宽屏双栏（含 iPhone 横屏）；窄屏保持原有单栏列表。
    private var usesSplitLayout: Bool {
        isWideTier || isShortTier
    }

    private var sidebarWidth: CGFloat {
        isShortTier ? 260 : 300
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                splitLayout
                    .background {
                        // 双栏自绘顶栏取代系统导航栏，隐藏导航栏后默认会关掉右滑返回；
                        // 复用播放页同款手势接管，保证右滑返回「我的」仍可用。
                        KazumiSwipeBackEnabler()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .ignoresSafeArea()
                    }
            } else {
                compactList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KazumiPalette.groupedBackground(for: colorScheme).ignoresSafeArea())
        .onChange(of: usesSplitLayout) { _, isSplit in
            if !isSplit { detailStack = [] }
        }
        .background {
            // 这里量的是忽略安全区后的整个容器尺寸，阈值判断不受刘海/灵动岛影响；
            // 两栏本身仍在安全区内排版，只有背景铺到屏幕边缘。
            GeometryReader { proxy in
                Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        guard size.width > 0 else { return }
                        containerSize = size
                    }
            }
            .ignoresSafeArea()
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(isShortTier ? .inline : .large)
        // 宽屏双栏用两栏各自的紧凑顶栏取代系统导航栏，省出一整条顶部高度；
        // 窄屏单栏保持系统导航栏与大标题不变。
        .toolbar(usesSplitLayout ? .hidden : .automatic, for: .navigationBar)
        // 双栏（含 iPhone 横屏）收起底部悬浮 Tab Bar，避免盖住页面底部内容；
        // 窄屏单栏保持原样。
        .toolbar(usesSplitLayout ? .hidden : .automatic, for: .tabBar)
    }

    // MARK: - 窄屏单栏（保持原样）

    private var compactList: some View {
        List {
            ForEach(SettingsGroup.all) { group in
                Section {
                    ForEach(group.categories) { category in
                        categoryRow(category)
                            .listRowBackground(KazumiPalette.groupedRow(for: colorScheme))
                    }
                } header: {
                    Text(group.title)
                }
            }
            debugSection
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 宽屏双栏

    private var splitLayout: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                sidebarHeader
                sidebarList
            }
            .frame(width: sidebarWidth)
            Divider()
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 左栏顶栏：圆形返回按钮 + 「设置」标题，与右栏顶栏等高。
    private var sidebarHeader: some View {
        HStack(spacing: 4) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .kazumiGlassCapsule(interactive: true)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Text("设置")
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.splitTopBarHeight)
    }

    private var sidebarList: some View {
        List {
            ForEach(SettingsGroup.all) { group in
                Section {
                    ForEach(group.categories) { category in
                        sidebarRow(category)
                    }
                } header: {
                    Text(group.title)
                }
            }
            debugSection
        }
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .top)
        // 双栏时左栏圆角卡片和中间分隔线之间留出与外侧对称的呼吸间距。
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }

    /// 右栏：纯 SwiftUI 轻量页面栈 + 自己的头部栏，不再嵌套 `NavigationStack`。
    private var detailPane: some View {
        VStack(spacing: 0) {
            detailHeader
            Divider()
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.settingsDetailPush, SettingsDetailPush(
            pushEntry: { entry in detailStack.append(entry) },
            pop: {
                if !detailStack.isEmpty { detailStack.removeLast() }
            }
        ))
    }

    private var detailHeader: some View {
        HStack(spacing: 8) {
            if !detailStack.isEmpty {
                Button {
                    detailStack.removeLast()
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                        Text("返回")
                            .font(.body)
                    }
                    .foregroundStyle(KazumiPalette.accent(for: colorScheme))
                    .padding(.vertical, 6)
                    .padding(.trailing, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            Text(detailTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.splitTopBarHeight)
    }

    @ViewBuilder
    private var detailContent: some View {
        if let entry = detailStack.last {
            switch entry {
            case .route(let route):
                AppRouteView(route: route)
            case .page(let page):
                SettingsDetailPageView(page: page)
            }
        } else {
            AppRouteView(route: selectedDestination.route)
                .id(selectedDestination)
        }
    }

    private var detailTitle: String {
        guard let entry = detailStack.last else { return selectedDestination.title }
        return title(for: entry)
    }

    private func title(for entry: SettingsDetailEntry) -> String {
        switch entry {
        case .route(let route):
            if case .pluginEditor(let ruleID) = route {
                guard let ruleID, !ruleID.isEmpty else { return String(localized: "新建规则") }
                return plugins.plugin(named: ruleID)?.name ?? String(localized: "编辑规则")
            }
            return Self.title(for: route)
        case .page(let page):
            switch page {
            case .bangumiSync: return String(localized: "追番同步")
            case .webDAV: return String(localized: "多设备同步")
            case .deepLinks: return String(localized: "深链")
            case .thirdPartyLicenses: return String(localized: "第三方许可证")
            case .licenseText(let document): return document.title
            case .rulesRepository: return String(localized: "自定义规则仓库")
            }
        }
    }

    private static func title(for route: AppRoute) -> String {
        switch route {
        case .changelog: return String(localized: "更新日志")
        case .logs: return String(localized: "运行日志")
        case .download: return String(localized: "下载管理")
        case .pluginTest: return String(localized: "规则测试")
        case .pluginShop: return String(localized: "规则仓库")
        case .pluginList: return String(localized: "规则管理")
        case .danmakuShield: return String(localized: "弹幕屏蔽")
        case .syncBackup: return String(localized: "同步设置")
        case .storage: return String(localized: "存储与日志")
        case .playerSettings: return String(localized: "播放设置")
        case .danmakuSettings: return String(localized: "弹幕设置")
        case .themeSettings: return String(localized: "外观与界面")
        case .networkSettings: return String(localized: "网络设置")
        case .updateSettings: return String(localized: "更新设置")
        case .downloadSettings: return String(localized: "下载设置")
        case .notificationSettings: return String(localized: "通知设置")
        case .about: return String(localized: "关于")
        case .pluginEditor: return String(localized: "编辑规则")
        default: return String(localized: "设置")
        }
    }

    private func sidebarRow(_ category: SettingsCategory) -> some View {
        let isSelected = category.destination == selectedDestination
        return Button {
            select(category.destination)
        } label: {
            HStack(spacing: 12) {
                settingsIcon(category)
                    .foregroundStyle(KazumiPalette.accent(for: colorScheme))
                    .frame(width: 30)
                Text(category.label)
                    .font(.body.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(KazumiPalette.accent(for: colorScheme).opacity(colorScheme == .dark ? 0.24 : 0.14))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
        .listRowBackground(KazumiPalette.groupedRow(for: colorScheme))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ destination: SettingsCategory.Destination) {
        detailStack = []
        guard selectedDestination != destination else { return }
        selectedDestination = destination
    }

    // MARK: - 分类行

    private func categoryRow(_ category: SettingsCategory) -> some View {
        Button { router.push(category.destination.route) } label: { tile(category) }
            .buttonStyle(.plain)
    }

    @ViewBuilder
    private var debugSection: some View {
        #if DEBUG
        Section("开发验证") {
            NavigationLink {
                KazumiIntentDebugView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "command")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(KazumiPalette.accent(for: colorScheme))
                        .frame(width: 30)
                    Text("快捷指令验证")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            .accessibilityIdentifier("debug-intents")
        }
        #endif
    }

    @ViewBuilder
    private func settingsIcon(_ category: SettingsCategory) -> some View {
        if let glyph = category.glyph {
            Image.danmaku(glyph, size: DanmakuGlyph.Size.settingsTile)
        } else {
            Image(systemName: category.symbol)
                .font(.system(size: 18, weight: .semibold)) // 图标尺寸：与列表其他分类图标的视觉大小对齐
        }
    }

    private func tile(_ category: SettingsCategory) -> some View {
        HStack(spacing: 12) {
            settingsIcon(category)
                .foregroundStyle(KazumiPalette.accent(for: colorScheme))
                .frame(width: 30)
            Text(category.label)
                .font(.body)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
