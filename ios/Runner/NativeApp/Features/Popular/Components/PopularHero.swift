import Observation
import SwiftUI
import UIKit

/// 过界位移只让封面图片重绘，正文与货架不逐帧重排。
@MainActor @Observable
final class PopularCoverPull {
    var scale: CGFloat = 1
}

struct PopularHero: View {
    enum Arrangement: Equatable {
        case portrait, horizontal
        case fixedVertical(height: CGFloat)
    }

    let items: [PopularPoster]
    let coverSize: CGSize
    let cardWidth: CGFloat
    let arrangement: Arrangement
    let pull: PopularCoverPull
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
    var initialImage: UIImage?

    init(
        items: [PopularPoster], coverSize: CGSize, cardWidth: CGFloat, arrangement: Arrangement,
        pull: PopularCoverPull = PopularCoverPull(), initialImage: UIImage? = nil,
        selectedID: Binding<Int?>
    ) {
        self.items = items
        self.coverSize = coverSize
        self.cardWidth = cardWidth
        self.arrangement = arrangement
        self.pull = pull
        self.initialImage = initialImage
        _selectedID = selectedID
        let initial = items.first { $0.id == selectedID.wrappedValue } ?? items.first
        _scrollID = State(initialValue: initial.map { .original($0.id) })
    }

    var body: some View {
        Group {
            switch arrangement {
            case .horizontal:
                HStack(alignment: .center, spacing: 0) {
                    cover(size: coverSize)
                        .overlay(alignment: .trailing) {
                            let surface = PopularColors.surface(for: colorScheme)
                            LinearGradient(
                                colors: [surface.opacity(0), surface.opacity(0.5), surface],
                                startPoint: .leading, endPoint: .trailing
                            )
                            .frame(width: coverSize.width * 0.3)
                            .allowsHitTesting(false)
                        }
                    informationPanel(overlaid: false)
                }
                .frame(width: cardWidth, alignment: .leading)
                .background(PopularColors.surface(for: colorScheme))

            case .portrait:
                // 回到 b7b4f55c 的竖屏尺寸：信息叠在封面上，不参与整卡高度。
                // coverSize.height 已包含旧信息区的 112pt 预算，加载/字号变化都不改变卡高。
                ZStack(alignment: .bottomLeading) {
                    cover(size: coverSize)
                        .environment(\.colorScheme, .dark) // 骨架与缺图占位落在深底上。

                    // 唯一的底部渐变：宽度等于整张卡，底边到不透明黑，
                    // 不受文字 16pt 内边距影响；透明覆盖不拦截封面按钮和横滑分页。
                    LinearGradient(
                        colors: [.black.opacity(0), .black.opacity(0.55), .black],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(width: cardWidth, height: max(120, coverSize.height * 0.45), alignment: .bottom)
                    .frame(width: cardWidth, height: coverSize.height, alignment: .bottom)
                    .allowsHitTesting(false)

                    informationPanel(overlaid: true)
                        .allowsHitTesting(false)
                }
                .frame(width: cardWidth, height: coverSize.height, alignment: .bottomLeading)
                .background(Color.black)

            case .fixedVertical(let height):
                ZStack(alignment: .bottomLeading) {
                    cover(size: CGSize(width: cardWidth, height: height))
                    // 矮竖屏只在这里恢复 HEAD 的信息区内嵌渐变：随文字宽度铺开、底部对齐；
                    // portrait 不叠第二层，它只用上面那一层全卡宽渐变。
                    informationPanel(overlaid: true)
                        .background {
                            if let current {
                                GeometryReader { info in
                                    LinearGradient(
                                        colors: [.black.opacity(0), .black.opacity(0.55), .black.opacity(0.84)],
                                        startPoint: .top, endPoint: .bottom
                                    )
                                    .frame(height: max(120, info.size.height * 2))
                                    .frame(height: info.size.height, alignment: .bottom)
                                }
                                .allowsHitTesting(false)
                            }
                        }
                }
                .frame(width: cardWidth, height: height, alignment: .bottomLeading)
                .background(PopularColors.surface(for: colorScheme))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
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
                    PopularCoverPlaceholder(isLoading: true)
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
                pull: pull, initialImage: initialImage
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

    private func informationPanel(overlaid: Bool) -> some View {
        // 横排是独立信息区；portrait 的渐变在 body 里按全卡宽绘制，这里不再叠背景。
        Group {
            if let current {
                information(current, overlaid: overlaid)
            } else {
                // 112pt 是旧信息区加载时的最小高度，不是有标题和简介时的行高。
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 112)
                    .accessibilityHidden(true)
            }
        }
    }

    private func information(_ poster: PopularPoster, overlaid: Bool) -> some View {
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

/// 与其它封面共用加载器与缓存；只在首页定义 50% / 40% 的 fill 裁切。
private struct PopularHeroImage: View {
    let url: String
    let size: CGSize
    let pixelSize: Int
    let pull: PopularCoverPull
    let initialImage: UIImage?

    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 生产路径：首帧直接用内存缓存；`initialImage` 只给不触网的布局测试用。
    init(url: String, size: CGSize, pixelSize: Int, pull: PopularCoverPull, initialImage: UIImage? = nil) {
        self.url = url
        self.size = size
        self.pixelSize = pixelSize
        self.pull = pull
        self.initialImage = initialImage
        let loader = KazumiImageLoader.shared
        let cached = initialImage
            ?? loader.cachedImage(for: url, pixelSize: pixelSize)
            ?? loader.cachedImage(for: url, pixelSize: 120)
        _image = State(initialValue: cached)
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
