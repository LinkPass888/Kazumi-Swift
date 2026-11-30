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
        #expect(C.centerDeadZone == 0.08)
        #expect(C.centerBlendWidth == 0.25)
        #expect(C.perspective == 0.55)
        let sizes = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        for viewport: CGFloat in [242, 320, 358, 390, 568, 744] {
            for height: CGFloat in [160, 240, 380] {
                let layout = C.layout(in: viewport, imageSizes: sizes.map { Optional($0) }, availableHeight: height)
                let w = layout.cardWidth
                #expect(w >= 0)
                #expect(w <= viewport * 0.72 + 0.001)
                let step = layout.step
                #expect(step > 0)
                #expect(step <= w)
                #expect(abs(layout.horizontalMargin - (viewport - w) / 2) < 0.001)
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

    @Test("居中死区内完全平放，越过阈值连续平滑接入 Cover Flow")
    func coverFlowTracksContinuousDistance() {
        let identity = C.identity
        for distance in [CGFloat(0), 0.001, -0.001, C.centerDeadZone / 2, -C.centerDeadZone / 2,
                         C.centerDeadZone, -C.centerDeadZone] {
            #expect(C.transform(distance: distance, reduceMotion: false) == identity)
        }

        func rawTransform(_ distance: CGFloat) -> C.CoverTransform {
            let clamped = min(C.maxDistance, max(-C.maxDistance, distance))
            let turning = min(1, max(-1, clamped))
            let fade = min(1, abs(clamped) / C.maxDistance)
            return C.CoverTransform(
                angle: -Double(turning) * C.maxRotation,
                scale: 1 - min(1, abs(clamped)) * C.sideScale,
                xOffset: -clamped * C.sideOffset,
                opacity: 1 - Double(fade) * C.sideOpacity
            )
        }

        func assertMatches(_ distance: CGFloat) {
            let actual = C.transform(distance: distance, reduceMotion: false)
            let raw = rawTransform(distance)
            let amount = min(1, max(0, (abs(distance) - C.centerDeadZone) / C.centerBlendWidth))
            let weight = amount * amount * (3 - 2 * amount)
            #expect(abs(actual.angle - raw.angle * weight) < 1e-9)
            #expect(abs(actual.scale - (1 - (1 - raw.scale) * weight)) < 1e-9)
            #expect(abs(actual.xOffset - raw.xOffset * weight) < 1e-9)
            #expect(abs(actual.opacity - (1 - (1 - raw.opacity) * weight)) < 1e-9)
        }

        for i in 0...150 {
            let distance = CGFloat(i) / 100
            assertMatches(distance)
            assertMatches(-distance)

            #expect(abs(C.transform(distance: distance, reduceMotion: false).angle) <= C.maxRotation)
            #expect(C.transform(distance: distance, reduceMotion: false).opacity >= 0.55 - 1e-9)
            #expect(C.transform(distance: distance, reduceMotion: false).opacity <= 1)
            #expect(C.transform(distance: distance, reduceMotion: true) == identity)
            #expect(C.transform(distance: -distance, reduceMotion: true) == identity)
        }

        // smoothstep 在阈值和 blend 终点都是零斜率接入，边界没有跳变。
        for side: CGFloat in [-1, 1] {
            for boundary in [C.centerDeadZone, C.centerDeadZone + C.centerBlendWidth] {
                let before = C.transform(distance: side * (boundary - 0.0001), reduceMotion: false)
                let at = C.transform(distance: side * boundary, reduceMotion: false)
                let after = C.transform(distance: side * (boundary + 0.0001), reduceMotion: false)
                #expect(abs(at.angle - before.angle) < 0.006)
                #expect(abs(after.angle - at.angle) < 0.006)
                #expect(abs(at.scale - before.scale) < 1e-5)
                #expect(abs(after.scale - at.scale) < 1e-5)
                #expect(abs(at.xOffset - before.xOffset) < 0.002)
                #expect(abs(after.xOffset - at.xOffset) < 0.002)
                #expect(abs(at.opacity - before.opacity) < 1e-5)
                #expect(abs(after.opacity - at.opacity) < 1e-5)
            }
        }

        // 完全离开 blend 区后回到指南原来的连续曲线。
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

    @Test("contentOffset 不带 contentInsets，居中页索引与吸附认页都不被 margin 偏移")
    func centeredIndexIgnoresContentInsets() {
        for viewport: CGFloat in [358, 390, 744, 1024] {
            let layout = C.layout(in: viewport, imageSizes: [], availableHeight: 488)
            let step = layout.step
            #expect(layout.horizontalMargin > 0)
            #expect(abs(layout.horizontalMargin / step) > 0.2)
            for index in 0..<7 {
                let offset = CGFloat(index) * step
                #expect(C.continuousIndex(contentOffsetX: offset, step: step) == Double(index))
                #expect(C.settledIndex(offsetFromStart: offset, step: step, count: 7) == index)
                // 旧算法把 contentInsets.leading 加进来后，这里的索引会整体偏掉。
                let wrong = C.continuousIndex(
                    contentOffsetX: offset + layout.horizontalMargin, step: step
                )
                #expect(abs(wrong - Double(index)) > 0.2)
            }
        }
        #expect(C.continuousIndex(contentOffsetX: .nan, step: 100) == 0)
        #expect(C.continuousIndex(contentOffsetX: 250, step: 0) == 0)
    }

    @Test("竖屏邻卡延伸越屏，宽屏两侧邻卡完整可见且左右对称")
    func neighborFramingByViewport() {
        let imageSizes: [CGSize?] = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        for viewport: CGFloat in [358, 390] {
            let layout = C.layout(in: viewport, imageSizes: imageSizes, availableHeight: 488)
            let scaled = layout.neighborOuterEdgeDistance(scale: C.transform(
                distance: 1, reduceMotion: false
            ).scale)
            #expect(scaled > viewport / 2)
            #expect(scaled >= viewport / 2 + 20)
        }
        for viewport: CGFloat in [744, 1024] {
            let layout = C.layout(in: viewport, imageSizes: imageSizes, availableHeight: 488)
            let scaled = layout.neighborOuterEdgeDistance(scale: C.transform(
                distance: 1, reduceMotion: false
            ).scale)
            #expect(scaled <= viewport / 2 - C.wideEdgeInset + 0.001)
            let leftEdge = viewport / 2 - scaled
            let rightEdge = viewport / 2 + scaled
            #expect(abs(leftEdge - (viewport - rightEdge)) < 0.001)
            #expect(leftEdge >= C.wideEdgeInset - 0.001)
        }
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