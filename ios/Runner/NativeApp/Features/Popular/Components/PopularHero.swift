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
    @State private var pageIndex: Int?
    @State private var currentID: Int?
    /// Cover Flow 的浮点索引：只用于卡片外层 zIndex，越靠近中心的卡片越在上层。
    @State private var continuousIndex: Double = 0
    /// 是否正在手势/动画滚动；参考 main 的成熟分页逻辑。
    @State private var isScrolling = false
    @State private var loadedImages: [String: UIImage] = [:]
    @State private var isPageVisible = false
    @State private var isCoverVisible = false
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
        // main 风格：真页从 1 开始（0 是末尾克隆）。
        // 竖屏与横屏分栏在不同分支里，转屏会重建这个视图；`selectedID` 由外层持有，
        // 首帧就落回同一张海报，不会先显示末尾克隆再滚走。
        _currentID = State(initialValue: initial?.id)
        _pageIndex = State(initialValue: PopularHeroCarousel.initialPage(
            selectedID: initial?.id, in: items.map(\.id)
        ))
        _continuousIndex = State(initialValue: 0)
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
                // 标题不能裁：横屏紧凑档海报低，倒影会画进标题槽上半部，
                // 裁掉就会出现一条硬切边。倒影在海报层、标题在其上，不会遮住文字。
                ZStack {
                    if let current { heading(current) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        // 转屏/分屏切换时版式变了（吸附单元、间距、海报宽都变），items 没变，
        // 上面的 onChange 不会触发；这里按 currentID 把封面重新落到同一张，
        // 保证封面与标题/简介/播放始终是同一番。
        .onChange(of: coverFlowMode) { _, _ in restoreSelection() }
        .onChange(of: size) { _, _ in restoreSelection() }
        .onChange(of: isScrolling) { _, scrolling in
            guard !scrolling else { return }
            settleIfOnClone()
        }
        .onChange(of: pageIndex) { _, newValue in
            guard let newValue, pages.indices.contains(newValue) else { return }
            currentID = pages[newValue].posterID
            selectedID = currentID
            lastPageChangeAt = Date()
            recenterIfNeeded(landed: newValue)
        }
        .onChange(of: isHeroActive) { _, active in
            if active { lastPageChangeAt = Date() }
        }
        .onAppear { isPageVisible = true }
        .onDisappear { isPageVisible = false }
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
        .task(id: autoAdvanceKey) {
            await runAutoAdvance()
        }
        .onAppear {
            if pageIndex == nil, !items.isEmpty { pageIndex = firstRealPage }
            prefetchAhead()
        }
    }

    // MARK: - 卡片

    private func cover(size: CGSize) -> some View {
        let posterSize = CGSize(width: posterViewportWidth, height: size.height)
        let pixelSize = KazumiImageLoader.pixelSize(for: posterSize)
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
        // 倒影画在卡片下方，要进裁剪范围；左右仍按视口裁，横屏分栏不会压到货架。
        let reflectionSpace = artworks.map {
            PopularHeroCarousel.reflectionSpace(
                artworkHeight: PopularHeroCarousel.artworkHeight(
                    imageSize: $0.image?.size, width: layout.cardWidth, availableHeight: size.height
                ),
                slotHeight: size.height, showsReflection: !reduceMotion
            )
        }.max() ?? 0
        return ScrollView(.horizontal) {
            // 每页一个固定宽度的槽（= 一个步长），海报在槽内居中。
            // scrollTargetLayout 对槽对齐，吸附中心与海报宽高比、负间距都无关，每页都精确居中。
            LazyHStack(spacing: 0) {
                ForEach(pages) { page in
                    carouselCard(page, artworks: artworks, cardWidth: layout.cardWidth,
                                 step: layout.step, availableHeight: size.height,
                                 sideOffset: side, slotWidth: layout.slotWidth)
                        .zIndex(PopularHeroCarousel.zIndex(
                            index: page.pageIndex, continuousIndex: continuousIndex
                        ))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(readerPoster != nil)
        // 倒影画在卡片下方，要进裁剪范围；左右仍按视口裁，横屏分栏不会压到货架。
        .scrollClipDisabled()
        .contentMargins(.horizontal, layout.horizontalMargin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
        .scrollPosition(id: $pageIndex, anchor: .center)
        // 吸附和点击区域只有海报槽那么高；下面再接一段只用来显示倒影。
        .frame(
            width: size.width,
            height: size.height + (reflectionSpace.isFinite ? max(0, reflectionSpace) : 0),
            alignment: .top
        )
        .clipped()
        .onScrollGeometryChange(for: ScrollFocus.self) { geometry in
            ScrollFocus(
                visibleMidX: geometry.visibleRect.midX,
                contentInsetX: geometry.contentInsets.leading,
                cardWidth: layout.cardWidth,
                step: layout.step
            )
        } action: { _, focus in
            // 可见区中心正对第几页，只驱动卡片层级；标题仍只跟 pageIndex 走。
            continuousIndex = PopularHeroCarousel.continuousIndex(
                visibleMidX: focus.visibleMidX, contentInsetX: focus.contentInsetX,
                cardWidth: focus.cardWidth, step: focus.step
            )
            // 转屏/安全区变化后 ScrollView 留下的旧像素偏移在这里无声纠正。
            recentreIfNeeded(focus: focus)
        }
        .onScrollPhaseChange { _, phase, _ in
            // main 风格只维护 isScrolling；Cover Flow 距离只用于视觉，不参与落点确认。
            isScrolling = phase != .idle
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// 版式变化后 ScrollView 保留的是旧像素偏移。停稳且当前页偏离视口中心超过容差时，
    /// 无声落回当前页；`scrollPosition(id:)` 对相同 id 不会重滚，所以先清空下一轮再落回。
    private func recentreIfNeeded(focus: ScrollFocus) {
        guard let page = pageIndex, !isScrolling, readerPoster == nil else { return }
        let error = PopularHeroCarousel.centeringErrorX(
            pageIndex: page, visibleMidX: focus.visibleMidX, contentInsetX: focus.contentInsetX,
            cardWidth: focus.cardWidth, step: focus.step
        )
        guard abs(error) > PopularHeroCarousel.recentreTolerance else { return }
        landSilently(on: page)
    }

    private struct ScrollFocus: Equatable {
        let visibleMidX: CGFloat
        let contentInsetX: CGFloat
        let cardWidth: CGFloat
        let step: CGFloat
    }


    private func carouselCard(_ page: PopularHeroCarousel.Page, artworks: [PopularHeroArtwork],
                              cardWidth: CGFloat, step: CGFloat, availableHeight: CGFloat,
                              sideOffset: CGFloat, slotWidth: CGFloat) -> some View {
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
            focusAndOpen(page.pageIndex, poster: items[index])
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
        .accessibilityHidden(pageIndex != page.pageIndex)
        .accessibilityAdjustableAction { direction in
            guard readerPoster == nil else { return }
            switch direction {
            case .increment: move(by: 1)
            case .decrement: move(by: -1)
            @unknown default: break
            }
        }
        // 吸附槽：固定宽度 = step，高度 = 海报槽，海报在槽内居中。
        // 点击区只在海报本身（contentShape 已限定），槽的空白处不响应。
        .frame(width: slotWidth, height: artworkHeight)
    }

    /// 点封面时先以 `.snappy` 把当前页交给 `scrollPosition`，再按原有入口打开详情。
    private func focusAndOpen(_ page: Int, poster: PopularPoster) {
        guard readerPoster == nil else { return }
        if reduceMotion {
            pageIndex = page
        } else {
            withAnimation(.snappy(duration: 0.35)) { pageIndex = page }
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

    // MARK: - 循环分页（参考 main 的 Int 分页状态机）

    private var pages: [PopularHeroCarousel.Page] {
        PopularHeroCarousel.pages(for: items.map(\.id))
    }

    private var firstRealPage: Int { items.count > 1 ? 1 : 0 }

    private var current: PopularPoster? {
        items.first { $0.id == (currentID ?? items.first?.id) }
    }

    private func restoreSelection() {
        if let current {
            currentID = current.id
            selectedID = current.id
            // 封面与标题/简介/播放始终是同一张：版式或数据变化后按 currentID 反查页下标。
            let page = PopularHeroCarousel.realPage(of: current.id, in: items.map(\.id))
            if page != pageIndex || !pages.indices.contains(pageIndex ?? -1) {
                landSilently(on: page)
            }
        } else {
            // 数据刷新后旧 currentID 已失效：回第一张真页，和 main 的 onChange(items.first?.id) 对齐。
            currentID = items.first?.id
            selectedID = currentID
            pageIndex = items.isEmpty ? nil : firstRealPage
        }
    }

    /// 无声落到指定页。`scrollPosition(id:)` 对相同的 id 不会重新滚动，
    /// 所以已在该页的 id 上时先清空、下一轮再落回；期间偏移不变，不会看到跳动。
    private func landSilently(on page: Int?) {
        guard let page, pages.indices.contains(page) else {
            withTransaction(silentScrollTransaction) { pageIndex = nil }
            return
        }
        withTransaction(silentScrollTransaction) { pageIndex = nil }
        Task { @MainActor in
            withTransaction(silentScrollTransaction) { pageIndex = page }
        }
    }

    private var silentScrollTransaction: Transaction {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        if #available(iOS 18.0, *) {
            transaction.scrollPositionUpdatePreservesVelocity = true
        }
        return transaction
    }

    private func realPageIndex(for index: Int) -> Int? {
        guard items.count > 1 else { return nil }
        if index == 0 { return items.count }
        if index == pages.count - 1 { return 1 }
        return nil
    }

    private func settleIfOnClone() {
        guard let index = pageIndex, let real = realPageIndex(for: index) else { return }
        withTransaction(silentScrollTransaction) { pageIndex = real }
    }

    private func recenterIfNeeded(landed: Int) {
        guard items.count > 1 else { return }
        let target: Int?
        if landed == 0 {
            target = items.count
        } else if landed == pages.count - 1 {
            target = 1
        } else {
            target = nil
        }
        guard let target else { return }
        Task {
            for _ in 0..<40 {
                if pageIndex != landed { return }
                if !isScrolling { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard pageIndex == landed, !isScrolling else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard pageIndex == landed, !isScrolling else { return }
            withTransaction(silentScrollTransaction) { pageIndex = target }
        }
    }

    private func advanceCover() {
        guard items.count > 1 else { return }
        let from = pageIndex ?? firstRealPage
        if let real = realPageIndex(for: from) {
            withTransaction(silentScrollTransaction) { pageIndex = real }
            return
        }
        let next = from + 1
        guard pages.indices.contains(next) else { return }
        withAnimation(.easeInOut(duration: 0.55)) { pageIndex = next }
    }

    private func jump(to page: Int) {
        guard pages.indices.contains(page) else { return }
        withTransaction(silentScrollTransaction) {
            pageIndex = page
            continuousIndex = Double(page)
        }
    }

    private func move(by offset: Int) {
        guard items.count > 1, readerPoster == nil else { return }
        let base = pageIndex ?? firstRealPage
        let adjacent = base + offset
        if !reduceMotion, pages.indices.contains(adjacent) {
            // 读屏跨首尾也去相邻的克隆页，不反向扫过所有真页。
            withAnimation(.easeInOut(duration: 0.25)) { pageIndex = pages[adjacent].pageIndex }
        } else {
            let count = items.count
            let target = ((base - firstRealPage) + offset + count) % count + firstRealPage
            jump(to: target)
        }
    }

    // MARK: - 自动轮播与图片预取（参考 main）

    /// 页面前台可见、封面在屏内、App 活跃、未开简介、未开详情且未开减弱动态效果时才轮播。
    private var isHeroActive: Bool {
        isPageVisible && isCoverVisible && isAppActive && !reduceMotion && readerPoster == nil
            && router.selectedDestination == .popular && router.popularPath.isEmpty
    }

    private var canAutoAdvance: Bool {
        isHeroActive && !isScrolling
    }

    private var autoAdvanceKey: String {
        // isHeroActive 是 dev 对 main 的 isOnScreen/isAppActive 等暂停条件的合并：
        // 简介阅读、路由、Reduce Motion 变化时也要重启任务，关闭弹窗后才能续播。
        "\(pageIndex ?? -1)|\(isHeroActive)|\(isScrolling)"
    }

    private var nextPoster: PopularPoster? {
        let from = pageIndex ?? firstRealPage
        let next = from + 1
        guard pages.indices.contains(next) else { return nil }
        return items[pages[next].posterIndex]
    }

    private var isNextCoverReady: Bool {
        guard let next = nextPoster else { return false }
        return KazumiImageLoader.shared.cachedImage(
            for: next.imageURL, pixelSize: KazumiImageLoader.pixelSize(for: CGSize(width: posterViewportWidth, height: size.height))
        ) != nil
    }

    private func prefetchNextCover() {
        guard let next = nextPoster else { return }
        KazumiImageLoader.shared.prefetch(
            [next.imageURL],
            pixelSize: KazumiImageLoader.pixelSize(for: CGSize(width: posterViewportWidth, height: size.height))
        )
    }

    private func prefetchAhead() {
        guard items.count > 1 else { return }
        let from = pageIndex ?? firstRealPage
        var urls: [String] = []
        for step in 1...2 {
            let index = from + step
            guard pages.indices.contains(index) else { continue }
            urls.append(items[pages[index].posterIndex].imageURL)
        }
        guard !urls.isEmpty else { return }
        KazumiImageLoader.shared.prefetch(
            urls,
            pixelSize: KazumiImageLoader.pixelSize(for: CGSize(width: posterViewportWidth, height: size.height))
        )
    }

    private func runAutoAdvance() async {
        while canAutoAdvance, !Task.isCancelled {
            let remaining = max(0.3, 5 - Date().timeIntervalSince(lastPageChangeAt))
            try? await Task.sleep(for: .seconds(remaining))
            if Task.isCancelled || !canAutoAdvance { return }
            if isNextCoverReady {
                advanceCover()
                return
            }
            prefetchNextCover()
            try? await Task.sleep(for: .seconds(5))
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
