import Observation
import SwiftUI
import UIKit

/// 过界位移只让封面图片重绘，正文与货架不逐帧重排。
@MainActor @Observable
final class PopularCoverPull {
    var scale: CGFloat = 1
}

struct PopularHero: View {
    let items: [PopularPoster]
    let coverSize: CGSize
    let cardWidth: CGFloat
    let isHorizontal: Bool
    let pull: PopularCoverPull
    let targetCardHeight: CGFloat?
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
    @State private var measuredInfoHeight: CGFloat = 0

    init(
        items: [PopularPoster], coverSize: CGSize, cardWidth: CGFloat, isHorizontal: Bool,
        pull: PopularCoverPull = PopularCoverPull(), targetCardHeight: CGFloat? = nil,
        selectedID: Binding<Int?>
    ) {
        self.items = items
        self.coverSize = coverSize
        self.cardWidth = cardWidth
        self.isHorizontal = isHorizontal
        self.pull = pull
        self.targetCardHeight = targetCardHeight
        _selectedID = selectedID
        let initial = items.first { $0.id == selectedID.wrappedValue } ?? items.first
        _scrollID = State(initialValue: initial.map { .original($0.id) })
    }

    /// 双栏模式下卡片到底：由整卡目标高度减去信息区实际高度，动态铺满左栏不留空白。
    private var effectiveCoverHeight: CGFloat {
        if let target = targetCardHeight, !isHorizontal, measuredInfoHeight > 0 {
            return max(160, target - measuredInfoHeight)
        }
        return coverSize.height
    }

    private var effectiveCoverSize: CGSize {
        CGSize(width: coverSize.width, height: effectiveCoverHeight)
    }

    /// 竖排（单列或双栏）卡片整高：有指定 targetCardHeight 则到底，否则沿用 coverSize.height。
    private var verticalCardHeight: CGFloat {
        targetCardHeight ?? coverSize.height
    }

    private var verticalCardSize: CGSize {
        CGSize(width: cardWidth, height: verticalCardHeight)
    }

    var body: some View {
        Group {
            if isHorizontal {
                // 横排模式（wideStack）保留原 HStack 布局。
                HStack(alignment: .center, spacing: 0) {
                    cover
                    if let current {
                        information(current)
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 112)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: cardWidth, alignment: .leading)
                .background(PopularColors.surface(for: colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                // 竖排模式：封面铺满整张卡片，条目信息叠在封面底部。
                ZStack(alignment: .bottomLeading) {
                    // 封面铺满整张卡片高度（不再裁到 effectiveCoverSize）。
                    coverFull
                    // 信息区叠在底部，配深色渐变遮罩与白色文字保证可读性，避免浅色模式下底角漏白边。
                    if let current {
                        information(current, overlaid: true)
                            .background(alignment: .bottom) {
                                LinearGradient(
                                    colors: [Color.black.opacity(0), Color.black.opacity(0.55), Color.black.opacity(0.84)],
                                    startPoint: .top, endPoint: .bottom
                                )
                                .frame(height: max(120, measuredInfoHeight * 2))
                                .allowsHitTesting(false)
                            }
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 112)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: cardWidth, height: verticalCardHeight, alignment: .bottomLeading)
                .background(PopularColors.surface(for: colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .onChange(of: items.map(\.id), initial: true) { _, _ in
            restoreSelection()
        }
        .onChange(of: scrollID) { oldID, newID in
            guard let newID, items.contains(where: { $0.id == newID.posterID }) else { return }
            if oldID?.posterID != newID.posterID { lastPageChangeAt = Date() }
            selectedID = newID.posterID
            prefetchAhead()
        }
        .onChange(of: coverPixelSize) { _, _ in prefetchAhead() }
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
        .task(id: nextAdvance) {
            guard let request = nextAdvance else { return }
            await autoAdvance(request)
        }
    }

    // MARK: - 卡片

    private var cover: some View {
        // 监听分页框本身在外层纵向滚动区中的可见性，而非某一张横向滑页。
        Color.clear
            .frame(width: effectiveCoverSize.width, height: effectiveCoverSize.height)
            .overlay {
                if items.isEmpty {
                    PopularCoverPlaceholder(isLoading: true)
                        .accessibilityHidden(true)
                } else if items.count == 1, let current {
                    coverButton(current)
                } else {
                    carousel
                }
            }
            // 封面底部（竖排）/ 右侧（横排）渐变叠层：从透明到 surface 色，
            // 让大封面自然过渡到信息区，增加深度和电影海报感。
            .overlay(alignment: isHorizontal ? .trailing : .bottom) {
                let surface = PopularColors.surface(for: colorScheme)
                if isHorizontal {
                    LinearGradient(
                        colors: [surface.opacity(0), surface.opacity(0.5), surface],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: effectiveCoverSize.width * 0.3)
                    .allowsHitTesting(false)
                } else {
                    LinearGradient(
                        colors: [surface.opacity(0), surface.opacity(0.55), surface],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: effectiveCoverSize.height * 0.28)
                    .allowsHitTesting(false)
                }
            }
            .clipped()
            .onScrollVisibilityChange(threshold: 0.01) { isCoverVisible = $0 }
    }

    /// 竖排叠加模式：封面铺满整张卡片高度，不带底部渐变（渐变由 information 背景提供）。
    private var coverFull: some View {
        Group {
            if items.isEmpty {
                PopularCoverPlaceholder(isLoading: true)
                    .frame(width: verticalCardSize.width, height: verticalCardSize.height)
                    .accessibilityHidden(true)
            } else if items.count == 1, let current {
                coverButton(current, size: verticalCardSize)
            } else {
                carouselFull(size: verticalCardSize)
            }
        }
        .frame(width: verticalCardSize.width, height: verticalCardSize.height)
        .clipped()
        .onScrollVisibilityChange(threshold: 0.01) { isCoverVisible = $0 }
    }

    private func carouselFull(size: CGSize) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    coverButton(page.poster, size: size)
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
            if phase == .idle && oldPhase != .animating {
                lastPageChangeAt = Date()
            }
        }
    }

    private var carousel: some View {
        ScrollView(.horizontal) {
            // 全部真页与两张克隆提前布局，进入下一页时不会在动画途中建视图。
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    coverButton(page.poster)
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

    private func coverButton(_ poster: PopularPoster, size: CGSize? = nil) -> some View {
        let imageSize = size ?? effectiveCoverSize
        return Button {
            openDetail(poster)
        } label: {
            PopularHeroImage(url: poster.imageURL, size: imageSize, pixelSize: coverPixelSize, pull: pull)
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

    private func information(_ poster: PopularPoster, overlaid: Bool = false) -> some View {
        let metadata = poster.metaLine
        let summary = poster.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryColor: Color = overlaid ? .white : PopularColors.primary(for: colorScheme)
        let secondaryColor: Color = overlaid ? .white.opacity(0.82) : PopularColors.secondary(for: colorScheme)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(poster.displayName)
                    .font(.title2.bold())
                    .foregroundStyle(primaryColor)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                // 右箭头暗示可点进详情。
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(secondaryColor)
            }
            .accessibilityHidden(true) // 封面按钮已读出片名。

            if metadata != nil || items.count > 1 {
                HStack(spacing: 8) {
                    if let metadata {
                        Text(metadata)
                            .font(.footnote)
                            .foregroundStyle(secondaryColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if items.count > 1 { pageDots(overlaid: overlaid) }
                }
                .padding(.top, 4)
            }

            if !summary.isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(secondaryColor)
                    .lineSpacing(2)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            measuredInfoHeight = height
        }
    }

    private func pageDots(overlaid: Bool) -> some View {
        let activeColor: Color = overlaid ? .white : PopularColors.primary(for: colorScheme)
        let inactiveColor: Color = overlaid
            ? .white.opacity(colorSchemeContrast == .increased ? 0.75 : 0.5)
            : PopularColors.secondary(for: colorScheme).opacity(colorSchemeContrast == .increased ? 0.75 : 0.55)
        return HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { index in
                let selected = index == currentIndex
                Capsule()
                    .fill(selected ? activeColor : inactiveColor)
                    .frame(width: selected ? 16 : 6, height: 6)
            }
        }
        .fixedSize()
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
            prefetchAhead()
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
            && router.selectedDestination == .popular && router.popularPath.isEmpty
    }

    private var coverPixelSize: Int {
        KazumiImageLoader.pixelSize(for: isHorizontal ? effectiveCoverSize : verticalCardSize)
    }

    private var nextAdvance: AdvanceRequest? {
        guard isHeroActive, scrollPhase == .idle, items.count > 1,
              let scrollID, !scrollID.isClone else { return nil }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == scrollID }),
              pages.indices.contains(position + 1) else { return nil }
        let next = pages[position + 1]
        guard !KazumiImageLoader.cacheKey(for: next.poster.imageURL).isEmpty else { return nil }
        return AdvanceRequest(page: next.id, url: next.poster.imageURL, pixelSize: coverPixelSize, startedAt: lastPageChangeAt)
    }

    private func prefetchAhead() {
        guard items.count > 1, let scrollID else { return }
        let pages = self.pages
        guard let position = pages.firstIndex(where: { $0.id == scrollID }) else { return }
        let urls = pages.dropFirst(position + 1).prefix(2).map(\.poster.imageURL)
        KazumiImageLoader.shared.prefetch(urls, pixelSize: coverPixelSize)
    }

    private func autoAdvance(_ request: AdvanceRequest) async {
        let remaining = max(0.3, 5 - Date().timeIntervalSince(request.startedAt))
        do {
            try await Task.sleep(for: .seconds(remaining))
            while !Task.isCancelled, nextAdvance == request {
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

/// 与其它封面共用加载器与缓存；只在首页定义 50% / 40% 的 fill 裁切。
private struct PopularHeroImage: View {
    let url: String
    let size: CGSize
    let pixelSize: Int
    let pull: PopularCoverPull

    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(url: String, size: CGSize, pixelSize: Int, pull: PopularCoverPull) {
        self.url = url
        self.size = size
        self.pixelSize = pixelSize
        self.pull = pull
        let loader = KazumiImageLoader.shared
        _image = State(initialValue: loader.cachedImage(for: url, pixelSize: pixelSize)
            ?? loader.cachedImage(for: url, pixelSize: 120))
    }

    var body: some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                if let image, image.size.width > 0, image.size.height > 0 {
                    let fill = max(size.width / image.size.width, size.height / image.size.height)
                    let width = image.size.width * fill
                    let height = image.size.height * fill
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: width, height: height)
                        // 水平居中；裁掉的纵向余量 40% 在顶部、60% 在底部。
                        .position(x: size.width / 2, y: height / 2 - (height - size.height) * 0.4)
                } else {
                    PopularCoverPlaceholder(isLoading: false)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: pixelSize) {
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
