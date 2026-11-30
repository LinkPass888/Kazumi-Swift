import SwiftUI
import Foundation

/// 推荐区首屏的横向 Cover Flow。
///
/// 这里只放纯计算和单张封面的视觉，滚动容器在 `PopularHero` 里：
/// 连续距离同时驱动 3D 倾角、缩放、横向收拢和透明度，所以拖动过程中不会
/// 等到 `scrollID` 变了才跳变。尺寸仍以图片本身的宽高比计算，不裁切海报。
enum PopularHeroCarousel {
    /// 两侧邻卡向中心堆叠的负间距。窄屏保留 Cover Flow 观感；宽屏为了让两侧
    /// 邻卡整张可见，使用正间距把卡片完整排在视口里。
    static let itemSpacing: CGFloat = -24
    static let wideItemSpacing: CGFloat = 18
    /// 偏离一个完整步长时的最大倾角。
    static let maxRotation: Double = 52
    /// 偏离中心一个步长时缩到 0.82。
    static let sideScale: CGFloat = 0.18
    /// 偏离中心一个步长时向中间收拢 14pt。
    static let sideOffset: CGFloat = 14
    /// 归一化距离只计算到 ±1.5 个步长。
    static let maxDistance: CGFloat = 1.5
    /// 最远端再降低 45% 的不透明度，且随拖动连续变化。
    static let sideOpacity: Double = 0.45
    /// 吸附后的中心卡即使有亚像素/步长误差也必须完全平放。
    static let centerDeadZone: CGFloat = 0.08
    /// 离开死区后在这段距离内平滑拉到原来的连续曲线。
    static let centerBlendWidth: CGFloat = 0.25
    static let perspective: CGFloat = 0.55
    static let reflectionGap: CGFloat = 8
    /// 与 PopularScreen.FeedLayout.wideThreshold 一致：超过它按宽屏完整展示两侧。
    static let wideViewportThreshold: CGFloat = 700
    /// 宽屏上两侧邻卡完整显示时，和视口边缘保留的最小内边距。
    static let wideEdgeInset: CGFloat = 12
    private static let narrowCardFraction: CGFloat = 0.60
    private static let wideCardFraction: CGFloat = 0.72
    private static let placeholderAspect: CGFloat = 2.0 / 3.0
    /// pages(for:) 的首尾克隆缓冲数量，只有一个原始条目时不加缓冲。
    static let maximumCloneBuffer = 2

    static func leadingCloneCount(itemCount: Int) -> Int {
        itemCount > 1 ? maximumCloneBuffer : 0
    }

    private static func heightLimit(_ h: CGFloat) -> CGFloat { max(0, h - min(12, h * 0.2)) }

    static func isWideViewport(_ viewport: CGFloat) -> Bool {
        viewport >= wideViewportThreshold
    }

    static func spacing(in viewport: CGFloat) -> CGFloat {
        isWideViewport(viewport) ? wideItemSpacing : itemSpacing
    }

    static func cardWidth(in viewport: CGFloat, imageSizes: [CGSize?], availableHeight: CGFloat) -> CGFloat {
        let h = heightLimit(availableHeight)
        let aspects = imageSizes.map { size -> CGFloat in
            guard let size, size.width > 0, size.height > 0 else { return placeholderAspect }
            return size.width / size.height
        }
        let naturalWidth = h * (aspects.min() ?? placeholderAspect)
        if !isWideViewport(viewport) {
            // 竖屏/窄视口：中心卡只占 60% 且邻卡紧挨中心。缩放后的邻卡外缘
            // = step + 0.82*w/2，只需 >= W/2 就能一路铺到屏幕边缘被自然裁切。
            return min(max(0, viewport * narrowCardFraction), naturalWidth)
        }
        // 宽屏：两侧邻卡用正间距排开。最外侧（第二层）邻卡外缘到中心 =
        // 2 * step + scaledCardWidth/2 = 2*(cardWidth + wideItemSpacing) + 0.82*cardWidth/2
        // = 2.41*cardWidth + 2*wideItemSpacing。
        // 要 <= viewport/2 - wideEdgeInset，因此 cardWidth 上限直接除以系数 2.41。
        let spacing = wideItemSpacing
        let projectedWidthCoefficient: CGFloat = 2 + (1 - sideScale) / 2
        let fullNeighborWidth = (viewport / 2 - wideEdgeInset - 2 * spacing) / projectedWidthCoefficient
        let fractionWidth = viewport * wideCardFraction
        return min(max(0, fullNeighborWidth), fractionWidth, naturalWidth)
    }

    struct Layout {
        let cardWidth: CGFloat
        let spacing: CGFloat
        let step: CGFloat
        let horizontalMargin: CGFloat

        /// 邻卡中心与视口中心的距离。
        var neighborCenterDistance: CGFloat { step }

        /// 第 offset 层邻卡朝外的边缘到视口中心的距离；大于 viewport/2 就是自然越屏。
        func neighborOuterEdgeDistance(stepCount: Int = 1, scale: CGFloat = 1,
                                       xOffset: CGFloat = 0) -> CGFloat {
            CGFloat(stepCount) * step + xOffset + cardWidth * scale / 2
        }
    }

    static func layout(in viewport: CGFloat, imageSizes: [CGSize?], availableHeight: CGFloat) -> Layout {
        let cardWidth = Self.cardWidth(in: viewport, imageSizes: imageSizes, availableHeight: availableHeight)
        let spacing = Self.spacing(in: viewport)
        return Layout(
            cardWidth: cardWidth,
            spacing: spacing,
            step: itemStep(cardWidth: cardWidth, spacing: spacing),
            horizontalMargin: max(0, (viewport - cardWidth) / 2)
        )
    }

    static func artworkHeight(imageSize: CGSize?, width: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let h = heightLimit(availableHeight)
        guard let imageSize, imageSize.width > 0, imageSize.height > 0 else {
            return min(h, width / placeholderAspect)
        }
        return min(h, width * imageSize.height / imageSize.width)
    }

    static func fittedSize(imageSize: CGSize?, in cardSize: CGSize) -> CGSize {
        let h = heightLimit(cardSize.height)
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            let scale = min(cardSize.width / imageSize.width, h / imageSize.height)
            return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        }
        let w = cardSize.width - min(24, cardSize.width * 0.2)
        return CGSize(width: min(w, h * placeholderAspect), height: h)
    }

    /// 一个吸附步长。负间距让两侧封面压进中心封面下方，但仍至少前进 1pt，
    /// 避免极小窗口里出现零步长或反向步长。
    static func itemStep(cardWidth: CGFloat, spacing: CGFloat = itemSpacing) -> CGFloat {
        max(1, cardWidth + spacing)
    }

    /// 把封面中心到滚动视口中心的距离归一化为「偏离几个步长」。
    static func normalizedDistance(centerX: CGFloat, viewportCenter: CGFloat, step: CGFloat) -> CGFloat {
        guard step > 0, centerX.isFinite, viewportCenter.isFinite else { return 0 }
        let distance = (centerX - viewportCenter) / step
        guard distance.isFinite else { return 0 }
        return min(maxDistance, max(-maxDistance, distance))
    }

    struct CoverTransform: Equatable {
        var angle: Double
        var scale: CGFloat
        var xOffset: CGFloat
        var opacity: Double
    }

    static let identity = CoverTransform(angle: 0, scale: 1, xOffset: 0, opacity: 1)

    /// 指南的连续 3D 变换。`distance` 已经按步长归一化并夹在 ±1.5；
    /// 旋转/缩放在 ±1 个步长处封顶（倾角最多 52°），横向收拢与淡出继续到 ±1.5。
    ///
    /// 居中死区内四项全部是 identity：吸附后中心卡不会因为负间距、contentMargins
    /// 或不同图片宽度造成的小数残差而倾斜。超过死区后在 blend 宽度内用 smoothstep
    /// 连续接入原曲线，边界值和斜率都连续，不会硬切。
    static func transform(distance: CGFloat, reduceMotion: Bool,
                          sideOffset: CGFloat = PopularHeroCarousel.sideOffset) -> CoverTransform {
        guard !reduceMotion, distance.isFinite else { return identity }
        let clamped = min(maxDistance, max(-maxDistance, distance))
        let amount = min(1, max(0, (abs(clamped) - centerDeadZone) / centerBlendWidth))
        guard amount > 0 else { return identity }
        let weight = amount * amount * (3 - 2 * amount)
        let turning = min(1, max(-1, clamped))
        let fade = min(1, abs(clamped) / maxDistance)
        let raw = CoverTransform(
            angle: -Double(turning) * maxRotation,
            scale: 1 - min(1, abs(clamped)) * sideScale,
            xOffset: -clamped * sideOffset,
            opacity: 1 - Double(fade) * sideOpacity
        )
        return CoverTransform(
            angle: raw.angle * weight,
            scale: 1 - (1 - raw.scale) * weight,
            xOffset: raw.xOffset * weight,
            opacity: 1 - (1 - raw.opacity) * weight
        )
    }

    /// 卡片在 page 数组中的下标。contentOffset=0 是第一张 original 居中，
    /// 在它前面还有 leadingCloneCount 张 clone，所以要加回这段前缀。
    /// 这样 continuousIndex 才能和 ForEach 的 index、zIndex 同坐标系。
    static func pageIndex(contentOffsetX: CGFloat, step: CGFloat, leadingCloneCount: Int) -> Double {
        guard step > 0, contentOffsetX.isFinite else { return Double(leadingCloneCount) }
        return Double(contentOffsetX / step) + Double(leadingCloneCount)
    }

    static func continuousIndex(contentOffsetX: CGFloat, step: CGFloat, leadingCloneCount: Int) -> Double {
        pageIndex(contentOffsetX: contentOffsetX, step: step, leadingCloneCount: leadingCloneCount)
    }

    /// 返回的是 pages 数组下标；首尾 clone 也能被认出并触发回跳。
    static func settledIndex(offsetFromStart: CGFloat, step: CGFloat, count: Int,
                             leadingCloneCount: Int) -> Int? {
        guard count > 0, step > 0, offsetFromStart.isFinite else { return nil }
        let page = (offsetFromStart / step).rounded() + CGFloat(leadingCloneCount)
        return Int(max(0, min(CGFloat(count - 1), page)))
    }

    /// 外部层级：越接近当前连续索引，zIndex 越高。`.visualEffect` 内不能调用
    /// `.zIndex`，所以只能由卡片外层根据滚动的浮点索引来排。
    static func zIndex(index: Int, continuousIndex: Double) -> Double {
        -abs(Double(index) - continuousIndex)
    }

    enum PageID: Hashable {
        case leadingClone(Int), original(Int), trailingClone(Int)
        var posterID: Int {
            switch self {
            case .leadingClone(let id), .original(let id), .trailingClone(let id): id
            }
        }
        var isClone: Bool { self != .original(posterID) }
    }

    struct Page: Identifiable {
        let id: PageID
        let posterIndex: Int
    }

    static func pages(for ids: [Int]) -> [Page] {
        let originals = ids.enumerated().map { Page(id: .original($0.element), posterIndex: $0.offset) }
        guard originals.count > 1 else { return originals }
        let cloneCount = min(maximumCloneBuffer, originals.count)
        let leading = originals.suffix(cloneCount).map {
            Page(id: .leadingClone($0.id.posterID), posterIndex: $0.posterIndex)
        }
        let trailing = originals.prefix(cloneCount).map {
            Page(id: .trailingClone($0.id.posterID), posterIndex: $0.posterIndex)
        }
        return leading + originals + trailing
    }
}

/// 一张会随滚动连续 3D 倾倒、缩放、淡出的真实海报。
/// 镜像倒影在卡片内部完成，外层 ScrollView 用 `.scrollClipDisabled()` 放行。
struct PopularHeroArtworkCard: View {
    let artwork: PopularHeroArtwork
    let width: CGFloat
    let height: CGFloat
    let step: CGFloat
    /// 邻卡 xOffset 朝中心收拢会缩短可见外缘；窄屏设为 0 才能贴到物理边缘。
    let sideOffset: CGFloat
    let reduceMotion: Bool

    var body: some View {
        surface
            .overlay(alignment: .bottom) {
                if !reduceMotion {
                    reflection
                }
            }
            .frame(width: width, height: height)
            .visualEffect { [step, reduceMotion] content, proxy in
                let frame = proxy.frame(in: .scrollView(axis: .horizontal))
                let bounds = proxy.bounds(of: .scrollView(axis: .horizontal)) ?? .zero
                let distance = PopularHeroCarousel.normalizedDistance(
                    centerX: frame.midX,
                    viewportCenter: bounds.width / 2,
                    step: step
                )
                let transform = PopularHeroCarousel.transform(
                    distance: distance, reduceMotion: reduceMotion, sideOffset: sideOffset
                )
                return content
                    .scaleEffect(transform.scale)
                    .rotation3DEffect(
                        .degrees(transform.angle),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: PopularHeroCarousel.perspective
                    )
                    .offset(x: transform.xOffset)
                    .opacity(transform.opacity)
            }
            .contentShape(.interaction, PopularHeroArtwork.outline)
    }

    private var surface: some View {
        artwork.renderedArtwork(width: width, height: height)
    }

    /// 指南里的经典倒影：垂直翻转副本、向下让出一个间隙，再只在靠近海报的
    /// 半张里用渐变遮罩淡出；倒影不参与点击和读屏。
    private var reflection: some View {
        artwork.renderedArtwork(width: width, height: height)
            .scaleEffect(y: -1)
            .mask {
                LinearGradient(
                    colors: [.black.opacity(0.35), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
            .offset(y: height + PopularHeroCarousel.reflectionGap)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
