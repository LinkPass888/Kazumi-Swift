import SwiftUI
import UIKit

/// 推荐页根视图：导航由系统管理，正文仅按安全区内的可用空间分档。
struct PopularScreen: View {
    var zoomNamespace: Namespace.ID?

    @State private var controller = PopularController()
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
            // 只替换窄窗中与导航工具栏共用顶部的 iPad 标签；紧凑档的系统底栏照旧。
            let showsTextTabs = proxy.size.width < FeedLayout.wideThreshold && usesPadTabPlacement
                && horizontalSizeClass == .regular && !usesVerticalToolbar

            GeometryReader { feedViewport in
                let insets = feedViewport.safeAreaInsets
                feed(FeedLayout(
                    size: feedViewport.size,
                    // 窄单栏海报可以铺到真实可绘制边缘；正文仍只用安全区内的 size。
                    posterViewportWidth: feedViewport.size.width + insets.leading + insets.trailing,
                    posterViewportOffsetX: -(Self.sidePadding + insets.leading)
                ))
            }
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
                size: layout.heroSize,
                posterViewportWidth: layout.mode == .narrow ? layout.posterViewportWidth : nil,
                posterViewportOffsetX: layout.mode == .narrow ? layout.posterViewportOffsetX : 0,
                coverFlowMode: layout.mode == .columns ? .wide : .automatic,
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
        static let wideThreshold: CGFloat = 700
        // 前景不忽略安全区；使用容器提议的尺寸，不再加减系统栏的 inset。
        let size: CGSize
        /// 海报滚动层的真实宽度；默认与正文宽度相同，只有窄单栏由外层放大。
        let posterViewportWidth: CGFloat
        /// 海报视口相对正文 Hero 卡左边缘的位移，用来对齐不对称安全区。
        let posterViewportOffsetX: CGFloat

        init(size: CGSize, posterViewportWidth: CGFloat? = nil, posterViewportOffsetX: CGFloat = 0) {
            self.size = size
            self.posterViewportWidth = posterViewportWidth ?? size.width
            self.posterViewportOffsetX = posterViewportOffsetX
        }

        var mode: Mode {
            if size.width < Self.wideThreshold { return .narrow }
            return size.width > size.height ? .columns : .wideStack
        }

        private var insetWidth: CGFloat { max(0, size.width - 2 * sidePadding) }

        var cardWidth: CGFloat {
            guard mode == .columns else { return insetWidth }
            return floor((insetWidth - columnSpacing) / 3)
        }

        var heroSize: CGSize {
            // 纵向滚动容器不会为子视图提议高度：用首页安全区内的高度给整卡定预算。
            // 分栏的按钮已贴卡底、外层不再另加底垫，因此整段高度都还给上面内容。
            let available = max(1, size.height - (mode == .columns ? 0 : 12))
            if mode == .columns { return CGSize(width: cardWidth, height: available) }
            let shelfPreview = defaultTileWidth * 1.5 + 14 + 44 + 4
            let height = max(min(240, available), available - shelfPreview)
            return CGSize(width: cardWidth, height: height)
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
