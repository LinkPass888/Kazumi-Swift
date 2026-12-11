import Foundation
import Testing
@testable import Runner

/// 时间表卡片「第 N 集」与详情页「已更新/总集数」共用一份已播口径的回归测试。
struct AiredEpisodeCountTests {
    private func episode(sort: Double, airdate: String, type: Int = 0) -> BangumiEpisode {
        BangumiEpisode(id: Int(sort), sort: sort, ep: sort, type: type, name: "", nameCn: "", airdate: airdate)
    }

    @Test("airdate 不晚于今天的算已播，等于今天也算，未来不算")
    func airedBoundary() {
        let episodes = [
            episode(sort: 1, airdate: "2026-12-05"),
            episode(sort: 2, airdate: "2026-12-11"),
            episode(sort: 3, airdate: "2026-12-18"),
        ]
        #expect(episodes.airedCount(today: "2026-12-11") == 2)
        #expect(episodes.airedCount(today: "2026-12-04") == 0)
    }

    @Test("airdate 为空或只有空白的不算已播")
    func emptyAirdate() {
        let episodes = [
            episode(sort: 1, airdate: "2026-12-05"),
            episode(sort: 2, airdate: ""),
            episode(sort: 3, airdate: "  "),
        ]
        #expect(episodes.airedCount(today: "2026-12-11") == 1)
    }

    @Test("缺集时总集数取最大集号，已播按条数数（与详情页原口径一致）")
    func missingEpisodes() {
        let episodes = [
            episode(sort: 1, airdate: "2026-12-05"),
            episode(sort: 3, airdate: "2026-12-11"),
            episode(sort: 12, airdate: "2027-02-01"),
        ]
        #expect(episodes.airedCount(today: "2026-12-11") == 2)
        #expect(episodes.totalEpisodeCount == 12)
    }

    @Test("特别篇等 type 不区分，播期过了照样计数（不改变详情页原显示）")
    func specialTypeCounted() {
        let episodes = [
            episode(sort: 1, airdate: "2026-12-05"),
            episode(sort: 2, airdate: "2026-12-11", type: 1),
        ]
        #expect(episodes.airedCount(today: "2026-12-11") == 2)
    }

    @Test("缓存集数优先于推算，哪怕推算更大")
    func cachedBeatsEstimate() {
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: 5, estimate: 7, totalEpisodes: 12) == 5)
    }

    @Test("缓存集数算出 0（尚未开播）就不显示，不退回推算")
    func cachedZeroHides() {
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: 0, estimate: 1, totalEpisodes: 12) == nil)
    }

    @Test("没有缓存集数时推算封顶到总集数")
    func estimateCapped() {
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: nil, estimate: 15, totalEpisodes: 12) == 12)
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: nil, estimate: 8, totalEpisodes: 12) == 8)
    }

    @Test("总集数未知（eps 为 0）时推算不封顶；推算小于 1 不显示")
    func estimateUnknownTotalAndNotStarted() {
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: nil, estimate: 30, totalEpisodes: 0) == 30)
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: nil, estimate: 0, totalEpisodes: 12) == nil)
        #expect(TimelineController.resolveCurrentEpisode(cachedAired: nil, estimate: nil, totalEpisodes: 12) == nil)
    }
}
