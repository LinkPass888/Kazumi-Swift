//
//  PlayerPointerModel.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：桌面端与外接指针交互状态（§8）。
//
//  归属：
//  * 指针悬浮唤醒控制栏（是否检测到指针、上次悬浮位置、静止 2.5 秒
//    后隐藏控制栏与光标的定时器、光标是否隐藏）；
//  * 桌面音量滑块的悬浮展开（是否悬浮、收起防抖定时器）。
//
//  只搬状态：handleSurfaceHover 还要碰控制栏显隐、画面锁与
//  canHideControls，留在 PlayerScreen 里；桌面音量滑块的悬浮
//  逻辑内联在 PlayerTransportBar 的底栏视图里。
//

import SwiftUI

/// 播放页桌面指针状态（`PlayerScreen` 里 `@State` 持有）。
@Observable
final class PlayerPointerModel {
    /// 是否检测到过指针（桌面端 / 外接指针设备才展示独立音量滑块）。
    var hasDetectedPointer = false
    var lastHoverLocation: CGPoint?
    /// 指针静止满 2.5 秒后隐藏控制栏并隐藏光标的定时器。
    var pointerIdleHideTask: Task<Void, Never>?
    var pointerCursorHidden = false
    /// 桌面音量滑块是否因悬浮展开。
    var isHoveringVolumeControl = false
    /// 音量滑块悬浮收起的防抖定时器。
    var volumeHoverDismissTask: Task<Void, Never>?
}
