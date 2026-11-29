import SwiftUI

/// 这里的高度是整个轮播卡片实际拿到的高度，不是屏幕高度或海报高度。
enum PopularHeroTier: Equatable {
    case compact, regular, expanded

    init(height: CGFloat) {
        if height < 400 { self = .compact }
        else if height < 560 { self = .regular }
        else { self = .expanded }
    }
}

/// 四个槽位依次是海报、标题与评分、可退让的详情、播放与页码。
/// 先量核心信息的自然高度，再让详情按剩余高度挑选可放下的版本；海报得到余量。
struct PopularHeroLayout: Layout {
    let size: CGSize

    struct Heights: Equatable {
        var artwork: CGFloat
        var heading: CGFloat
        var details: CGFloat
        var actions: CGFloat
    }

    static func allocate(height: CGFloat, heading: CGFloat, actions: CGFloat,
                         details: (CGFloat) -> CGFloat) -> Heights {
        // 短窗仍给海报留一点空间；在正常窗口尽量保留一块可辨认的海报。
        let usableHeight = max(0, height)
        let minimumArtwork = min(44, usableHeight * 0.2, max(min(1, usableHeight), usableHeight - actions))
        let actionHeight = min(actions, usableHeight - minimumArtwork)
        let remaining = usableHeight - actionHeight
        let headingHeight = min(heading, remaining - minimumArtwork)
        let contentBudget = remaining - headingHeight
        let preferredArtwork = min(200, usableHeight * 0.4)
        let detailsBudget = max(0, contentBudget - max(minimumArtwork, preferredArtwork))
        let detailsHeight = min(detailsBudget, details(detailsBudget))
        let artCap: CGFloat = 380
        return Heights(artwork: min(artCap, contentBudget - detailsHeight), heading: headingHeight,
                       details: detailsHeight, actions: actionHeight)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 4 else { return }
        let natural = ProposedViewSize(width: bounds.width, height: nil)
        let heights = Self.allocate(
            height: bounds.height,
            heading: subviews[1].sizeThatFits(natural).height,
            actions: subviews[3].sizeThatFits(natural).height
        ) { budget in
            guard budget > 0 else { return 0 }
            return subviews[2].sizeThatFits(.init(width: bounds.width, height: budget)).height
        }

        // 有上限的海报之后紧跟信息；多出来的空间留在海报上方，而不是把信息拆散。
        let used = heights.artwork + heights.heading + heights.details + heights.actions
        var y = bounds.minY + max(0, bounds.height - used) / 2
        for (view, height) in zip(subviews, [heights.artwork, heights.heading, heights.details, heights.actions]) {
            view.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top,
                       proposal: .init(width: bounds.width, height: height))
            y += height
        }
    }
}
