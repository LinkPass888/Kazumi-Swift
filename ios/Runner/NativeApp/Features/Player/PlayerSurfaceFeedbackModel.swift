//
//  PlayerSurfaceFeedbackModel.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：画面上的即时反馈那一组状态。
//
//  归属：
//  * 画面锁（锁上 / 解开、锁着时点一下浮出的解锁提示）；
//  * 截图取景框闪光；
//  * 超分档位切换后在 1/4 线上的提示。
//
//  只搬「只碰自己那组状态」的定时函数（showUnlockAffordance、
//  flashScreenshot、flashSuperResolution）；toggleSurfaceLock、
//  takeScreenshot、applySuperResolution 还要碰菜单、控制栏、
//  内核与设置，留在 PlayerScreen 里。
//
//  带方法所以跟 PlayerSurfaceModel 一样标 @MainActor：Task 闭包里
//  写回自己的状态，在严格并发下才合法。
//

import SwiftUI

/// 播放页画面反馈状态（`PlayerScreen` 里 `@State` 持有）。
@MainActor
@Observable
final class PlayerSurfaceFeedbackModel {
    /// 画面是否锁住（LP 2026-10-28 第 4 条）：锁上手势全不响应，只留
    /// 「点一下把左边缘那颗锁定钮叫出来」。锁定钮在画面左边缘、截图钮
    /// 在右边缘，跟快退 / 快进那两颗同一行（竖向居中）。
    var isLocked = false
    /// 锁着时点一下只把解锁那一颗浮出来几秒——这是唯一的解锁入口。
    var unlockAffordanceShown = false
    var unlockAffordanceTask: Task<Void, Never>?
    /// 截图取景框动画进度（0 → 1 走一遍）。
    var screenshotFlash: CGFloat = 0
    var screenshotFlashTask: Task<Void, Never>?
    /// 超分档位提示文案，1.4 秒后自己收回。
    /// 切超分档位时在 1/4 那条线上提示一下（Colo 2026-10-28）。
    var superResolutionHUD: String?
    var superResolutionHUDTask: Task<Void, Never>?

    /// 锁着时点一下：只把解锁那一颗浮出来，3 秒后自己收回。
    func showUnlockAffordance() {
        if unlockAffordanceShown { return }
        withAnimation(.easeOut(duration: 0.2)) { unlockAffordanceShown = true }
        unlockAffordanceTask?.cancel()
        unlockAffordanceTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { unlockAffordanceShown = false }
        }
    }

    /// 取景框从外往里收、同时淡入淡出，0 → 1 走 0.55 秒（Colo 3667 的数）。
    func flashScreenshot() {
        screenshotFlashTask?.cancel()
        withAnimation(.linear(duration: 0.55)) { screenshotFlash = 1 }
        screenshotFlashTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            screenshotFlash = 0
        }
    }

    /// 超分档位提示：1.4 秒后自己收回。
    func flashSuperResolution(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { superResolutionHUD = text }
        superResolutionHUDTask?.cancel()
        superResolutionHUDTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { superResolutionHUD = nil }
        }
    }
}
