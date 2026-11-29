import Foundation

/// 原生每页等宽；展示坐标按实际海报宽度首尾相接，不参与系统吸附。
struct PopularHeroStrip {
    struct Placement: Identifiable {
        let id: Int
        let posterIndex: Int
        let trackPage: Int
        /// 相对于轮播视口的实际画面和按钮范围，不含等宽分页槽位。
        let frame: CGRect
    }

    let viewport: CGSize
    private let sizes: [CGSize]
    private let edges: [CGFloat]
    private let lapWidth: CGFloat

    init(viewport: CGSize, artworkSizes: [CGSize]) {
        self.viewport = viewport
        sizes = artworkSizes
        var edges: [CGFloat] = []
        var width: CGFloat = 0
        for size in artworkSizes {
            edges.append(width)
            width += size.width
        }
        self.edges = edges
        lapWidth = width
    }

    static func fittedSize(imageSize: CGSize?, in viewport: CGSize) -> CGSize {
        let height = viewport.height - min(12, viewport.height * 0.2)
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            let scale = min(viewport.width / imageSize.width, height / imageSize.height)
            return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        }
        let width = viewport.width - min(24, viewport.width * 0.2)
        return CGSize(width: min(width, height * 2 / 3), height: height)
    }

    /// 克隆即将归位时，同时准备另一端等价的可见图带。
    func recenteredPage(near trackPage: CGFloat) -> CGFloat? {
        let count = CGFloat(sizes.count)
        guard count > 1 else { return nil }
        if abs(trackPage) < 0.5 { return trackPage + count }
        if abs(trackPage - (count + 1)) < 0.5 { return trackPage - count }
        return nil
    }

    /// 轨道第 0 页是末张的克隆，第 1 页才是第一张真页。图带则无限重复，
    /// 因此从任一克隆跳回真页时，左右两边露出的内容也还在原位。
    func placements(at trackPage: CGFloat) -> [Placement] {
        guard viewport.width > 0, viewport.height > 0, !sizes.isEmpty,
              lapWidth.isFinite, lapWidth > 0, trackPage.isFinite else { return [] }
        let page = trackPage - 1
        let lower = Int(page.rounded(.down))
        let first = slot(lower)
        let next = slot(lower + 1)
        let fraction = page - CGFloat(lower)
        let center = first.midX + fraction * (next.midX - first.midX)
        let left = center - viewport.width / 2
        let right = left + viewport.width

        func placement(_ slot: Slot, at index: Int) -> Placement {
            // 同一可见副本在回跳一整圈前后保持相同 ID（包括读屏焦点）。
            let relative = (CGFloat(index) - page) / CGFloat(sizes.count)
            let relativeLap = Int((relative + 0.5).rounded(.down))
            return Placement(id: relativeLap * sizes.count + slot.posterIndex,
                             posterIndex: slot.posterIndex, trackPage: index + 1,
                             frame: CGRect(x: slot.minX - left, y: (viewport.height - slot.size.height) / 2,
                                           width: slot.size.width, height: slot.size.height))
        }

        var leading: [Placement] = []
        var index = lower - 1
        while true {
            let candidate = slot(index)
            if candidate.maxX <= left { break }
            if candidate.minX < right, candidate.size.width > 0 {
                leading.append(placement(candidate, at: index))
            }
            index -= 1
        }

        var result = Array(leading.reversed())
        index = lower
        while true {
            let candidate = slot(index)
            if candidate.minX >= right { break }
            if candidate.maxX > left, candidate.size.width > 0 {
                result.append(placement(candidate, at: index))
            }
            index += 1
        }
        return result
    }

    private struct Slot {
        let posterIndex: Int
        let minX: CGFloat
        let size: CGSize
        var maxX: CGFloat { minX + size.width }
        var midX: CGFloat { minX + size.width / 2 }
    }

    private func slot(_ index: Int) -> Slot {
        let remainder = index % sizes.count
        let posterIndex = remainder < 0 ? remainder + sizes.count : remainder
        let lap = (index - posterIndex) / sizes.count
        let minX = CGFloat(lap) * lapWidth + edges[posterIndex]
        return Slot(posterIndex: posterIndex, minX: minX, size: sizes[posterIndex])
    }
}
