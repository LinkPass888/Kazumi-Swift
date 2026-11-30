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
    @State private var settledPage: PageID?
    @State private var loadedImages: [String: UIImage] = [:]
    @State private var isPageVisible = false
    @State private var isCoverVisible = false
    @State private var scrollPhase: ScrollPhase = .idle
    // 保留本页原有的前台检测，避免切后台后继续轮播。
    @State private var isAppActive = UIApplication.shared.applicationState == .active
    @State private var lastPageChangeAt = Date()

    /// 测试注入同步图片用；生产视图不传，仍走 KazumiImageLoader。
    private let initialImage: UIImage?

    init(items: [PopularPoster], size: CGSize, initialImage: UIImage? = nil, selectedID: Binding<Int?>) {
        self.items = items
        self.size = size
        self.initialImage = initialImage
        _selectedID = selectedID
        let initial = items.first { $0.id == selectedID.wrappedValue } ?? items.first
        _scrollID = State(initialValue: initial.map { .original($0.id) })
    }

    var body: some View {
        GeometryReader { card in
            let tier = PopularHeroTier(height: card.size.height)
            PopularHeroLayout(size: card.size) {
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
            .clipped()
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
        let cardWidth = PopularHeroCarousel.cardWidth(in: size.width)
        let cardSize = CGSize(width: cardWidth, height: size.height)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: PopularHeroCarousel.spacing) {
                ForEach(pages) { page in
                    carouselCard(page, artworks: artworks, cardSize: cardSize)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, PopularHeroCarousel.inset)
        }
        .frame(width: size.width, height: size.height)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
        .scrollPosition(id: $scrollID, anchor: .center)
        .onScrollPhaseChange { oldPhase, phase, context in
            scrollPhase = phase
            guard phase == .idle else { return }
            let offset = context.geometry.contentOffset.x + context.geometry.contentInsets.leading
            if let index = PopularHeroCarousel.settledIndex(
                offsetFromStart: offset, viewportWidth: size.width, count: pages.count
            ), pages.indices.contains(index) {
                settledPage = pages[index].id
                select(pages[index].id)
            }
            if oldPhase != .animating { lastPageChangeAt = Date() }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func carouselCard(_ page: PopularHeroCarousel.Page, artworks: [PopularHeroArtwork],
                              cardSize: CGSize) -> some View {
        let index = page.posterIndex
        return Button {
            openDetail(items[index])
        } label: {
            PopularHeroArtworkCard(
                artwork: artworks[index], cardWidth: cardSize.width, reduceMotion: reduceMotion
            )
            .opacity(PopularHeroCarousel.cardOpacity(
                isCentered: scrollID == page.id, reduceMotion: reduceMotion
            ))
        }
        .buttonStyle(.plain)
        .id(page.id)
        .accessibilityLabel(items[index].displayName)
        .accessibilityValue(pageDescription(position: index + 1))
        .accessibilityHint("打开详情")
        .accessibilityHidden(scrollID != page.id)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(by: 1)
            case .decrement: move(by: -1)
            @unknown default: break
            }
        }
        .frame(width: cardSize.width, height: cardSize.height)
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
        let summary = poster.heroSummary
        if tier != .compact, !summary.isEmpty {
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
            .padding(.horizontal, 16)
        }
    }

    private func detailText(_ summary: String, lines: Int?) -> some View {
        Text(summary)
            .font(.system(size: summarySize))
            .lineLimit(lines)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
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
        }
    }

    private func move(by offset: Int) {
        guard items.count > 1 else { return }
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
        isPageVisible && isCoverVisible && isAppActive && !reduceMotion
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
        return Group {
            if let image, image.size.width > 0, image.size.height > 0 {
                Image(uiImage: image).resizable()
            } else {
                PopularCoverPlaceholder(isLoading: isLoading)
            }
        }
        .frame(width: fit.width, height: fit.height)
        .clipShape(Self.outline)
    }
}

private extension PopularPoster {
    var heroSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }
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
