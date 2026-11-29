import SwiftUI
import UIKit

struct PopularHero: View {
    let items: [PopularPoster]
    let size: CGSize
    @Binding var selectedID: Int?

    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var scrollID: PageID?
    @State private var isPageVisible = false
    @State private var isCoverVisible = false
    @State private var scrollPhase: ScrollPhase = .idle
    // 保留本页原有的前台检测，避免切后台后继续轮播。
    @State private var isAppActive = UIApplication.shared.applicationState == .active
    @State private var lastPageChangeAt = Date()

    /// 测试注入同步图片用；生产视图不传，仍走 KazumiImageLoader。
    private let initialImage: UIImage?
    @State private var presentedInformation: PopularPoster?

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
                ZStack(alignment: .leading) {
                    if let current { heading(current) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                ZStack(alignment: .leading) {
                    if let current { details(current, tier: tier) }
                }
                .clipped()
                ZStack(alignment: .trailing) {
                    if let current { actions(current) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PopularColors.surface(for: colorScheme))
        }
        .sheet(item: $presentedInformation) { poster in
            PopularHeroFullInformation(poster: poster)
        }
        .onChange(of: items.map(\.id), initial: true) { _, _ in
            restoreSelection()
        }
        .onChange(of: scrollID) { oldID, newID in
            guard let newID, items.contains(where: { $0.id == newID.posterID }) else { return }
            if oldID?.posterID != newID.posterID { lastPageChangeAt = Date() }
            selectedID = newID.posterID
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
            // 等横滑或自动动画停稳，再将克隆页无动画挪回它对应的真页。
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled, cloneToSettle == clone else { return }
            jump(to: .original(clone.posterID))
        }
    }

    // MARK: - 卡片

    private func cover(size: CGSize) -> some View {
        let pixelSize = KazumiImageLoader.pixelSize(for: size)
        let prefetch = PrefetchRequest(urls: upcomingURLs, pixelSize: pixelSize)
        let advance = nextAdvance(pixelSize: pixelSize)
        return Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                if items.isEmpty {
                    PopularHeroArtwork(image: nil, size: size, isLoading: true)
                        .accessibilityHidden(true)
                } else if items.count == 1, let current {
                    coverButton(current, size: size)
                } else {
                    carousel(size: size)
                }
            }
            .clipped()
            .onScrollVisibilityChange(threshold: 0.01) { isCoverVisible = $0 }
            .onChange(of: prefetch, initial: true) { _, request in
                guard !request.urls.isEmpty else { return }
                KazumiImageLoader.shared.prefetch(request.urls, pixelSize: request.pixelSize)
            }
            .task(id: advance) {
                if let advance { await autoAdvance(advance) }
            }
    }

    private func carousel(size: CGSize) -> some View {
        ScrollView(.horizontal) {
            // 全部真页与两张克隆提前布局，进入下一页时不会在动画途中建视图。
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    coverButton(page.poster, size: size)
                        // 保留系统滚动容器的横扫，只让当前封面成为读屏停靠点。
                        .accessibilityHidden(page.id != (scrollID ?? .original(items[currentIndex].id)))
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: move(by: 1)
                            case .decrement: move(by: -1)
                            @unknown default: break
                            }
                        }
                        .id(page.id)
                }
            }
            .scrollTargetLayout()
        }
        .frame(width: size.width, height: size.height)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrollID)
        .onScrollPhaseChange { oldPhase, phase in
            scrollPhase = phase
            // 手指按着、横滑或惯性滚动时停计时；放手重新等五秒。
            if phase == .idle && oldPhase != .animating {
                lastPageChangeAt = Date()
            }
        }
    }

    private func coverButton(_ poster: PopularPoster, size: CGSize) -> some View {
        Button {
            openDetail(poster)
        } label: {
            PopularHeroImage(
                url: poster.imageURL, size: size,
                pixelSize: KazumiImageLoader.pixelSize(for: size),
                initialImage: initialImage
            )
                .id(KazumiImageLoader.cacheKey(for: poster.imageURL))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(poster.displayName)
        .accessibilityValue(pageDescription)
        .accessibilityHint("打开详情")
    }

    private func openDetail(_ poster: PopularPoster) {
        // 大封面沿用普通推入；货架的小海报继续使用各自的缩放 ID。
        router.push(.bangumiInfo(bangumiID: poster.id, zoom: false))
    }

    private func heading(_ poster: PopularPoster) -> some View {
        ViewThatFits(in: .vertical) {
            if !dynamicTypeSize.isAccessibilitySize {
                heading(poster, lines: 2)
            }
            heading(poster, lines: 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func heading(_ poster: PopularPoster, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                presentedInformation = poster
            } label: {
                HStack(spacing: 5) {
                    Text(poster.displayName)
                        .font(.title3.bold())
                        .lineLimit(lines)
                        .truncationMode(.tail)
                    Image(systemName: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(PopularColors.secondary(for: colorScheme))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(poster.displayName)
            .accessibilityHint("查看完整简介与条目信息")
            Group {
                if poster.rating > 0, poster.rating.isFinite {
                    Text(poster.rating, format: .number.precision(.fractionLength(1)))
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .accessibilityLabel(Text("评分 \(poster.rating, format: .number.precision(.fractionLength(1)))"))
                } else {
                    Text("暂无评分")
                        .font(.footnote)
                        .foregroundStyle(PopularColors.secondary(for: colorScheme))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: 64, alignment: .trailing) // 评分栏不能占掉标题的宽度。
        }
        .foregroundStyle(PopularColors.primary(for: colorScheme))
    }

    @ViewBuilder
    private func details(_ poster: PopularPoster, tier: PopularHeroTier) -> some View {
        if tier != .compact {
            ViewThatFits(in: .vertical) {
                switch tier {
                case .compact:
                    EmptyView()
                case .regular:
                    detailText(poster, lines: 3, showMetadata: false)
                    detailText(poster, lines: 1, showMetadata: false)
                case .expanded:
                    detailText(poster, lines: nil, showMetadata: true)
                    detailText(poster, lines: 6, showMetadata: true)
                    detailText(poster, lines: 2, showMetadata: true)
                    detailText(poster, lines: 0, showMetadata: true)
                }
                Color.clear.frame(height: 0)
            }
            .padding(.horizontal, 16)
        }
    }

    private func detailText(_ poster: PopularPoster, lines: Int?, showMetadata: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if showMetadata, let metadata = poster.heroMetadata {
                Text(metadata)
                    .font(.footnote)
            }
            if lines != 0, !poster.heroSummary.isEmpty {
                Text(poster.heroSummary)
                    .font(.subheadline)
                    .lineLimit(lines)
                    .truncationMode(.tail)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(PopularColors.secondary(for: colorScheme))
    }

    private func actions(_ current: PopularPoster) -> some View {
        HStack(spacing: 8) {
            if items.count > 1 { pageDots }
            Spacer(minLength: 0)
            PopularHeroPlayButton(poster: current)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var pageDots: some View {
        let activeColor = PopularColors.primary(for: colorScheme)
        let inactiveColor = PopularColors.secondary(for: colorScheme)
            .opacity(colorSchemeContrast == .increased ? 0.75 : 0.55)
        return HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { index in
                let selected = index == currentIndex
                Capsule()
                    .fill(selected ? activeColor : inactiveColor)
                    .frame(width: selected ? 16 : 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }

    private var pageDescription: Text {
        let position = currentIndex + 1
        // 新增的读屏文案在本页内提供简繁两种，沿用应用已选的语言。
        if PopularCopy.usesTraditionalChinese(locale) {
            return Text("第 \(position) 張，共 \(items.count) 張")
        }
        return Text("第 \(position) 张，共 \(items.count) 张")
    }

    // MARK: - 循环分页

    private enum PageID: Hashable {
        case leadingClone(Int)
        case original(Int)
        case trailingClone(Int)

        var posterID: Int {
            switch self {
            case .leadingClone(let id), .original(let id), .trailingClone(let id): id
            }
        }

        var isClone: Bool {
            if case .original = self { return false }
            return true
        }
    }

    private struct Page: Identifiable {
        let id: PageID
        let poster: PopularPoster
    }

    private var pages: [Page] {
        let originals = items.map { Page(id: .original($0.id), poster: $0) }
        guard let first = items.first, let last = items.last, items.count > 1 else { return originals }
        return [Page(id: .leadingClone(last.id), poster: last)] + originals
            + [Page(id: .trailingClone(first.id), poster: first)]
    }

    private var currentIndex: Int {
        let id = scrollID?.posterID ?? selectedID
        return items.firstIndex { $0.id == id } ?? 0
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
        }
    }

    private var cloneToSettle: PageID? {
        guard scrollPhase == .idle, let scrollID, scrollID.isClone, items.count > 1 else { return nil }
        return scrollID
    }

    private func jump(to page: PageID) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        transaction.scrollPositionUpdatePreservesVelocity = true
        withTransaction(transaction) { scrollID = page }
    }

    private func move(by offset: Int) {
        guard items.count > 1 else { return }
        let target = (currentIndex + offset + items.count) % items.count
        let id = PageID.original(items[target].id)
        if reduceMotion {
            jump(to: id)
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { scrollID = id }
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
            && presentedInformation == nil && router.selectedDestination == .popular && router.popularPath.isEmpty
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
        guard !KazumiImageLoader.cacheKey(for: next.poster.imageURL).isEmpty else { return nil }
        return AdvanceRequest(page: next.id, url: next.poster.imageURL, pixelSize: pixelSize, startedAt: lastPageChangeAt)
    }

    private var upcomingURLs: [String] {
        guard items.count > 1, let scrollID else { return [] }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == scrollID }) else { return [] }
        return pages.dropFirst(position + 1).prefix(2).map(\.poster.imageURL)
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

/// 与其它封面共用加载器与缓存，显示时保留海报原始比例。
private struct PopularHeroImage: View {
    let url: String
    let size: CGSize
    let pixelSize: Int
    let initialImage: UIImage?

    @State private var image: UIImage?

    /// 生产路径：首帧直接用内存缓存；`initialImage` 只给不触网的布局测试用。
    init(url: String, size: CGSize, pixelSize: Int, initialImage: UIImage? = nil) {
        self.url = url
        self.size = size
        self.pixelSize = pixelSize
        self.initialImage = initialImage
        if let initialImage {
            _image = State(initialValue: initialImage)
        } else if KazumiImageLoader.cacheKey(for: url).isEmpty {
            _image = State(initialValue: nil)
        } else {
            let loader = KazumiImageLoader.shared
            _image = State(initialValue: loader.cachedImage(for: url, pixelSize: pixelSize)
                           ?? loader.cachedImage(for: url, pixelSize: 120))
        }
    }

    var body: some View {
        PopularHeroArtwork(image: image, size: size)
            .accessibilityHidden(true)
            .task(id: pixelSize) {
                if initialImage != nil { return }
                guard !KazumiImageLoader.cacheKey(for: url).isEmpty else { return }
                let loader = KazumiImageLoader.shared
                if let cached = loader.cachedImage(for: url, pixelSize: pixelSize) {
                    image = cached
                    return
                }
                _ = await loader.load(url, pixelSize: pixelSize)
                guard !Task.isCancelled, let cached = loader.cachedImage(for: url, pixelSize: pixelSize) else { return }
                image = cached
            }
    }
}

/// 同一原始宽高比适用于缓存图、网络图和离线渲染测试。
struct PopularHeroArtwork: View {
    let image: UIImage?
    let size: CGSize
    var isLoading = false

    var body: some View {
        let insetHeight = size.height - min(12, size.height * 0.2)
        return ZStack {
            if let image, image.size.width > 0, image.size.height > 0 {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
                    .frame(width: size.width, height: insetHeight)
            } else {
                let insetWidth = size.width - min(24, size.width * 0.2)
                PopularCoverPlaceholder(isLoading: isLoading)
                    .frame(width: min(insetWidth, insetHeight * 2 / 3), height: insetHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

private extension PopularPoster {
    var heroSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    // 评分已独立显示。复用榜单元信息已有的年份、集数格式和本地化。
    var heroMetadata: String? {
        var copy = self
        copy.rating = 0
        return copy.metaLine
    }
}

private struct PopularHeroFullInformation: View {
    let poster: PopularPoster
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(poster.displayName)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let metadata = poster.metaLine {
                        Text(metadata).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !poster.heroSummary.isEmpty {
                        Text(poster.heroSummary)
                            .font(.body)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle("条目信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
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
