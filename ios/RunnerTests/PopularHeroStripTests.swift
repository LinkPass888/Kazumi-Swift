import Foundation
import Testing
@testable import Runner

struct PopularHeroStripTests {
    private let viewport = CGSize(width: 320, height: 252)
    private let images = [CGSize(width: 640, height: 160), CGSize(width: 100, height: 240),
                          CGSize(width: 240, height: 240)]

    private var strip: PopularHeroStrip {
        PopularHeroStrip(viewport: viewport, artworkSizes: images.map {
            PopularHeroStrip.fittedSize(imageSize: $0, in: viewport)
        })
    }

    @Test("横图满宽、竖图完整居中；混合宽度在整页与滑动途中都相接")
    func fittedEdgesMeetDuringPaging() throws {
        let wide = try #require(strip.placements(at: 1).first { $0.trackPage == 1 })
        #expect(wide.frame == CGRect(x: 0, y: 86, width: 320, height: 80))
        let portrait = try #require(strip.placements(at: 2).first { $0.trackPage == 2 })
        #expect(portrait.frame == CGRect(x: 110, y: 6, width: 100, height: 240))
        for step in 0...32 {
            let placements = strip.placements(at: CGFloat(step) / 8)
            for (left, right) in zip(placements, placements.dropFirst()) {
                #expect(abs(left.frame.maxX - right.frame.minX) < 0.0001)
                #expect(abs(right.frame.midX - left.frame.midX - (left.frame.width + right.frame.width) / 2) < 0.0001)
            }
        }
        let halfway = strip.placements(at: 2.5)
        #expect(halfway.first { $0.trackPage == 2 }?.frame.midX == 75)
        #expect(halfway.first { $0.trackPage == 3 }?.frame.midX == 245)
    }

    @Test("两端混合宽度的克隆归位前后保留整条可见图带和副本 ID")
    func mixedWidthSeam() {
        #expect(strip.recenteredPage(near: 0) == 3)
        #expect(strip.recenteredPage(near: 4) == 1)
        #expect(strip.recenteredPage(near: 2) == nil)
        for page in [CGFloat(-0.125), 0, 0.125, 3.875, 4, 4.125] {
            let cloneSide = strip.placements(at: page)
            let landing = strip.recenteredPage(near: page) ?? page
            let originalSide = strip.placements(at: landing)
            #expect(abs(landing - page) == 3)
            #expect(!cloneSide.isEmpty)
            #expect(cloneSide.map(\.id) == originalSide.map(\.id))
            #expect(cloneSide.map(\.posterIndex) == originalSide.map(\.posterIndex))
            #expect(cloneSide.map(\.frame) == originalSide.map(\.frame))
        }
    }

    @Test("特别窄的双海报重复超过一圈后仍填满可见宽度，副本互不重叠")
    func multipleVisibleLaps() throws {
        let strip = PopularHeroStrip(viewport: viewport, artworkSizes: [CGSize(width: 24, height: 240),
                                                                         CGSize(width: 40, height: 240)])
        for page in [CGFloat(0), 0.5, 1, 2, 2.5, 3] {
            let placements = strip.placements(at: page)
            let first = try #require(placements.first)
            let last = try #require(placements.last)
            #expect(placements.count > 4)
            #expect(Set(placements.map(\.id)).count == placements.count)
            #expect(first.frame.minX <= 0)
            #expect(last.frame.maxX >= viewport.width)
            for (left, right) in zip(placements, placements.dropFirst()) {
                #expect(left.frame.maxX == right.frame.minX)
                #expect(left.posterIndex != right.posterIndex)
            }
        }
    }

    @Test("相邻可见按钮拥有各自的图像热区，留白不会归到当前页")
    func neighboringHitOwnership() {
        let ids = [123, 456, 789]
        func owners(x: CGFloat, y: CGFloat, page: CGFloat) -> [Int] {
            strip.placements(at: page).filter { $0.frame.contains(CGPoint(x: x, y: y)) }
                .map { ids[$0.posterIndex] }
        }
        // 两边仍在当前原生分页槽内，但不属于中间的竖图按钮。
        #expect(owners(x: 35, y: 126, page: 2) == [123])
        #expect(owners(x: 160, y: 126, page: 2) == [456])
        #expect(owners(x: 285, y: 126, page: 2) == [789])
        #expect(owners(x: 35, y: 24, page: 2).isEmpty)
        #expect(owners(x: 124, y: 126, page: 2.5) == [456])
        #expect(owners(x: 126, y: 126, page: 2.5) == [789])
        // 第一张全宽图从右侧露出时，克隆和真页前后的点按归属一样。
        #expect(owners(x: 301, y: 126, page: 0) == [123])
        #expect(owners(x: 301, y: 126, page: 3) == [123])
    }
}
