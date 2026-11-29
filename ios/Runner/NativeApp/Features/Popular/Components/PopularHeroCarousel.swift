import SwiftUI

/// 居中卡片＋两侧各露一截邻卡：实际按钮宽度、滚动留边和间隔共用同一组尺寸。
enum PopularHeroCarousel {
    static let inset: CGFloat = 18
    static let spacing: CGFloat = 12

    static func cardWidth(in viewportWidth: CGFloat) -> CGFloat {
        max(0, viewportWidth - 2 * inset)
    }

    /// 图片在卡片内等比完整显示；横图铺到卡宽，竖图按高度收窄并居中。
    static func fittedSize(imageSize: CGSize?, in cardSize: CGSize) -> CGSize {
        let height = cardSize.height - min(12, cardSize.height * 0.2)
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            let scale = min(cardSize.width / imageSize.width, height / imageSize.height)
            return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        }
        let width = cardSize.width - min(24, cardSize.width * 0.2)
        return CGSize(width: min(width, height * 2 / 3), height: height)
    }

    static func settledIndex(offsetFromStart: CGFloat, viewportWidth: CGFloat, count: Int) -> Int? {
        guard count > 0, offsetFromStart.isFinite else { return nil }
        let stride = cardWidth(in: viewportWidth) + spacing
        let index = (offsetFromStart / stride).rounded()
        return Int(max(0, min(CGFloat(count - 1), index)))
    }

    static func transition(reduceMotion: Bool) -> ScrollTransitionConfiguration {
        reduceMotion ? .identity : .interactive(timingCurve: .linear).threshold(.centered)
    }

    static func artworkScale(isCentered: Bool, reduceMotion: Bool) -> CGFloat {
        isCentered || reduceMotion ? 1 : 0.94
    }

    static func cardOpacity(isCentered: Bool, reduceMotion: Bool) -> Double {
        isCentered || reduceMotion ? 1 : 0.82
    }

    enum PageID: Hashable {
        case leadingClone(Int)
        case original(Int)
        case trailingClone(Int)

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
        // 两端各两张：内侧克隆落页时，外侧还有一张可露出的真实卡面。
        let leading = originals.suffix(2).map { Page(id: .leadingClone($0.id.posterID), posterIndex: $0.posterIndex) }
        let trailing = originals.prefix(2).map { Page(id: .trailingClone($0.id.posterID), posterIndex: $0.posterIndex) }
        return leading + originals + trailing
    }
}

/// 只缩放照片、保留整张卡片表面，邻卡露出的 6pt 不会随缩放消失。
struct PopularHeroArtworkCard: View {
    let artwork: PopularHeroArtwork
    let cardWidth: CGFloat
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        artwork.fittedArtwork(cardWidth: cardWidth)
            .scrollTransition(PopularHeroCarousel.transition(reduceMotion: reduceMotion), axis: .horizontal) { content, phase in
                content.scaleEffect(
                    PopularHeroCarousel.artworkScale(isCentered: phase.isIdentity, reduceMotion: reduceMotion)
                )
            }
            .frame(width: cardWidth, height: artwork.size.height)
            .background {
                PopularHeroArtwork.outline
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12))
            }
            .clipShape(PopularHeroArtwork.outline)
            .contentShape(.interaction, PopularHeroArtwork.outline)
    }
}
