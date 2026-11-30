import SwiftUI
import UIKit

struct PopularHero: View {
    let items: [PopularPoster]
    let size: CGSize
    /// 海报滚动视口相对信息卡左边缘的位移；标题/简介/播放仍按 size 排布。
    let posterViewportOffsetX: CGFloat
    @Binding var selectedID: Int?

    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var metadataSize: CGFloat = 13
    @ScaledMetric(relativeTo: .subheadline) private var summarySize: CGFloat = 14
    @State private var scrollID: PageID? = .original(-1)
    /// Cover Flow 的浮点索引：只用于卡片外层 zIndex，越靠近中心的卡片越在上层。
    @State private var continuousIndex: Double = 0
    /// 系统通过 scrollPosition 确认的实际落点，不等同于「发出去的滚动命令」。
    @State private var settledPage: PageID?
    /// 当前卡片中心相对滚动视口中心的实测偏移；吸附、层级、变换和读屏共用它。
    @State private var focusedDistance: CGFloat = 0
    @State private var loadedImages: [String: UIImage] = [:]
    @State private var isPageVisible = false
    @State private var isCoverVisible = false
    @State private var scrollPhase: ScrollPhase = .idle
    // 保留本页原有的前台检测，避免切后台后继续轮播。
    @State private var isAppActive = UIApplication.shared.applicationState == .active
    @State private var lastPageChangeAt = Date()
    /// 阅读简介时冻结当前条目；关闭后从新的时间点恢复轮播。
    @State private var readerPoster: PopularPoster?

    /// 测试注入同步图片用；生产视图不传，仍走 KazumiImageLoader。
    private let initialImage: UIImage?
    /// 海报滚动视口的真实宽度。窄单栏可大于信息卡宽度，左右 inset 不对称时也能贴到可绘制边缘。
    private let posterViewportWidth: CGFloat
    /// 由外层页面给出的 Cover Flow 排版模式；窄分栏不能按卡片自身宽度判横屏。
    private let coverFlowMode: PopularHeroCarousel.LayoutMode

    init(items: [PopularPoster], size: CGSize, posterViewportWidth: CGFloat? = nil,
         posterViewportOffsetX: CGFloat = 0,
         coverFlowMode: PopularHeroCarousel.LayoutMode = .automatic,
         initialImage: UIImage? = nil, selectedID: Binding<Int?>) {
        self.items = items
        self.size = size
        // 窄单栏只有海报滚动能越出正文安全区；标题、简介、播放仍留在 size 内。
        self.posterViewportWidth = posterViewportWidth ?? size.width
        self.posterViewportOffsetX = posterViewportOffsetX
        self.coverFlowMode = coverFlowMode
        self.initialImage = initialImage
        _selectedID = selectedID
        let initial = items.first { $0.id == selectedID.wrappedValue } ?? items.first
        let initialPage = initial.map { PageID.original($0.id) }
        let pages = PopularHeroCarousel.pages(for: items.map(\.id))
        _scrollID = State(initialValue: initialPage)
        _settledPage = State(initialValue: initialPage)
        _continuousIndex = State(initialValue: 0)
        _focusedDistance = State(initialValue: 0)
    }

    var body: some View {
        GeometryReader { card in
            let tier = PopularHeroTier(height: card.size.height)
            PopularHeroLayout(size: card.size, headingReserve: headingReserveHeight,
                              detailsReserve: PopularHeroLayout.summaryReserve(
                                height: card.size.height, lineHeight: UIFont.systemFont(ofSize: summarySize).lineHeight
                              )) {
                GeometryReader { artwork in
                    cover(size: artwork.size)
                        .offset(x: posterViewportOffsetX)
                }
                // 只裁标题/简介，海报 ScrollView 自己用 scrollClipDisabled 放到真实边缘。
                ZStack {
                    if let current { heading(current) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                ZStack {
                    if let current { details(current, tier: tier) }
                }
                .clipped()
                ZStack {
                    if let current { actions(current) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: items.map(\.id), initial: true) { _, _ in
            restoreSelection()
        }
        .onChange(of: settledPage) { oldID, newID in
            guard let newID, items.contains(where: { $0.id == newID.posterID }) else { return }
            if oldID?.posterID != newID.posterID { lastPageChangeAt = Date() }
            confirmLanding()
        }
        .onChange(of: focusedDistance) { _, _ in
            confirmLanding()
        }
        .onChange(of: isHeroActive) { _, active in
            if active { lastPageChangeAt = Date() }
        }
        .onAppear { isPageVisible = true }
        .onDisappear {
            isPageVisible = false
            scrollPhase = .idle
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            isAppActive = false
        }
        .onChange(of: readerPoster) { old, new in
            // 关掉简介后重新开始自动轮播计时；阅读期间 isHeroActive 为 false，任务已取消。
            if old != nil, new == nil { lastPageChangeAt = Date() }
        }
        .task(id: landing) {
            guard let landing else { return }
            // 只在系统已落到克隆页后回跳，不在拖动或减速途中修正位置。
            await Task.yield()
            guard !Task.isCancelled, let clone = cloneToSettle,
                  landing == PopularHeroCarousel.Landing.clone(clone) else { return }
            landOnOriginal(clone)
        }
    }

    // MARK: - 卡片

    private func cover(size: CGSize) -> some View {
        let posterSize = CGSize(width: posterViewportWidth, height: size.height)
        let pixelSize = KazumiImageLoader.pixelSize(for: posterSize)
        let prefetch = PrefetchRequest(urls: upcomingURLs, pixelSize: pixelSize)
        let advance = nextAdvance(pixelSize: pixelSize)
        let keys = items.map { KazumiImageLoader.cacheKey(for: $0.imageURL) }
        let urls = Array(Set(keys.filter { !$0.isEmpty })).sorted()
        // 一张图只取一次快照；尺寸计算、画面和所有循环副本都使用同一份图。
        let artworks = keys.map { key in
            PopularHeroArtwork(image: coverImage(for: key, pixelSize: pixelSize), size: posterSize)
        }
        return Color.clear
            .frame(width: posterSize.width, height: posterSize.height)
            .overlay {
                if items.isEmpty {
                    PopularHeroArtwork(image: nil, size: posterSize, isLoading: true)
                        .accessibilityHidden(true)
                } else if items.count == 1, let poster = items.first, let artwork = artworks.first {
                    coverButton(poster, artwork: artwork, position: 0)
                } else if posterSize.width > 0, posterSize.height > 0 {
                    carousel(size: posterSize, artworks: artworks)
                }
            }
            .background {
                if initialImage == nil {
                    ForEach(urls, id: \.self) { url in
                        Color.clear.task(id: pixelSize) { await loadCover(url, pixelSize: pixelSize) }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: urls) { _, urls in
                let active = Set(urls)
                loadedImages = loadedImages.filter { active.contains($0.key) }
            }
            .onScrollVisibilityChange(threshold: 0.01) { isCoverVisible = $0 }
            .onChange(of: prefetch, initial: true) { _, request in
                guard !request.urls.isEmpty else { return }
                KazumiImageLoader.shared.prefetch(request.urls, pixelSize: request.pixelSize)
            }
            .task(id: advance) {
                if let advance { await autoAdvance(advance) }
            }
    }

    private func carousel(size: CGSize, artworks: [PopularHeroArtwork]) -> some View {
        let pages = self.pages
        // Cover Flow 的归一化距离就是一个步长，不需要额外把 contentOffset 换算成索引。
        let layout = PopularHeroCarousel.layout(
            in: size.width, imageSizes: artworks.map(\.image?.size),
            availableHeight: size.height, mode: coverFlowMode
        )
        // 横屏分栏里向中心收拢会让相邻封面互相压住正文；竖屏仍保留贴边观感。
        let side = layout.isWide ? PopularHeroCarousel.wideSideOffset : 0
        return ScrollView(.horizontal) {
            LazyHStack(spacing: layout.spacing) {
                ForEach(pages) { page in
                    carouselCard(page, artworks: artworks, cardWidth: layout.cardWidth,
                                 step: layout.step, availableHeight: size.height,
                                 sideOffset: side)
                        .zIndex(PopularHeroCarousel.zIndex(
                            index: page.index(in: pages), continuousIndex: continuousIndex
                        ))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(readerPoster != nil)
        .scrollClipDisabled(!posterViewportOffsetX.isZero)
        .contentMargins(.horizontal, layout.horizontalMargin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
        .scrollPosition(id: $scrollID, anchor: .center)
        .onScrollGeometryChange(for: ScrollFocus.self) { geometry in
            ScrollFocus(
                // 系统算出的可见区原点相对吸附起点的偏移，已含 contentInsets。
                visibleOffsetX: geometry.visibleRect.minX - geometry.bounds.minX,
                step: layout.step
            )
        } action: { _, focus in
            // 卡片序列以 bounds.minX 为起点，visibleRect.minX 是系统真正看见的位置。
            let measured = focus.visibleOffsetX / focus.step
            focusedDistance = measured
            continuousIndex = measured
        }
        .onScrollPhaseChange { oldPhase, phase, context in
            scrollPhase = phase
            guard phase == .idle, let page = settledPage,
                  PopularHeroCarousel.isSettled(focusedDistance: focusedDistance) else { return }
            #if DEBUG
            logFocusCoordinates(geometry: context.geometry, pages: pages, step: layout.step)
            #endif
            select(page)
            if oldPhase != .animating { lastPageChangeAt = Date() }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
    }

    private struct ScrollFocus: Equatable {
        let visibleOffsetX: CGFloat
        let step: CGFloat
    }

#if DEBUG
    /// 开发态一次性观测：只打印，不参与任何判断或状态更新。
    /// 判断口径：中心卡居中时，`continuousIndex` 应约等于 `settledPage` 的 pages 数组下标，
    /// 且 `topZ` 的 pageIndex/posterID 正是这张中心卡；若 `continuousIndex` 稳定差一个
    /// clone 前缀常数（本轮为 2）或 `topZ` 不是中心页，就说明 zIndex 坐标系错位，需据实测修。
    private func logFocusCoordinates(geometry: ScrollGeometry, pages: [PopularHeroCarousel.Page],
                                     step: CGFloat) {
        let settledIndex = settledPage.map { $0.index(in: pages) }
        let commandIndex = scrollID.map { $0.index(in: pages) }
        let zByPage = pages.map { page -> (page: PopularHeroCarousel.Page, index: Int, z: Double) in
            let index = page.index(in: pages)
            return (page, index, PopularHeroCarousel.zIndex(
                index: index, continuousIndex: continuousIndex
            ))
        }
        let top = zByPage.max { $0.z < $1.z }
        let command = scrollID.map { "id=\($0) posterID=\($0.posterID)" } ?? "nil"
        let settled = settledPage.map { "id=\($0) posterID=\($0.posterID)" } ?? "nil"
        let topDescription = top.map { "pageIndex=\($0.index) posterID=\($0.page.id.posterID) z=\($0.z)" }
            ?? "nil"
        let zList = zByPage.map { "[\($0.index):\($0.z)]" }.joined(separator: " ")
        print(
            "🎯[HeroFocus] scrollID{\(command)} settledPage{\(settled)} " +
            "visibleRect.minX=\(geometry.visibleRect.minX) bounds.minX=\(geometry.bounds.minX) " +
            "contentOffset.x=\(geometry.contentOffset.x) contentInsets.leading=\(geometry.contentInsets.leading) " +
            "step=\(step) focusedDistance=\(focusedDistance) continuousIndex=\(continuousIndex) " +
            "settledPageIndex=\(settledIndex.map(String.init) ?? "nil") " +
            "scrollIDIndex=\(commandIndex.map(String.init) ?? "nil") " +
            "topZ{\(topDescription)} zByPage=\(zList)"
        )
    }
#endif

    private func carouselCard(_ page: PopularHeroCarousel.Page, artworks: [PopularHeroArtwork],
                              cardWidth: CGFloat, step: CGFloat, availableHeight: CGFloat,
                              sideOffset: CGFloat) -> some View {
        let index = page.posterIndex
        let artworkHeight = PopularHeroCarousel.artworkHeight(
            imageSize: artworks[index].image?.size, width: cardWidth, availableHeight: availableHeight
        )
        return PopularHeroArtworkCard(
            artwork: artworks[index], width: cardWidth, height: artworkHeight,
            step: step, sideOffset: sideOffset, reduceMotion: reduceMotion
        )
        .id(page.id)
        .contentShape(.interaction, PopularHeroArtwork.outline)
        .onTapGesture {
            focusAndOpen(page.id, poster: items[index])
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(items[index].displayName)
        .accessibilityValue(pageDescription(position: index + 1))
        .accessibilityHint("打开详情")
        .accessibilityAction {
            guard readerPoster == nil else { return }
            openDetail(items[index])
        }
        .accessibilityHidden(settledPage != page.id)
        .accessibilityAdjustableAction { direction in
            guard readerPoster == nil else { return }
            switch direction {
            case .increment: move(by: 1)
            case .decrement: move(by: -1)
            @unknown default: break
            }
        }
        .frame(width: cardWidth, height: artworkHeight)
    }

    /// 点封面时先以 `.snappy` 把当前页交给 `scrollPosition`，再按原有入口打开详情。
    private func focusAndOpen(_ page: PageID, poster: PopularPoster) {
        guard readerPoster == nil else { return }
        if reduceMotion {
            scrollID = page
            select(page)
        } else {
            withAnimation(.snappy(duration: 0.35)) {
                scrollID = page
                select(page)
            }
        }
        openDetail(poster)
    }

    private func coverButton(_ poster: PopularPoster, artwork: PopularHeroArtwork, position: Int) -> some View {
        Button {
            openDetail(poster)
        } label: {
            artwork.fittedArtwork()
                .accessibilityHidden(true)
                .contentShape(.interaction, PopularHeroArtwork.outline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(poster.displayName)
        .accessibilityValue(pageDescription(position: position + 1))
        .accessibilityHint("打开详情")
    }

    private func coverImage(for key: String, pixelSize: Int) -> UIImage? {
        if let initialImage { return initialImage }
        guard !key.isEmpty else { return nil }
        let loader = KazumiImageLoader.shared
        return loader.cachedImage(for: key, pixelSize: pixelSize) ?? loadedImages[key]
            ?? loader.cachedImage(for: key, pixelSize: 120)
    }

    private func loadCover(_ url: String, pixelSize: Int) async {
        guard !Task.isCancelled else { return }
        let loader = KazumiImageLoader.shared
        if let cached = loader.cachedImage(for: url, pixelSize: pixelSize) {
            loadedImages[url] = cached
            return
        }
        if loadedImages[url] == nil { loadedImages[url] = loader.cachedImage(for: url, pixelSize: 120) }
        _ = await loader.load(url, pixelSize: pixelSize)
        guard !Task.isCancelled, let cached = loader.cachedImage(for: url, pixelSize: pixelSize) else { return }
        loadedImages[url] = cached
    }

    private func openDetail(_ poster: PopularPoster) {
        // 大封面沿用普通推入；货架的小海报继续使用各自的缩放 ID。
        router.push(.bangumiInfo(bangumiID: poster.id, zoom: false))
    }

    private func heading(_ poster: PopularPoster) -> some View {
        let metadata = PopularHeroMetadata(poster: poster, locale: locale)
        return ViewThatFits(in: .vertical) {
            if !dynamicTypeSize.isAccessibilitySize {
                heading(poster, lines: 2, metadata: metadata)
            }
            heading(poster, lines: 1, metadata: metadata)
            // 矮窗或极大字号放不下一整行元数据时，优先保住标题按钮。
            heading(poster, lines: 1, metadata: metadata, showsMetadata: false)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    /// 布局用两行标题作为标题槽的稳定预算，所以某一条只有一行时封面不会变大，
    /// 换到两行时封面和标题首行也都不动，只把下方的简介空间让出来。
    private var headingReserveHeight: CGFloat {
        let titleLine = UIFont.systemFont(ofSize: titleSize, weight: .semibold).lineHeight
        let metadataLine = UIFont.systemFont(ofSize: metadataSize).lineHeight
        let titleLines = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return 6 + titleLine * CGFloat(titleLines) + 4 + metadataLine
    }

    private func heading(_ poster: PopularPoster, lines: Int, metadata: PopularHeroMetadata,
                         showsMetadata: Bool = true) -> some View {
        VStack(spacing: 4) {
            Button {
                openDetail(poster)
            } label: {
                Text(poster.displayName)
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(lines)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(poster.displayName)
            .accessibilityHint("打开详情")
            .accessibilityValue(Text(verbatim: metadata.spoken), isEnabled: !showsMetadata)

            if showsMetadata {
                Text(verbatim: metadata.visible)
                    .font(.system(size: metadataSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(Text(verbatim: metadata.spoken))
            }
        }
    }

    @ViewBuilder
    private func details(_ poster: PopularPoster, tier: PopularHeroTier) -> some View {
        if tier != .compact, let summary = PopularHeroSummaryCopy.readableText(for: poster) {
            Button {
                beginReading(poster)
            } label: {
                ViewThatFits(in: .vertical) {
                    switch tier {
                    case .compact:
                        EmptyView()
                    case .regular:
                        detailText(summary, lines: 3)
                        detailText(summary, lines: 1)
                    case .expanded:
                        detailText(summary, lines: nil)
                        detailText(summary, lines: 6)
                        detailText(summary, lines: 2)
                    }
                    Color.clear.frame(height: 0)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(summary))
            .accessibilityHint("阅读简介")
            .popover(
                isPresented: summaryReaderPresented,
                attachmentAnchor: .rect(.bounds),
                arrowEdge: nil
            ) {
                if let readerPoster {
                    PopularHeroSummaryReader(poster: readerPoster, width: min(300, max(1, size.width - 32)))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func beginReading(_ poster: PopularPoster) {
        guard PopularHeroSummaryCopy.readableText(for: poster) != nil else { return }
        lastPageChangeAt = Date()
        readerPoster = poster
    }

    private var summaryReaderPresented: Binding<Bool> {
        Binding(
            get: { readerPoster != nil },
            set: { if !$0 { readerPoster = nil } }
        )
    }

    private func detailText(_ summary: String, lines: Int?) -> some View {
        Text(summary)
            .font(.system(size: summarySize))
            .lineLimit(lines)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color.secondary.mix(with: .primary, by: 0.18))
    }

    private func actions(_ current: PopularPoster) -> some View {
        PopularHeroPlayButton(poster: current)
            .padding(.horizontal, 16)
    }

    private func pageDescription(position: Int) -> Text {
        // 新增的读屏文案在本页内提供简繁两种，沿用应用已选的语言。
        if PopularCopy.usesTraditionalChinese(locale) {
            return Text("第 \(position) 張，共 \(items.count) 張")
        }
        return Text("第 \(position) 张，共 \(items.count) 张")
    }

    // MARK: - 循环分页

    private typealias PageID = PopularHeroCarousel.PageID

    private var pages: [PopularHeroCarousel.Page] {
        PopularHeroCarousel.pages(for: items.map(\.id))
    }

    private var currentIndex: Int {
        let id = selectedID ?? scrollID?.posterID
        return items.firstIndex { $0.id == id } ?? 0
    }

    private func select(_ page: PageID) {
        guard selectedID != page.posterID, items.contains(where: { $0.id == page.posterID }) else { return }
        withTransaction(Transaction(animation: nil)) { selectedID = page.posterID }
    }

    private var current: PopularPoster? {
        items.isEmpty ? nil : items[currentIndex]
    }

    private func restoreSelection() {
        if let current {
            let target = PageID.original(current.id)
            if scrollID != target { jump(to: target) }
            selectedID = current.id
        } else {
            scrollID = nil
            settledPage = nil
        }
    }


    /// 回跳状态机：记录「系统确认落到克隆 → 无声换回同一原页 → 下一次自动前进」。
    /// scrollID 只是命令，必须等 settledPage 回写确认后才能推进。
    @State private var landing: PopularHeroCarousel.Landing?

    private var cloneToSettle: PageID? {
        guard scrollPhase == .idle, items.count > 1,
              let settledPage, settledPage == scrollID, settledPage.isClone,
              PopularHeroCarousel.isSettled(focusedDistance: focusedDistance) else { return nil }
        return settledPage
    }

    /// 自动轮播只从系统确认且已经吸附的原页出发。
    private var confirmedOriginalPage: PageID? {
        guard settledPage == scrollID, let settledPage, !settledPage.isClone,
              PopularHeroCarousel.isSettled(focusedDistance: focusedDistance) else { return nil }
        return settledPage
    }

    private func landOnOriginal(_ clone: PageID) {
        landing = PopularHeroCarousel.Landing.originalPending(.original(clone.posterID))
        jump(to: .original(clone.posterID))
    }

    private func confirmLanding() {
        let next = PopularHeroCarousel.landingTransition(
            current: landing, settled: settledPage, command: scrollID,
            focusedDistance: focusedDistance
        )
        if next != landing {
            landing = next
            lastPageChangeAt = Date()
        }
    }

    private func jump(to page: PageID) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        transaction.scrollPositionUpdatePreservesVelocity = true
        withTransaction(transaction) {
            scrollID = page
            settledPage = page
            select(page)
            focusedDistance = 0
            continuousIndex = 0
        }
    }

    private func move(by offset: Int) {
        guard items.count > 1, readerPoster == nil else { return }
        let basePosition = pages.firstIndex(where: { $0.id == settledPage })
            ?? pages.firstIndex(where: { $0.id == scrollID }) ?? 0
        let origin = pages[basePosition].id
        let adjacent = basePosition + offset
        if !reduceMotion, pages.indices.contains(adjacent) {
            // 读屏跨首尾也去相邻的克隆页，不反向扫过所有真页。
            withAnimation(.easeInOut(duration: 0.25)) { scrollID = pages[adjacent].id }
        } else if let current = items.firstIndex(where: { $0.id == origin.posterID }) {
            let target = (current + offset + items.count) % items.count
            jump(to: .original(items[target].id))
        }
    }

    // MARK: - 轮播时机与图片预取

    private struct AdvanceRequest: Equatable {
        let page: PageID
        let url: String
        let pixelSize: Int
        let startedAt: Date
    }

    private var isHeroActive: Bool {
        isPageVisible && isCoverVisible && isAppActive && !reduceMotion && readerPoster == nil
            && router.selectedDestination == .popular && router.popularPath.isEmpty
    }

    private struct PrefetchRequest: Equatable {
        let urls: [String]
        let pixelSize: Int
    }

    private func nextAdvance(pixelSize: Int) -> AdvanceRequest? {
        guard isHeroActive, scrollPhase == .idle, items.count > 1, landing == nil,
              let confirmedOriginalPage else { return nil }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == confirmedOriginalPage }),
              pages.indices.contains(position + 1) else { return nil }
        let next = pages[position + 1]
        let url = items[next.posterIndex].imageURL
        guard !KazumiImageLoader.cacheKey(for: url).isEmpty else { return nil }
        return AdvanceRequest(page: next.id, url: url, pixelSize: pixelSize, startedAt: lastPageChangeAt)
    }

    private var upcomingURLs: [String] {
        guard items.count > 1, let settledPage else { return [] }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == settledPage }) else { return [] }
        return pages.dropFirst(position + 1).prefix(2).map { items[$0.posterIndex].imageURL }
    }

    private func autoAdvance(_ request: AdvanceRequest) async {
        let remaining = max(0.3, 5 - Date().timeIntervalSince(request.startedAt))
        do {
            try await Task.sleep(for: .seconds(remaining))
            while !Task.isCancelled, nextAdvance(pixelSize: request.pixelSize) == request {
                // 图没准备好时停在当前帧，绝不自动切出占位图。
                if KazumiImageLoader.shared.cachedImage(for: request.url, pixelSize: request.pixelSize) != nil {
                    withAnimation(.easeInOut(duration: 0.55)) { scrollID = request.page }
                    return
                }
                let prefetch = KazumiImageLoader.shared.prefetch([request.url], pixelSize: request.pixelSize)
                await withTaskCancellationHandler {
                    await prefetch.value
                } onCancel: {
                    prefetch.cancel()
                }
                try await Task.sleep(for: .seconds(5))
            }
        } catch {
            // 不可见、交互或切页会取消这次等待。
        }
    }
}

/// 简介阅读器：iPhone 紧凑宽度也保持 anchored popover，不降级成底部 sheet。
/// 内容来自焦点区已经补全的详情简介，长文在 popover 内滚动，不展示截断副本。
private struct PopularHeroSummaryReader: View {
    let poster: PopularPoster
    let width: CGFloat
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .callout) private var textSize: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(poster.displayName)
                        .font(.headline)
                        .lineLimit(2)
                    Text("简介")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }

            ScrollView {
                Text(PopularHeroSummaryCopy.readableText(for: poster) ?? "")
                    .font(.system(size: textSize))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.visible)
            .frame(maxHeight: 340)
        }
        .padding(18)
        .frame(width: width)
        .presentationCompactAdaptation(.popover)
    }
}

/// 同一原始宽高比适用于缓存图、网络图和离线渲染测试。
struct PopularHeroArtwork: View {
    let image: UIImage?
    let size: CGSize
    var isLoading = false

    static let outline = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var fittedSize: CGSize { PopularHeroCarousel.fittedSize(imageSize: image?.size, in: size) }

    var body: some View {
        fittedArtwork().frame(width: size.width, height: size.height)
    }

    func fittedArtwork(cardWidth: CGFloat? = nil) -> some View {
        let fit = PopularHeroCarousel.fittedSize(
            imageSize: image?.size,
            in: CGSize(width: cardWidth ?? size.width, height: size.height)
        )
        return renderedArtwork(width: fit.width, height: fit.height)
    }

    /// 轮播用的固定显示框：同一屏里所有图共用宽高，图片按自身比例缩放后正好铺满，
    /// 缺图时占位也只占这张海报的框，不会画出一整张灰色卡片。
    func renderedArtwork(width: CGFloat, height: CGFloat) -> some View {
        Group {
            if let image, image.size.width > 0, image.size.height > 0 {
                Image(uiImage: image).resizable()
            } else {
                PopularCoverPlaceholder(isLoading: isLoading)
            }
        }
        .frame(width: width, height: height)
        .clipShape(Self.outline)
    }
}

extension PopularPoster {
    var heroSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 简介入口与阅读器共用的文本判定：只有真正有内容的完整简介才可读。
/// 趋势行原本没有简介，`PopularController.enrichHero` 已用详情接口补全；
/// 这里不再自行截断，也不在空文本时弹阅读器。
enum PopularHeroSummaryCopy {
    static func readableText(for poster: PopularPoster) -> String? {
        let text = poster.heroSummary
        return text.isEmpty ? nil : text
    }
}

/// 仅焦点区用评分优先的顺序；货架和榜单继续使用 PopularPoster.metaLine。
struct PopularHeroMetadata {
    let visible: String
    let spoken: String

    init(poster: PopularPoster, locale: Locale) {
        let visibleScore: String
        let spokenScore: String
        if poster.rating > 0, poster.rating.isFinite {
            let score = poster.rating.formatted(.number.precision(.fractionLength(1)).locale(locale))
            visibleScore = "★ \(score)"
            spokenScore = String(localized: LocalizedStringResource("评分 \(score)", locale: locale))
        } else {
            let missingScore = String(localized: LocalizedStringResource("暂无评分", locale: locale))
            visibleScore = missingScore
            spokenScore = missingScore
        }
        var details: [String] = []
        let year = poster.airDate.prefix(4)
        if year.count == 4, year.allSatisfy(\.isNumber) { details.append(String(year)) }
        if poster.totalEpisodes > 0 {
            let count = String(poster.totalEpisodes)
            details.append(String(localized: LocalizedStringResource("\(count) 集", locale: locale)))
        }
        visible = ([visibleScore] + details).joined(separator: " · ")
        spoken = ([spokenScore] + details).joined(separator: "，")
    }
}

private struct PopularCoverPlaceholder: View {
    let isLoading: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if isLoading {
                PopularColors.skeleton(for: colorScheme)
            } else {
                Rectangle().fill(.quinary)
            }
            Image(systemName: "movieclapper")
                .font(.title3)
                .foregroundStyle(.tertiary)
        }
    }
}
