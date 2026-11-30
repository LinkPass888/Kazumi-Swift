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
                // 宽屏使用正间距，步长可以大于卡宽；窄屏负间距则相反。
                if layout.isWide {
                    #expect(step == w + C.wideItemSpacing)
                } else {
                    #expect(step <= w)
                }
                #expect(abs(layout.spacing - C.spacing(in: viewport)) < 0.001)
                #expect(abs(layout.horizontalMargin - (viewport - w) / 2) < 0.001)
                for size in sizes {
                    let h = C.artworkHeight(imageSize: size, width: w, availableHeight: height)
                    #expect(abs(w * size.height - h * size.width) < 0.001)
                    #expect(h <= height)
                }
            }
        }
        #expect(C.cardWidth(in: 0, imageSizes: [], availableHeight: 100) == 0)
        #expect(C.isSettled(focusedDistance: .infinity) == false)
        #expect(C.isSettled(focusedDistance: 0) == true)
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
            #expect(abs(C.transform(distance: distance, reduceMotion: false, sideOffset: 0).xOffset) < 1e-9)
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

    @Test("落点以实测卡片中心为准，contentOffset 的 clone 前缀只是旧猜测")
    func measuredFocusAndLandingState() throws {
        let ids = [10, 11, 12]
        let pages = C.pages(for: ids)
        let step: CGFloat = 100
        let leading = C.leadingCloneCount(itemCount: ids.count)
        #expect(leading == 2)
        #expect(pages[leading].id == .original(ids[0]))

        // 同一 contentOffset 在不同 leadingInset 下代表不同的物理内容位置；
        // 焦点只认真实卡片中心，不能把 offset/step + cloneCount 当成事实。
        for inset: CGFloat in [0, 8, 21] {
            // 一个卡片中心无论落在哪个 content inset 坐标，与视口中心的距离都为 0。
            let measured = C.continuousIndex(
                centerX: 179 + inset, viewportCenter: 179, step: step
            )
            #expect(abs(measured) <= C.centerDeadZone)
            #expect(C.isSettled(focusedDistance: measured))
        }

        #expect(C.isSettled(focusedDistance: 1) == false)
        #expect(C.continuousIndex(centerX: .nan, viewportCenter: 179, step: step) == -C.maxDistance)

        // 末张 -> 首张克隆 -> 同一首张原页 -> 第二张：只有系统确认的落点推进状态机。
        var landing: C.Landing?
        var settled = pages.last?.id
        #expect(settled?.isClone == true)
        func observe(command: C.PageID?) {
            landing = C.landingTransition(
                current: landing, settled: settled, command: command, focusedDistance: 0
            )
        }
        observe(command: settled)
        #expect(landing == .clone(settled!))
        landing = .originalPending(.original(settled!.posterID))
        settled = .original(ids[0])
        observe(command: settled)
        #expect(landing == nil) // 原页再次确认后，下一次轮播才从它重建。
        settled = .original(ids[1])
        observe(command: settled)
        #expect(landing == nil) // 第二张正常前进，不会重新触发克隆回跳。

        // scrollID 是命令、settledPage 是确认；两者不一致时自动轮播不启动。
        func canAdvance(confirmed: C.PageID?, command: C.PageID?) -> Bool {
            guard confirmed == command, let confirmed, !confirmed.isClone else { return false }
            return C.leadingCloneCount(itemCount: ids.count) > 0
        }
        #expect(!canAdvance(confirmed: .original(ids[0]), command: .trailingClone(ids[0])))
        #expect(!canAdvance(confirmed: .trailingClone(ids[0]), command: .trailingClone(ids[0])))
        #expect(canAdvance(confirmed: .original(ids[0]), command: .original(ids[0])))
    }

    @Test("不同图片宽高比不改变 page 中心：midX 只由 (i-j)*step 决定")
    func pageCentersIgnoreArtworkAspect() {
        let aspectSets: [[CGSize?]] = [
            [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)],
            [CGSize(width: 160, height: 90), CGSize(width: 90, height: 160)],
            [nil, CGSize(width: 640, height: 80)]
        ]
        for viewport: CGFloat in [358, 744] {
            var steps: [CGFloat] = []
            for sizes in aspectSets {
                let layout = C.layout(in: viewport, imageSizes: sizes, availableHeight: 488)
                steps.append(layout.step)
                // 所有卡共用 cardWidth 外框；artworkHeight 只改变框内图片高度，
                // HStack 仍按同一个 step 排卡，中心不会被图片比例拖偏。
                #expect(layout.cardWidth > 0)
                for size in sizes.compactMap({ $0 }) {
                    let h = C.artworkHeight(imageSize: size, width: layout.cardWidth, availableHeight: 488)
                    #expect(abs(layout.cardWidth * size.height - h * size.width) < 0.001)
                }
            }
            #expect(steps.allSatisfy { abs($0 - steps[0]) < 0.001 })
        }
    }

    @Test("竖屏邻卡延伸越屏，宽屏两侧邻卡完整可见且左右对称")
    func neighborFramingByViewport() {
        let imageSizes: [CGSize?] = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        for viewport: CGFloat in [358, 390, 390 + 59] {
            let layout = C.layout(in: viewport, imageSizes: imageSizes, availableHeight: 488)
            let sideOffset: CGFloat = 0
            let transform = C.transform(distance: 1, reduceMotion: false, sideOffset: sideOffset)
            let outer = layout.neighborOuterEdgeDistance(scale: transform.scale, xOffset: transform.xOffset)
            #expect(transform.xOffset == 0)
            #expect(outer >= viewport / 2 + 20) // 真实视口放大后邻卡仍自然越屏
        }
        for viewport: CGFloat in [744, 1024] {
            let layout = C.layout(in: viewport, imageSizes: imageSizes, availableHeight: 488)
            let transform = C.transform(distance: 1, reduceMotion: false,
                                       sideOffset: C.wideSideOffset)
            let outer = layout.neighborOuterEdgeDistance(
                stepCount: 2, scale: transform.scale, xOffset: transform.xOffset
            )
            #expect(outer <= viewport / 2 - C.wideEdgeInset + 0.001)
            let leftEdge = viewport / 2 - outer
            let rightEdge = viewport / 2 + outer
            #expect(abs(leftEdge - (viewport - rightEdge)) < 0.001)
            #expect(leftEdge >= C.wideEdgeInset - 0.001)
        }
    }

    @Test("外层横屏分栏按真实布局选宽档，半页拖动时中间封面不互相遮挡")
    func landscapeColumnsKeepAdjacentCoversClear() {
        let images: [CGSize?] = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        // 600x234 单栏的 568pt 海报视口仍按竖屏规则，窄列本身从不参与宽档判断。
        let portrait = C.layout(in: 568, imageSizes: images, availableHeight: 222, mode: .automatic)
        #expect(portrait.isWide == false)
        #expect(portrait.spacing == C.itemSpacing)

        // 744pt 页面分栏后 Hero 只有约 229pt；必须按外层 .columns 选宽档。
        let viewport: CGFloat = 229
        let automatic = C.layout(in: viewport, imageSizes: images, availableHeight: 300)
        #expect(automatic.isWide == false)
        let layout = C.layout(in: viewport, imageSizes: images, availableHeight: 300, mode: .wide)
        #expect(layout.isWide)
        #expect(layout.spacing == C.wideItemSpacing)
        let transform = C.transform(distance: 1, reduceMotion: false, sideOffset: C.wideSideOffset)
        #expect(transform.angle == -C.maxRotation)
        #expect(transform.scale < 1)
        // 计入角度、透视投影的压缩和横移后，两张封面之间仍有真实净间隙。
        let gap = layout.neighborGap(transform: transform, sideOffset: C.wideSideOffset)
        #expect(gap >= C.wideNeighborGap)
        let outer = layout.adjacentOuterEdgeDistance(
            transform: transform, sideOffset: C.wideSideOffset
        )
        #expect(outer <= viewport / 2 + 0.001)
        // 左右紧邻共用同一个步长，不做不对称缩放。
        let leftCenter = viewport / 2 - layout.neighborCenterDistance
        let rightCenter = viewport / 2 + layout.neighborCenterDistance
        #expect(abs((viewport / 2 - leftCenter) - (rightCenter - viewport / 2)) < 0.001)
        // 半页途中连续变化，死区依旧 identity；Reduce Motion 仍不做 3D 变换。
        #expect(C.transform(distance: 0.5, reduceMotion: false).scale < 1)
        #expect(C.transform(distance: 0.5, reduceMotion: false).angle != 0)
        #expect(C.transform(distance: 0.5, reduceMotion: true) == C.identity)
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