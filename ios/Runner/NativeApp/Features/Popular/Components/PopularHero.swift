import SwiftUI
import UIKit

struct PopularHero: View {
    let items: [PopularPoster]
    let size: CGSize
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
    @State private var settledPage: PageID?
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

    init(items: [PopularPoster], size: CGSize, initialImage: UIImage? = nil, selectedID: Binding<Int?>) {
        self.items = items
        self.size = size
        self.initialImage = initialImage
        _selectedID = selectedID
        let initial = items.first { $0.id == selectedID.wrappedValue } ?? items.first
        let initialPage = initial.map { PageID.original($0.id) }
        let pages = PopularHeroCarousel.pages(for: items.map(\.id))
        _scrollID = State(initialValue: initialPage)
        _continuousIndex = State(initialValue: Double(
            initialPage.flatMap { page in pages.firstIndex { $0.id == page } } ?? 0
        ))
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
                }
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
        .clipped()
        .onChange(of: items.map(\.id), initial: true) { _, _ in
            restoreSelection()
        }
        .onChange(of: scrollID) { oldID, newID in
            guard let newID, items.contains(where: { $0.id == newID.posterID }) else { return }
            if oldID?.posterID != newID.posterID { lastPageChangeAt = Date() }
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
        .task(id: cloneToSettle) {
            guard let clone = cloneToSettle else { return }
            // 仅在系统已落到克隆页后回跳，不在拖动或减速途中修正位置。
            await Task.yield()
            guard !Task.isCancelled, cloneToSettle == clone else { return }
            jump(to: .original(clone.posterID))
        }
    }

    // MARK: - 卡片

    private func cover(size: CGSize) -> some View {
        let pixelSize = KazumiImageLoader.pixelSize(for: size)
        let prefetch = PrefetchRequest(urls: upcomingURLs, pixelSize: pixelSize)
        let advance = nextAdvance(pixelSize: pixelSize)
        let keys = items.map { KazumiImageLoader.cacheKey(for: $0.imageURL) }
        let urls = Array(Set(keys.filter { !$0.isEmpty })).sorted()
        // 一张图只取一次快照；尺寸计算、画面和所有循环副本都使用同一份图。
        let artworks = keys.map { key in
            PopularHeroArtwork(image: coverImage(for: key, pixelSize: pixelSize), size: size)
        }
        return Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                if items.isEmpty {
                    PopularHeroArtwork(image: nil, size: size, isLoading: true)
                        .accessibilityHidden(true)
                } else if items.count == 1, let poster = items.first, let artwork = artworks.first {
                    coverButton(poster, artwork: artwork, position: 0)
                } else if size.width > 0, size.height > 0 {
                    carousel(size: size, artworks: artworks)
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
        let layout = PopularHeroCarousel.layout(
            in: size.width, imageSizes: artworks.map(\.image?.size), availableHeight: size.height
        )
        let cardWidth = layout.cardWidth
        let step = layout.step
        let horizontalMargin = layout.horizontalMargin
        let leadingCloneCount = PopularHeroCarousel.leadingCloneCount(itemCount: items.count)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: layout.spacing) {
                ForEach(pages.indices, id: \.self) { index in
                    let page = pages[index]
                    carouselCard(page, artworks: artworks, cardWidth: cardWidth, step: step,
                                 availableHeight: size.height, sideOffset: PopularHeroCarousel.isWideViewport(size.width)
                                 ? PopularHeroCarousel.sideOffset : 0)
                        .zIndex(PopularHeroCarousel.zIndex(index: index, continuousIndex: continuousIndex))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(readerPoster != nil)
        .scrollClipDisabled()
        .contentMargins(.horizontal, horizontalMargin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
        .scrollPosition(id: $scrollID, anchor: .center)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.x
        } action: { _, contentOffsetX in
            continuousIndex = PopularHeroCarousel.continuousIndex(
                contentOffsetX: contentOffsetX, step: step, leadingCloneCount: leadingCloneCount
            )
        }
        .onScrollPhaseChange { oldPhase, phase, context in
            scrollPhase = phase
            guard phase == .idle else { return }
            let offset = context.geometry.contentOffset.x
            if let index = PopularHeroCarousel.settledIndex(
                offsetFromStart: offset, step: step, count: pages.count,
                leadingCloneCount: leadingCloneCount
            ), pages.indices.contains(index) {
                settledPage = pages[index].id
                select(pages[index].id)
            }
            if oldPhase != .animating { lastPageChangeAt = Date() }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
    }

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
        .accessibilityHidden(scrollID != page.id)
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
                arrowEdge: .top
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

    private var cloneToSettle: PageID? {
        guard scrollPhase == .idle, let settledPage, settledPage == scrollID,
              settledPage.isClone, items.count > 1 else { return nil }
        return settledPage
    }

    private func jump(to page: PageID) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        transaction.scrollPositionUpdatePreservesVelocity = true
        withTransaction(transaction) {
            scrollID = page
            settledPage = page
            select(page)
            let pages = self.pages
            continuousIndex = Double(pages.firstIndex { $0.id == page } ?? 0)
        }
    }

    private func move(by offset: Int) {
        guard items.count > 1, readerPoster == nil else { return }
        let origin = scrollID ?? .original(items[currentIndex].id)
        let pages = self.pages
        guard let index = pages.firstIndex(where: { $0.id == origin }) else { return }
        let adjacent = index + offset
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
        guard isHeroActive, scrollPhase == .idle, items.count > 1,
              let scrollID, !scrollID.isClone else { return nil }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == scrollID }),
              pages.indices.contains(position + 1) else { return nil }
        let next = pages[position + 1]
        let url = items[next.posterIndex].imageURL
        guard !KazumiImageLoader.cacheKey(for: url).isEmpty else { return nil }
        return AdvanceRequest(page: next.id, url: url, pixelSize: pixelSize, startedAt: lastPageChangeAt)
    }

    private var upcomingURLs: [String] {
        guard items.count > 1, let scrollID else { return [] }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == scrollID }) else { return [] }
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
