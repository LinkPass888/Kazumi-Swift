//
//  PlayerCommentsModel.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：评论那一组状态。
//
//  归属：这部番的吐槽（按需加载，进页面不拉）、加载代号（切集 / 重载时
//  作废上一轮请求）、排序方向（最新优先还是最早优先；切换时只在本地
//  重排，不再请求）与当前看的是哪一集的评论（nil 就是整部番）。
//

import Foundation

/// 播放页评论状态（`PlayerScreen` 里 `@State` 持有）。
@Observable
final class PlayerCommentsModel {
    /// 这部番的吐槽（按需加载，进页面不拉）。
    var comments: [BangumiCommentItem] = []
    var commentTotal = 0
    var isLoadingComments = false
    var commentRequestGeneration = 0
    var commentLoadFailed = false
    /// 评论：最新优先还是最早优先；切换时只在本地重排，不再请求。
    var isCommentsAscending = false
    /// 当前看的是哪一集的评论（nil 就是整部番），切集时用。
    var commentEpisode: Int?
}
