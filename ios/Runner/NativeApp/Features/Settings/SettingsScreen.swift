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
    @Environment(AppRouter.self) private var router

    @State private var containerSize: CGSize = .zero
    @State private var safeAreaWidth: CGFloat = 0
    @State private var selectedDestination: SettingsCategory.Destination = .player
    @State private var detailPath: [SettingsDetailEntry] = []

    /// 宽且高（iPad、Mac Catalyst、宽分屏）。
    private var isWideTier: Bool {
        containerSize.width >= 700 && containerSize.height >= 600
    }

    /// 宽但矮（iPhone 横屏），顶部标题用 inline。
    private var isShortTier: Bool {
        containerSize.width >= 700 && containerSize.height < 600
    }

    /// 宽屏双栏（含 iPhone 横屏）；窄屏保持原有单栏列表。
    private var usesSplitLayout: Bool {
        isWideTier || isShortTier
    }

    /// 左栏宽度按容器安全区宽度自适应：iPhone 横屏（安全区宽约 734）约 260pt，iPad / 大屏约 320–340pt。
    private var sidebarWidth: CGFloat {
        let base = safeAreaWidth > 0 ? safeAreaWidth : containerSize.width
        return min(max(base * 0.33, 260), 340)
    }

    /// 右栏根页里只有需要原生导航栏承载工具栏 / 搜索框的分类才显示右栏导航栏；
    /// 其余根页隐藏右栏导航栏，避免与外层「设置」标题叠出多余标题行。
    private var rootShowsNavigationBar: Bool {
        switch selectedDestination {
        case .pluginList, .pluginShop, .logs: true
        default: false
        }
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                splitLayout
            } else {
                compactList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KazumiPalette.groupedBackground(for: colorScheme).ignoresSafeArea())
        .onChange(of: usesSplitLayout) { _, isSplit in
            if !isSplit { detailPath = [] }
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
        .background {
            // 安全区内的宽度，用于按比例计算左栏宽度。
            GeometryReader { proxy in
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        guard width > 0 else { return }
                        safeAreaWidth = width
                    }
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(isShortTier ? .inline : .large)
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
            sidebarList
                .frame(width: sidebarWidth)
                .padding(.trailing, 8)
            Divider()
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
    }

    /// 右栏：独立的 `NavigationStack`，只注册 `SettingsDetailEntry.self`（绝不注册 `AppRoute.self`）。
    /// 根页直接渲染当前选中分类；二级页压入 `detailPath`，享有原生返回、标题、工具栏、搜索与右滑返回。
    private var detailPane: some View {
        NavigationStack(path: $detailPath) {
            AppRouteView(route: selectedDestination.route)
                .id(selectedDestination)
                .toolbar(rootShowsNavigationBar ? .automatic : .hidden, for: .navigationBar)
                .navigationDestination(for: SettingsDetailEntry.self) { entry in
                    detailView(for: entry)
                }
        }
        .environment(\.settingsDetailPush, SettingsDetailPush(
            pushEntry: { entry in detailPath.append(entry) },
            pop: {
                if !detailPath.isEmpty { detailPath.removeLast() }
            }
        ))
    }

    @ViewBuilder
    private func detailView(for entry: SettingsDetailEntry) -> some View {
        switch entry {
        case .route(let route):
            AppRouteView(route: route)
        case .page(let page):
            SettingsDetailPageView(page: page)
        }
    }

    private func sidebarRow(_ category: SettingsCategory) -> some View {
        let isSelected = category.destination == selectedDestination
        let selectedFill = KazumiPalette.accent(for: colorScheme)
            .opacity(colorScheme == .dark ? 0.24 : 0.14)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? selectedFill : KazumiPalette.groupedRow(for: colorScheme))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ destination: SettingsCategory.Destination) {
        detailPath = []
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
