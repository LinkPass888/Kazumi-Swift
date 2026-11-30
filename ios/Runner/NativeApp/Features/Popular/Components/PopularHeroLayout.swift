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
///
/// 海报和标题都从卡片顶边开始排，播放区锚在底边。海报按“标题槽的稳定预算”分配，
/// 不按当前这一条标题实际占几行分配，所以轮播切到单行/双行题名时封面大小不变、
/// 标题首行也不上移；多出来的一行只向下挤简介。播放区始终优先保留。
struct PopularHeroLayout: Layout {
    let size: CGSize
    /// 标题槽预算；通常是当前字号下两行标题加元数据的高度。
    let headingReserve: CGFloat?
    let detailsReserve: CGFloat

    init(size: CGSize, headingReserve: CGFloat? = nil, detailsReserve: CGFloat = 0) {
        self.size = size
        self.headingReserve = headingReserve
        self.detailsReserve = detailsReserve
    }

    /// 在档位边界逐点让出空间，避免窗口只长 1pt 时，封面反而骤缩一整行或三行。
    static func summaryReserve(height: CGFloat, lineHeight: CGFloat) -> CGFloat {
        let threeLines = 3 * max(0, lineHeight)
        return min(threeLines, max(0, height - 399)) + min(threeLines, max(0, height - 559))
    }

    struct Heights: Equatable {
        var artwork: CGFloat
        var heading: CGFloat
        var details: CGFloat
        var actions: CGFloat
    }

    static func allocate(height: CGFloat, heading: CGFloat, headingReserve: CGFloat? = nil,
                         detailsReserve: CGFloat = 0, actions: CGFloat,
                         details: (CGFloat) -> CGFloat = { $0 }) -> Heights {
        let usableHeight = max(0, height)
        let minimumArtwork = min(44, usableHeight * 0.2, max(min(1, usableHeight), usableHeight - actions))
        let actionHeight = min(max(0, actions), usableHeight - minimumArtwork)
        let remaining = usableHeight - actionHeight

        // 封面只认标题槽预算，不认这一条标题实际用了 1 行还是 2 行。
        let stableHeading = min(max(0, headingReserve ?? heading), remaining - minimumArtwork)
        let contentBudget = remaining - stableHeading
        let preferredArtwork = min(200, usableHeight * 0.4)
        let detailsBudget = max(0, contentBudget - max(minimumArtwork, preferredArtwork))
        let plannedDetails = min(detailsBudget, max(0, detailsReserve))
        let artwork = min(380, max(minimumArtwork, contentBudget - plannedDetails))

        // 实际标题可以占用标题预算内的空间；必须超出时先压标题槽，播放区不动。
        let headingHeight = min(max(0, heading), max(0, remaining - artwork))
        let detailsAvailable = max(0, remaining - artwork - headingHeight)
        // 让出整个可用带：ViewThatFits 会按更宽的槽选更多行，简介自然填满到播放区，
        // 空简介时详情视图本身为零高，不会在这里造出灰色占位块。
        let detailsHeight = detailsAvailable
        return Heights(artwork: artwork, heading: headingHeight, details: detailsHeight,
                       actions: actionHeight)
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
            headingReserve: headingReserve,
            detailsReserve: detailsReserve,
            actions: subviews[3].sizeThatFits(natural).height
        ) { budget in
            guard budget > 0 else { return 0 }
            return subviews[2].sizeThatFits(.init(width: bounds.width, height: budget)).height
        }

        // 海报与标题从顶边锚定；多一行标题只会把详情往下推并压缩其可用高度。
        var y = bounds.minY
        subviews[0].place(
            at: CGPoint(x: bounds.midX, y: y), anchor: .top,
            proposal: .init(width: bounds.width, height: heights.artwork)
        )
        y += heights.artwork

        subviews[1].place(
            at: CGPoint(x: bounds.midX, y: y), anchor: .top,
            proposal: .init(width: bounds.width, height: heights.heading)
        )
        y += heights.heading

        subviews[2].place(
            at: CGPoint(x: bounds.midX, y: y), anchor: .top,
            proposal: .init(width: bounds.width, height: heights.details)
        )

        // 播放区从底边向上锚定，短窗和 Dynamic Type 下都不会被简介或标题挤走。
        subviews[3].place(
            at: CGPoint(x: bounds.midX, y: bounds.maxY), anchor: .bottom,
            proposal: .init(width: bounds.width, height: heights.actions)
        )
    }
}
