import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroCarouselTests {
    private typealias C = PopularHeroCarousel

    @Test("真实海报按自身比例定卡宽，滚动步长与吸附索引一致")
    func imageGeometry() {
        #expect(C.itemSpacing < 0)
        #expect(C.maxRotation == 52)
        #expect(C.maxDistance == 1.5)
        #expect(C.perspective == 0.55)
        let sizes = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        for viewport: CGFloat in [242, 320, 358, 390, 568, 744] {
            for height: CGFloat in [160, 240, 380] {
                let w = C.cardWidth(in: viewport, imageSizes: sizes.map { Optional($0) }, availableHeight: height)
                #expect(w >= 0)
                #expect(w <= viewport * 0.72 + 0.001)
                let step = C.itemStep(cardWidth: w)
                #expect(step > 0)
                #expect(step <= w)
                for size in sizes {
                    let h = C.artworkHeight(imageSize: size, width: w, availableHeight: height)
                    #expect(abs(w * size.height - h * size.width) < 0.001)
                    #expect(h <= height)
                }
                for page in 0..<7 {
                    let offset = CGFloat(page) * step
                    #expect(C.settledIndex(offsetFromStart: offset, step: step, count: 7) == page)
                }
            }
        }
        #expect(C.cardWidth(in: 0, imageSizes: [], availableHeight: 100) == 0)
        #expect(C.settledIndex(offsetFromStart: .infinity, step: 100, count: 5) == nil)
        #expect(C.settledIndex(offsetFromStart: 0, step: 0, count: 5) == nil)
    }

    @Test("连续距离驱动倾角、缩放、收拢与透明度；减弱动态时退化为静止")
    func coverFlowTracksContinuousDistance() {
        let identity = C.identity
        for i in 0...150 {
            let distance = CGFloat(i) / 100
            let right = C.transform(distance: distance, reduceMotion: false)
            let left = C.transform(distance: -distance, reduceMotion: false)
            let scale = 1 - min(1, distance) * C.sideScale
            let opacity = 1 - Double(min(1, distance / C.maxDistance)) * C.sideOpacity

            #expect(abs(right.angle + Double(min(1, distance)) * C.maxRotation) < 1e-9)
            #expect(abs(left.angle - Double(min(1, distance)) * C.maxRotation) < 1e-9)
            #expect(abs(right.scale - scale) < 1e-9)
            #expect(abs(left.scale - scale) < 1e-9)
            #expect(abs(right.xOffset + distance * C.sideOffset) < 1e-9)
            #expect(abs(left.xOffset - distance * C.sideOffset) < 1e-9)
            #expect(abs(right.opacity - opacity) < 1e-9)
            #expect(abs(left.opacity - opacity) < 1e-9)
            #expect(abs(right.angle) <= C.maxRotation)
            #expect(right.opacity >= 0.55 - 1e-9 && right.opacity <= 1)

            #expect(C.transform(distance: distance, reduceMotion: true) == identity)
            #expect(C.transform(distance: -distance, reduceMotion: true) == identity)
        }

        let center = C.transform(distance: 0, reduceMotion: false)
        #expect(center == identity)
        #expect(abs(C.transform(distance: 1, reduceMotion: false).angle + C.maxRotation) < 1e-9)
        #expect(abs(C.transform(distance: 1, reduceMotion: false).scale - 0.82) < 1e-9)
        #expect(abs(C.transform(distance: 1, reduceMotion: false).xOffset + C.sideOffset) < 1e-9)
        // 超出 ±1.5 步长后角度、缩放和透明度都不再继续变化。
        #expect(C.transform(distance: 9, reduceMotion: false) == C.transform(
            distance: C.maxDistance, reduceMotion: false
        ))
        #expect(C.transform(distance: -9, reduceMotion: false) == C.transform(
            distance: -C.maxDistance, reduceMotion: false
        ))
    }

    @Test("滚动视口的浮点索引决定卡片层级，中心卡始终最上层")
    func depthFollowsContinuousIndex() {
        let continuous = 2.3
        let center = C.zIndex(index: 2, continuousIndex: continuous)
        let right = C.zIndex(index: 3, continuousIndex: continuous)
        let left = C.zIndex(index: 1, continuousIndex: continuous)
        #expect(center > right && center > left)
        #expect(right > left)
        #expect(C.zIndex(index: 2, continuousIndex: 2) == 0)
        #expect(C.zIndex(index: 1, continuousIndex: 2) == -1)
    }

    @Test("封面中心到视口中心的距离按步长归一化并夹在 ±1.5")
    func normalizedDistanceUsesStepAndClamps() {
        #expect(C.normalizedDistance(centerX: 200, viewportCenter: 100, step: 100) == 1)
        #expect(C.normalizedDistance(centerX: 0, viewportCenter: 100, step: 100) == -1)
        #expect(C.normalizedDistance(centerX: 999, viewportCenter: 100, step: 100) == C.maxDistance)
        #expect(C.normalizedDistance(centerX: -999, viewportCenter: 100, step: 100) == -C.maxDistance)
        #expect(C.normalizedDistance(centerX: 200, viewportCenter: 100, step: 0) == 0)
        #expect(C.normalizedDistance(centerX: .nan, viewportCenter: 100, step: 100) == 0)
    }

    @Test("两个克隆缓冲保证首尾两侧番剧相同", arguments: [2, 3, 4, 5])
    func loop(count: Int) throws {
        let ids = Array(1...count), pages = C.pages(for: ids)
        #expect(C.pages(for: []).isEmpty)
        #expect(C.pages(for: [42]).map(\.id) == [.original(42)])
        #expect(Set(pages.map(\.id)).count == pages.count)
        #expect(pages.map { ids[$0.posterIndex] } == pages.map(\.id.posterID))
        for id in [C.PageID.leadingClone(count), C.PageID.trailingClone(1)] {
            let i = try #require(pages.firstIndex { $0.id == id })
            let j = try #require(pages.firstIndex { $0.id == .original(id.posterID) })
            #expect(pages[i-1...i+1].map(\.id.posterID) == pages[j-1...j+1].map(\.id.posterID))
        }
    }
}