import Foundation
import Testing
@testable import Runner

/// 横屏宽栏进全屏（0.3 秒布局动画）钉住推迟重建的判断逻辑：
/// 动画中途不解钉、不重建，落定才补建，避免新帧半路落地回缩；
/// 推迟重建期间 drawable 冻结在点按前尺寸，旧视口不占一角。
struct FullscreenTransitionPinTests {
    @Test func deferredRebuildFreezesCurrentDrawableSize() {
        // 布局动画进入：drawable 停在宽栏尺寸，旧帧整张等比放大；
        // 先改到全屏尺寸旧视口只占一角，先小屏抽搐再突变大。
        let wideColumn = CGSize(width: 1548, height: 735)
        let fullscreen = CGSize(width: 2556, height: 1179)
        #expect(MPVHostView.pinnedDrawableSize(
            deferRebuildUntilSettled: true,
            currentDrawableSize: wideColumn,
            targetDrawableSize: fullscreen
        ) == wideColumn)
    }

    @Test func immediateRebuildPinsTargetDrawableSize() {
        // 转屏进入：钉最终尺寸并立即重建，新 VO 读到的就是它。
        let portrait = CGSize(width: 1179, height: 664)
        let fullscreen = CGSize(width: 2556, height: 1179)
        #expect(MPVHostView.pinnedDrawableSize(
            deferRebuildUntilSettled: false,
            currentDrawableSize: portrait,
            targetDrawableSize: fullscreen
        ) == fullscreen)
    }

    @Test func deferredRebuildWithInvalidCurrentSizePinsTarget() {
        // 首帧未到、当前 drawable 无效：退回目标尺寸，
        // 建 VO 时读到的仍是对的。
        let fullscreen = CGSize(width: 2556, height: 1179)
        #expect(MPVHostView.pinnedDrawableSize(
            deferRebuildUntilSettled: true,
            currentDrawableSize: .zero,
            targetDrawableSize: fullscreen
        ) == fullscreen)
    }

    @Test func settleDelayWithoutEarliestBoundKeepsRequested() {
        let delay = MPVHostView.pinSettleDelay(
            requested: .milliseconds(100),
            earliestSettleDate: nil,
            now: Date(timeIntervalSince1970: 1000)
        )
        #expect(delay == .milliseconds(100))
    }

    @Test func settleDelayWaitsForEarliestBound() {
        // 点全屏后 100ms 停稳计时到期，但动画要 0.3 秒：
        // 解钉下限在 0.45 秒处，还得再等 350ms。
        let start = Date(timeIntervalSince1970: 1000)
        let delay = MPVHostView.pinSettleDelay(
            requested: .milliseconds(100),
            earliestSettleDate: start.addingTimeInterval(0.45),
            now: start.addingTimeInterval(0.1)
        )
        #expect(delay == .milliseconds(350))
    }

    @Test func settleDelayAfterEarliestBoundKeepsRequested() {
        let start = Date(timeIntervalSince1970: 1000)
        let delay = MPVHostView.pinSettleDelay(
            requested: .milliseconds(100),
            earliestSettleDate: start.addingTimeInterval(0.45),
            now: start.addingTimeInterval(0.5)
        )
        #expect(delay == .milliseconds(100))
    }

    @Test func rebuildOnSettleOnlyWhenDeferredAndSizeChanged() {
        let fullscreen = CGSize(width: 2556, height: 1179)
        let wideColumn = CGSize(width: 1548, height: 870)
        // 推迟重建 + 尺寸变了 + 有画面：落定补建。
        #expect(MPVHostView.shouldRebuildOnPinSettle(
            rebuildDeferred: true,
            drawableSize: fullscreen,
            committedDrawableSize: wideColumn,
            hasVideo: true
        ))
        // 转屏进入已立即重建：落定不重复建。
        #expect(!MPVHostView.shouldRebuildOnPinSettle(
            rebuildDeferred: false,
            drawableSize: fullscreen,
            committedDrawableSize: wideColumn,
            hasVideo: true
        ))
        // 尺寸没变（快速转回）：不建。
        #expect(!MPVHostView.shouldRebuildOnPinSettle(
            rebuildDeferred: true,
            drawableSize: fullscreen,
            committedDrawableSize: fullscreen,
            hasVideo: true
        ))
        // 首帧未到：不建，drawable 已钉对，建 VO 时读到的就是对的。
        #expect(!MPVHostView.shouldRebuildOnPinSettle(
            rebuildDeferred: true,
            drawableSize: fullscreen,
            committedDrawableSize: wideColumn,
            hasVideo: false
        ))
    }
}
