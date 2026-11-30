import SwiftUI

/// 所有尺寸都以真实绘制的海报边缘计算，不存在比图更宽的“卡片”。
enum PopularHeroCarousel {
    static let imageGap: CGFloat = 18
    static let revealFraction: CGFloat = 0.25
    static let coordinateSpace = "PopularHeroCarousel.viewport"
    private static let placeholderAspect: CGFloat = 2.0 / 3.0

    private static func heightLimit(_ h: CGFloat) -> CGFloat { max(0, h - min(12, h * 0.2)) }

    static func cardWidth(in viewport: CGFloat, imageSizes: [CGSize?], availableHeight: CGFloat) -> CGFloat {
        let h = heightLimit(availableHeight)
        let maxWidth = max(0, (viewport - 2 * imageGap) / (1 + 2 * revealFraction))
        let aspects = imageSizes.map { size -> CGFloat in
            guard let size, size.width > 0, size.height > 0 else { return placeholderAspect }
            return size.width / size.height
        }
        return min(maxWidth, h * (aspects.min() ?? placeholderAspect))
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

    /// 图受高度限制时只收窄中间这扇窗口；两边保持页底，不让更远的海报漏出来。
    static func aperture(in viewport: CGFloat, cardWidth: CGFloat) -> CGFloat {
        min(max(0, viewport), cardWidth * (1 + 2 * revealFraction) + 2 * imageGap)
    }

    static func settledIndex(offsetFromStart: CGFloat, cardWidth: CGFloat, count: Int) -> Int? {
        guard count > 0, cardWidth > 0, offsetFromStart.isFinite else { return nil }
        let page = (offsetFromStart / (cardWidth + imageGap)).rounded()
        return Int(max(0, min(CGFloat(count - 1), page)))
    }

    static func pageOpacity(distance: CGFloat, cardWidth: CGFloat, reduceMotion: Bool) -> Double {
        guard !reduceMotion, cardWidth > 0, distance.isFinite else { return 1 }
        let progress = min(1, abs(distance) / (cardWidth + imageGap))
        return 1 - 0.35 * Double(progress)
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
        let leading = originals.suffix(2).map { Page(id: .leadingClone($0.id.posterID), posterIndex: $0.posterIndex) }
        let trailing = originals.prefix(2).map { Page(id: .trailingClone($0.id.posterID), posterIndex: $0.posterIndex) }
        return leading + originals + trailing
    }
}

/// 空间渐隐只画一次，固定在视口的两端。中间整张海报始终不受这层遮罩影响。
struct PopularHeroWindow: ViewModifier {
    let width: CGFloat
    let height: CGFloat
    let cardWidth: CGFloat

    func body(content: Content) -> some View {
        let edge = width > 0 ? min(0.5, cardWidth * PopularHeroCarousel.revealFraction / width) : 0
        content
            .frame(width: width, height: height)
            .clipped()
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .white, location: edge),
                    .init(color: .white, location: 1 - edge), .init(color: .clear, location: 1)
                ], startPoint: .leading, endPoint: .trailing)
            }
            .coordinateSpace(.named(PopularHeroCarousel.coordinateSpace))
    }
}

struct PopularHeroArtworkCard: View {
    let artwork: PopularHeroArtwork
    let width: CGFloat
    let height: CGFloat
    let viewportWidth: CGFloat
    let reduceMotion: Bool

    var body: some View {
        artwork.renderedArtwork(width: width, height: height)
            .visualEffect { [viewportWidth, width, reduceMotion] content, proxy in
                let x = proxy.frame(in: .named(PopularHeroCarousel.coordinateSpace)).midX
                return content.opacity(PopularHeroCarousel.pageOpacity(
                    distance: x - viewportWidth / 2, cardWidth: width, reduceMotion: reduceMotion
                ))
            }
            .contentShape(.interaction, PopularHeroArtwork.outline)
    }
}
