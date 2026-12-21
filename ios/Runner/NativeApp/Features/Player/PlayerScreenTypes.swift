//
//  PlayerScreenTypes.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：播放页共用的类型（比例模式、详情页签、更多面板页）。
//

import AVFoundation
import Foundation
import SwiftUI

/// 视频比例（自动 / 裁切填充 / 拉伸填充三档）。
/// 与原版一样，播放器里的选择只在本次播放内生效，不写回设置。
enum PlayerAspectRatioMode: String, CaseIterable, Identifiable {
    case automatic
    case crop
    case stretch

    var id: String { rawValue }

    /// 与原版 `PlayerAspectRatio.label` 逐字一致。
    var label: String {
        switch self {
        case .automatic: String(localized: "自动")
        case .crop: String(localized: "裁切填充")
        case .stretch: String(localized: "拉伸填充")
        }
    }

    /// 播放区本身的宽高比，固定 16:9。
    var frameAspectRatio: CGFloat { 16.0 / 9.0 }

    /// 交给渲染层的填充方式。
    var fillMode: AetherPlayerContainer.FillMode {
        switch self {
        case .automatic: .fit
        case .crop: .crop
        case .stretch: .stretch
        }
    }


    /// 交给 AVPlayerLayer 的填充方式（原版 `BoxFit` 的等价物）。
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .automatic: .resizeAspect
        case .crop: .resizeAspectFill
        case .stretch: .resize
        }
    }
}

/// 画面下面那一片的两个页：左边选集（线路 + 集数），右边这部番的吐槽。
enum PlayerDetailTab: String, CaseIterable, Identifiable {
    case episodes = "选集"
    case comments = "评论"

    var id: String { rawValue }
}

/// 「更多」面板里的三页：主列表和两个二级页（定时关闭 / 超分辨率 / 画面比例）。
/// 用 popover 自己翻页，不依赖 Menu 的嵌套菜单——那样菜单一开就没法挡自动隐藏。
/// 更多菜单里能打开的那几个页面，一次只有一张。
enum PlayerSheet: String, Identifiable {
    case danmakuSettings
    case danmakuSource
    case airPlay
    case syncPlay
    case videoInfo

    var id: String { rawValue }
}
