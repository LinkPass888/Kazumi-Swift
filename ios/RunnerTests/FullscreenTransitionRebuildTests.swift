import Foundation
import Testing
@testable import Runner

/// 不转屏进出全屏跟随尺寸多次重建的判断逻辑：bounds 一变就按
/// 当前 drawable 立即重建，相同尺寸去重，首帧未到不建。
/// 推迟重建 / 冻结画面已回滚（LP 2026-12-11 真机验证仍抽搐突变）。
struct FullscreenTransitionRebuildTests {
    @Test func rebuildsWhenSizeChangedAndHasVideo() {
        // 布局动画每一帧尺寸都变：逐帧重建跟上，画面连续放大。
        #expect(MPVHostView.shouldRebuildForSizeChange(
            drawableSize: CGSize(width: 2000, height: 923),
            committedDrawableSize: CGSize(width: 1548, height: 735),
            hasVideo: true
        ))
    }

    @Test func skipsWhenSizeUnchanged() {
        // 相同尺寸去重：layout 重复回调不连建。
        let fullscreen = CGSize(width: 2556, height: 1179)
        #expect(!MPVHostView.shouldRebuildForSizeChange(
            drawableSize: fullscreen,
            committedDrawableSize: fullscreen,
            hasVideo: true
        ))
    }

    @Test func skipsBeforeFirstFrame() {
        // 首帧未到：不建，drawable 已同步到当前 bounds，
        // 建 VO 时读到的就是对的。
        #expect(!MPVHostView.shouldRebuildForSizeChange(
            drawableSize: CGSize(width: 2556, height: 1179),
            committedDrawableSize: .zero,
            hasVideo: false
        ))
    }

    @Test func skipsInvalidDrawableSize() {
        #expect(!MPVHostView.shouldRebuildForSizeChange(
            drawableSize: .zero,
            committedDrawableSize: CGSize(width: 1548, height: 735),
            hasVideo: true
        ))
    }
}
