import SwiftUI
import UIKit

/// 推荐页根视图：导航由系统管理，正文仅按安全区内的可用空间分档。
struct PopularScreen: View {
    var zoomNamespace: Namespace.ID?

    @State private var controller = PopularController()
    @State private var coverPull = PopularCoverPull()
    @State private var selectedHeroID: Int?
    @State private var visibleFeedTarget: FeedTarget?
    @State private var usesPadTabPlacement = false
    @State private var usesVerticalToolbar = false
    @Environment(AppRouter.self) private var router
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.locale) private var locale

    /// 显示名可切换简繁；路由仍传原始标签，不影响列表的取数与缓存。
    private static let tags: [(query: String, traditional: String)] = [
        ("日常", "日常"), ("原创", "原創"), ("校园", "校園"), ("搞笑", "搞笑"),
        ("奇幻", "奇幻"), ("百合", "百合"), ("恋爱", "戀愛"), ("悬疑", "懸疑"),
        ("热血", "熱血"), ("后宫", "後宮"), ("机战", "機戰"), ("轻改", "輕改"),
        ("偶像", "偶像"), ("治愈", "治癒"), ("异世界", "異世界"),
    ]

    var body: some View {
        GeometryReader { proxy in
            let layout = FeedLayout(size: proxy.size)
            // 只替换窄窗中与导航工具栏共用顶部的 iPad 标签；紧凑档的系统底栏照旧。
            let showsTextTabs = layout.mode == .narrow && usesPadTabPlacement
                && horizontalSizeClass == .regular && !usesVerticalToolbar

            feed(layout)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if showsTextTabs { narrowTabs }
                }
                .toolbar(showsTextTabs ? .hidden : .automatic, for: .tabBar)
        }
        .background(PopularColors.background(for: colorScheme).ignoresSafeArea())
        .background {
            PadTabPlacementProbe { usesPadTabPlacement = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .modifier(PopularToolbarEdgeObserver { usesVerticalToolbar = $0 })
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            #if !targetEnvironment(macCatalyst)
            if #available(iOS 27.1, *) {
                tagToolbarItem.axisBehavior(.horizontalOnly)
            } else {
                tagToolbarItem
            }
            #else
            tagToolbarItem
            #endif
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    router.push(.search(keyword: ""))
                } label: {
                    Label("搜索", systemImage: "magnifyingglass")
                        .labelStyle(.iconOnly)
                }
                .accessibilityLabel("搜索")
                .tint(.primary)
                Button {
                    router.push(.history)
                } label: {
                    Label("观看历史", systemImage: "clock")
                        .labelStyle(.iconOnly)
                }
                .accessibilityLabel("观看历史")
                .tint(.primary)
            }
        }
        .onAppear {
            controller.paintFromCache()
            Task { await controller.load() }
        }
    }

    /// 分类作用在推荐内容上；其余操作仍由系统决定放横栏还是竖栏。
    private var tagToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                tagMenuItems
            } label: {
                HStack(spacing: 4) {
                    Text("热门番组")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.primary)
            }
            .menuOrder(.fixed)
            .menuIndicator(.hidden)
            .tint(.primary)
            .accessibilityLabel("热门番组")
            .accessibilityHint("选标签")
        }
    }

    @ViewBuilder private var tagMenuItems: some View {
        // 规格中的 hot 即既有的 trending 完整榜单；与首排「更多」用同一路由。
        Button("热门番组") { router.push(.popularList(.trending)) }
        let isTraditional = PopularCopy.usesTraditionalChinese(locale)
        ForEach(Self.tags.indices, id: \.self) { index in
            let tag = Self.tags[index]
            Button(isTraditional ? tag.traditional : tag.query) {
                router.push(.popularList(.tag(tag.query)))
            }
        }
    }

    @ViewBuilder
    private func feed(_ layout: FeedLayout) -> some View {
        if controller.rows.isEmpty && controller.heroItems.isEmpty && !controller.isLoading {
            if controller.isFailed {
                failureView
            } else {
                ContentUnavailableView("暂无推荐", systemImage: "movieclapper")
            }
        } else if layout.mode == .columns {
            HStack(alignment: .top, spacing: Self.columnSpacing) {
                heroScroll {
                    hero(layout)
                        .padding(.bottom, 16)
                }
                .frame(width: layout.cardWidth)

                ScrollView {
                    LazyVStack(spacing: 0) { shelves(layout, firstSpacing: 0) }
                        .scrollTargetLayout()
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .scrollPosition(id: $visibleFeedTarget)
                .frame(width: layout.shelfWidth)
            }
            .padding(.horizontal, Self.sidePadding)
        } else {
            heroScroll {
                LazyVStack(spacing: 0) {
                    if showsHero { hero(layout).id(FeedTarget.hero) }
                    shelves(layout, firstSpacing: showsHero ? 14 : 0)
                }
                .scrollTargetLayout()
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollPosition(id: $visibleFeedTarget)
        }
    }

    private func heroScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView { content() }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always, axes: .vertical)
    }

    private var showsHero: Bool { !controller.heroItems.isEmpty || isShowingSkeleton }

    @ViewBuilder
    private func hero(_ layout: FeedLayout) -> some View {
        if showsHero {
            PopularHero(
                items: controller.heroItems,
                coverSize: layout.coverSize,
                cardWidth: layout.cardWidth,
                arrangement: layout.heroArrangement,
                pull: coverPull,
                selectedID: $selectedHeroID
            )
        }
    }

    @ViewBuilder
    private func shelves(_ layout: FeedLayout, firstSpacing: CGFloat) -> some View {
        let tileWidth = dynamicTypeSize.isAccessibilitySize
            ? max(PopularPosterTile.width, min(180, 0.4 * layout.shelfWidth))
            : layout.defaultTileWidth
        if isShowingSkeleton {
            loadingShelf(width: layout.shelfWidth, tileWidth: tileWidth)
                .padding(.top, firstSpacing)
        } else {
            let rows = controller.rows.filter { !$0.items.isEmpty }
            ForEach(rows) { row in
                PopularShelf(
                    row: row,
                    tileWidth: tileWidth,
                    zoomNamespace: zoomNamespace,
                    suppressedZoomIDs: controller.shelfSuppressedZoomIDs[row.id] ?? [],
                    onMore: { router.push(.popularList($0)) }
                )
                .padding(.top, row.id == rows.first?.id ? firstSpacing : 18)
                .id(FeedTarget.shelf(row.id))
            }
        }
    }

    private var isShowingSkeleton: Bool {
        controller.isLoading && controller.rows.isEmpty && controller.heroItems.isEmpty
    }

    private func loadingShelf(width: CGFloat, tileWidth: CGFloat) -> some View {
        let count = max(1, Int(ceil(max(0, width - Self.sidePadding) / (tileWidth + 12))))
        return VStack(alignment: .leading, spacing: 4) {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, Self.sidePadding)
            HStack(spacing: 12) {
                ForEach(0..<count, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: PopularPosterTile.cornerRadius, style: .continuous)
                        .fill(PopularColors.skeleton(for: colorScheme))
                        .frame(width: tileWidth, height: tileWidth * 1.5)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, Self.sidePadding)
            .frame(width: width, alignment: .leading)
            .clipped()
            .accessibilityHidden(true)
        }
    }

    private var narrowTabs: some View {
        ViewThatFits(in: .horizontal) {
            tabButtons
            ScrollView(.horizontal) { tabButtons }
                .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity)
        .background { PopularColors.background(for: colorScheme) }
        .accessibilityElement(children: .contain)
    }

    private var tabButtons: some View {
        HStack(spacing: 12) {
            ForEach(AppDestination.allCases) { destination in
                let selected = router.selectedDestination == destination
                Button {
                    router.selectedDestination = destination
                } label: {
                    Text(destination.title)
                        .font(.callout.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? KazumiPalette.accent(for: colorScheme)
                                                   : PopularColors.secondary(for: colorScheme))
                        .fixedSize()
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, Self.sidePadding)
    }

    private var failureView: some View {
        ContentUnavailableView {
            Label("推荐没能加载", systemImage: "wifi.exclamationmark")
        } description: {
            Text("网络好像不太顺，点一下重新加载。")
        } actions: {
            Button {
                Task { await controller.load() }
            } label: {
                Text("重新加载")
                    .foregroundStyle(KazumiPalette.onAccent(for: colorScheme))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(KazumiPalette.accent(for: colorScheme))
        }
    }

    private static let sidePadding: CGFloat = 16
    private static let columnSpacing: CGFloat = 24

    /// 用稳定的榜单标识保持当前货架，避免后台更新重置滚动位置。
    private enum FeedTarget: Hashable {
        case hero
        case shelf(String)
    }

    @MainActor
    struct FeedLayout {
        enum Mode { case narrow, columns, wideStack }
        // 前景不忽略安全区；使用容器提议的尺寸，不再加减系统栏的 inset。
        let size: CGSize

        var mode: Mode {
            if size.width < 700 { return .narrow }
            return size.width > size.height ? .columns : .wideStack
        }

        var heroArrangement: PopularHero.Arrangement {
            switch mode {
            case .narrow where size.height > size.width: .portrait
            case .narrow: .fixedVertical(height: coverSize.height)
            case .columns: .fixedVertical(height: max(300, size.height - 16))
            case .wideStack: .horizontal
            }
        }

        private var insetWidth: CGFloat { max(0, size.width - 2 * sidePadding) }

        var cardWidth: CGFloat {
            guard mode == .columns else { return insetWidth }
            return floor((insetWidth - columnSpacing) / 3)
        }

        var coverSize: CGSize {
            let viewportHeight = max(0, size.height)
            if mode == .columns {
                // 左栏首屏展示完整封面卡片（封面 + 条目信息一起），不超出屏幕；
                // 扣除底部边距 16pt 与条目信息区高度（约 138pt），适配 iPad 及 Duo 展开后各种拉伸尺寸。
                let infoReserve: CGFloat = 138
                let height = max(viewportHeight * 0.35, viewportHeight - infoReserve - 16)
                return CGSize(width: cardWidth, height: floor(height))
            }

            // 这是现有封面基高（112 只参与窄窗上限预算）；竖屏的信息占高在整卡布局时另加。
            let posterRow = defaultTileWidth * 1.5
            let shelfChrome: CGFloat = 12 + 14 + 44 + 4
            let remaining = viewportHeight - posterRow - shelfChrome
            let cap = mode == .narrow ? viewportHeight * 0.56 + 112 : viewportHeight * 0.56
            // 极矮窗口仍保留可辨识的封面，完整内容继续通过原生滚动访问。
            let height = floor(max(viewportHeight * 0.33, min(cap, remaining)))
            let width = mode == .narrow ? cardWidth : min(400, floor(insetWidth * 0.46))
            return CGSize(width: width, height: height)
        }

        var shelfWidth: CGFloat {
            mode == .columns ? insetWidth - columnSpacing - cardWidth : size.width
        }

        var defaultTileWidth: CGFloat { mode == .wideStack ? 132 : PopularPosterTile.width }
    }
}

/// 不改共享字符串目录；本页新增的题材显示名与轮播读屏文案在这里判断简繁。
enum PopularCopy {
    static func usesTraditionalChinese(_ locale: Locale) -> Bool {
        locale.language.maximalIdentifier.hasPrefix("zh-Hant")
            || Bundle.main.preferredLocalizations.first == "zh-Hant"
    }
}

/// 这些角色色只用于推荐页；强调色继续由全局主题提供。
enum PopularColors {
    static func background(for scheme: ColorScheme) -> Color {
        if scheme == .dark {
            return KazumiThemeColor.oledEnhance ? .black : Color(white: 0.07)
        }
        return KazumiPalette.groupedBackground(for: scheme)
    }

    static func surface(for scheme: ColorScheme) -> Color { KazumiPalette.groupedRow(for: scheme) }

    static func primary(for scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : Color(red: 21.0 / 255, green: 21.0 / 255, blue: 26.0 / 255)
    }

    static func secondary(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 181.0 / 255, green: 181.0 / 255, blue: 189.0 / 255)
            : Color(red: 96.0 / 255, green: 96.0 / 255, blue: 103.0 / 255)
    }

    static func skeleton(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 43.0 / 255, green: 43.0 / 255, blue: 46.0 / 255)
            : Color(red: 222.0 / 255, green: 222.0 / 255, blue: 229.0 / 255)
    }
}

/// 仅判断窄窗标签的原生呈现方式，不把设备属性用于正文尺寸与布局。
private struct PadTabPlacementProbe: UIViewRepresentable {
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> PlacementView { PlacementView() }

    func updateUIView(_ view: PlacementView, context: Context) {
        view.onChange = onChange
        view.reportPlacement()
    }

    final class PlacementView: UIView {
        var onChange: ((Bool) -> Void)?
        private var lastValue: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportPlacement()
        }

        func reportPlacement() {
            guard window != nil else { return }
            let value = traitCollection.userInterfaceIdiom == .pad
            guard value != lastValue else { return }
            lastValue = value
            // 从 UIKit 的布局回调转到下一轮，再写 SwiftUI 状态。
            Task { @MainActor [weak self] in self?.onChange?(value) }
        }
    }
}

private struct PopularToolbarEdgeObserver: ViewModifier {
    let onChange: (Bool) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
        #else
        if #available(iOS 27.1, *) {
            content.modifier(AvailablePopularToolbarEdgeObserver(onChange: onChange))
        } else {
            content
        }
        #endif
    }
}

#if !targetEnvironment(macCatalyst)
@available(iOS 27.1, *)
private struct AvailablePopularToolbarEdgeObserver: ViewModifier {
    let onChange: (Bool) -> Void
    @Environment(\.toolbarVerticalEdge) private var edge

    func body(content: Content) -> some View {
        content.onChange(of: edge, initial: true) { _, edge in onChange(edge != nil) }
    }
}
#endif
