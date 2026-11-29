import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroPlaybackTests {
    private let poster = PopularPoster(id: 42, name: "原名", nameCn: "当前番")

    @Test("只续播点中的番剧，并保留其最新有效记录的集数、线路、规则及原始源")
    func resumesMatchingSubjectAndRule() {
        let router = makeRouter()
        PopularHeroPlayback.push(
            poster,
            history: [
                record(id: 99, rule: "其他番的规则", time: 5),
                record(rule: "空进度", time: 4, seconds: 0, duration: 0),
                record(rule: "当前规则", time: 3, episode: 8, road: 2, address: "vod_705"),
                record(rule: "旧规则", time: 2)
            ],
            router: router,
            isRuleInstalled: { _ in true }
        )
        #expect(router.popularPath == [.player(
            bangumiID: 42, episode: 8,
            source: PlaybackSource(pluginName: "当前规则", itemName: "来源条目名", detailURL: "vod_705", directMediaURL: nil),
            resumeRoad: 2, resumeFromHistory: true, resumeRule: "当前规则"
        )])
    }

    @Test("详情地址裁剪后仍按原来的规则重建来源；真媒体直链则保留")
    func resumesWithOrWithoutCachedAddress() {
        let router = makeRouter()
        let direct = "https://example.invalid/e3.m3u8"
        for address in [nil, direct] as [String?] {
            PopularHeroPlayback.push(
                poster, history: [record(rule: "原规则", episode: 3, road: 1, address: address)],
                router: router, isRuleInstalled: { $0 == "原规则" }
            )
            #expect(router.popularPath == [.player(
                bangumiID: 42, episode: 3,
                source: address.map {
                    PlaybackSource(pluginName: "原规则", itemName: "来源条目名", detailURL: $0, directMediaURL: $0)
                },
                resumeRoad: 1, resumeFromHistory: true, resumeRule: "原规则"
            )])
            router.popToRoot()
        }
    }

    @Test("无历史、空记录或规则失效时都直达选源，不推普通详情或空播放器")
    func opensSourceSelectionWithoutUsableHistory() {
        let router = makeRouter()
        for history in [
            [],
            [record(id: 99, rule: "已装规则")],
            [record(rule: "已装规则", episode: 0)],
            [record(rule: "已装规则", road: -1)],
            [record(rule: "已装规则", seconds: 0, duration: 0)],
            [record(rule: "已装规则", name: "  ", address: "  ")],
            [record(rule: "已删除", address: "vod_12")]
        ] {
            PopularHeroPlayback.push(poster, history: history, router: router, isRuleInstalled: { $0 == "已装规则" })
            #expect(router.popularPath == [.bangumiSources(bangumiID: 42)])
            router.popToRoot()
        }
    }

    @Test("更新的失效规则不覆盖另一个可续播的历史；已有本地文件也能按原记录进入播放器")
    func skipsMissingRuleUnlessLocalEpisodeExists() {
        let router = makeRouter()
        let missing = record(rule: "已删除", time: 2, episode: 6, name: "")
        let available = record(rule: "已装规则", time: 1, episode: 2)
        PopularHeroPlayback.push(
            poster, history: [missing, available], router: router, isRuleInstalled: { $0 == "已装规则" }
        )
        #expect(router.popularPath == [.player(
            bangumiID: 42, episode: 2, source: nil, resumeRoad: 0, resumeFromHistory: true, resumeRule: "已装规则"
        )])

        router.popToRoot()
        PopularHeroPlayback.push(
            poster, history: [missing, available], router: router, isRuleInstalled: { $0 == "已装规则" },
            hasLocalEpisode: { $0 == missing }
        )
        #expect(router.popularPath == [.player(
            bangumiID: 42, episode: 6, source: nil, resumeRoad: 0, resumeFromHistory: true, resumeRule: "已删除"
        )])
    }

    @Test("连点只入栈一次；退回后改点另一张卡，使用新卡的番剧和记录")
    func deduplicatesPushAndUsesNewPosterAfterPop() {
        let router = makeRouter()
        let next = PopularPoster(id: 43, name: "下一番")
        let history = [record(id: next.id, rule: "下一番的规则", episode: 5, road: 2)]
        PopularHeroPlayback.push(poster, history: history, router: router, isRuleInstalled: { _ in true })
        PopularHeroPlayback.push(next, history: history, router: router, isRuleInstalled: { _ in true })
        #expect(router.popularPath == [.bangumiSources(bangumiID: 42)])

        router.popToRoot()
        PopularHeroPlayback.push(next, history: history, router: router, isRuleInstalled: { _ in true })
        PopularHeroPlayback.push(next, history: history, router: router, isRuleInstalled: { _ in true })
        #expect(router.popularPath == [.player(
            bangumiID: 43, episode: 5, source: nil, resumeRoad: 2, resumeFromHistory: true, resumeRule: "下一番的规则"
        )])
    }

    @Test("失败播放器返回时仅为同一番重开选源，成功或不匹配则仍留在推荐页")
    func reopensSourcesOnlyForFailedSubject() {
        let router = makeRouter()
        let coordinator = SourceSheetCoordinator.shared
        defer { coordinator.clearFailedReturnToSources() }
        PopularHeroPlayback.push(
            poster, history: [record(rule: "原规则")], router: router, isRuleInstalled: { _ in true }
        )
        let previous = router.popularPath
        router.popToRoot()

        PopularHeroPlayback.reopenSourcesAfterFailedResume(from: previous, router: router)
        #expect(router.popularPath.isEmpty)

        coordinator.markFailedReturnToSources(bangumiID: 99)
        PopularHeroPlayback.reopenSourcesAfterFailedResume(from: previous, router: router)
        #expect(router.popularPath.isEmpty)

        coordinator.markFailedReturnToSources(bangumiID: poster.id)
        PopularHeroPlayback.reopenSourcesAfterFailedResume(from: previous, router: router)
        #expect(router.popularPath == [.bangumiSources(bangumiID: poster.id)])
    }

    @Test("不从非推荐标签或正在处理外部跳转时推入播放路由")
    func doesNotOverrideOtherNavigation() {
        let router = makeRouter()
        router.selectedDestination = .timeline
        PopularHeroPlayback.push(poster, history: [], router: router, isRuleInstalled: { _ in true })
        #expect(router.timelinePath.isEmpty)
        #expect(router.popularPath.isEmpty)

        router.selectedDestination = .popular
        router.open(.bangumi(99))
        PopularHeroPlayback.push(poster, history: [], router: router, isRuleInstalled: { _ in true })
        #expect(router.popularPath.isEmpty)
    }

    @Test("窄栏和辅助字号下可在不注入真实存储的宿主渲染")
    func rendersWithoutLibrary() {
        let host = UIHostingController(rootView:
            PopularHeroPlayButton(poster: poster)
                .environment(makeRouter())
                .dynamicTypeSize(.accessibility5)
        )
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: 84, height: 400))
        #expect(size.width >= 44)
        #expect(size.width <= 84)
        #expect(size.height >= 44)
    }

    private func makeRouter() -> AppRouter {
        let active = AppRouter.activeInstance
        defer { AppRouter.activeInstance = active }
        return AppRouter()
    }

    private func record(
        id: Int = 42, rule: String, time: TimeInterval = 1, episode: Int = 4, road: Int = 0,
        name: String = "来源条目名", address: String? = nil, seconds: Double = 67, duration: Double = 1400
    ) -> WatchRecord {
        let date = Date(timeIntervalSince1970: time)
        return WatchRecord(
            bangumiID: id, bangumiName: name, imageURL: "", sourceRuleName: rule, episodeTitle: "",
            episodeNumber: episode, durationSeconds: duration, updatedAt: date,
            progresses: [String(episode): EpisodeProgress(episode: episode, road: road, progressSeconds: seconds, updatedAt: date)],
            detailURL: address
        )
    }
}
