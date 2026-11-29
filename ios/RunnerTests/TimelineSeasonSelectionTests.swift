import Foundation
import Testing
@testable import Runner

@MainActor
struct TimelineSeasonSelectionTests {
    private typealias Days = [[BangumiItem]]
    private let history = Date(timeIntervalSince1970: 978_350_400) // 2001 年的季度

    private func days(_ id: Int) -> Days {
        [[BangumiItem(id: id, name: "test", nameCn: "测试")]] + Array(repeating: [], count: 6)
    }

    private func ids(_ controller: TimelineController) -> [Int] {
        controller.bangumiCalendar.flatMap { $0.map(\.id) }
    }

    // 所有请求由测试放行；尤其不让 Task.cancel() 自动恢复旧请求，模拟迟到的非协作响应。
    @MainActor private final class Gate {
        private var entered = false
        private var released = false
        private var waiter: CheckedContinuation<Void, Never>?

        func pause() async {
            entered = true
            guard !released else { return }
            await withCheckedContinuation { waiter = $0 }
        }

        func waitForEntry() async throws {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(5))
            while !entered && clock.now < deadline { await Task.yield() }
            // 超时只用来使回归明确失败，正常路径靠 entered 同步，不靠睡眠猜调度顺序。
            try #require(entered)
        }

        func release() {
            released = true
            waiter?.resume()
            waiter = nil
        }
    }

    private func sources(network: @escaping @MainActor (Date) async -> Days) -> TimelineController.Sources {
        .init(cached: { _ in nil }, network: network, airTimes: { _ in },
              aniList: { _ in }, merge: { grouped, _ in grouped })
    }

    @Test("当季 → 往季 → 同一个当季：旧结果既不能盖列表，也不能提前结束新的加载")
    func returnToSameSeasonWithPreviousLoadInFlight() async throws {
        let first = Gate(), last = Gate()
        defer { first.release(); last.release() }
        let current = Date()
        var currentVisits = 0
        let controller = TimelineController(sources: sources { date in
            if date == history { return days(202) }
            currentVisits += 1
            if currentVisits == 1 { await first.pause(); return days(101) }
            await last.pause()
            return days(303)
        })

        let old = controller.selectSeason(current)
        try await first.waitForEntry()
        let middle = controller.selectSeason(history)
        #expect(controller.selectedDate == history) // 点击同步生效，不等服务端。
        await middle.value
        #expect(ids(controller) == [202])
        let newest = controller.selectSeason(current)
        #expect(controller.selectedDate == current)
        #expect(ids(controller).isEmpty)
        controller.loadIfNeeded(collectTypes: [:]) // 重新出现不另选今天或另发一份。
        try await last.waitForEntry()
        first.release()
        await old.value
        #expect(controller.isLoading)
        #expect(!controller.isTimeOut)
        #expect(ids(controller).isEmpty)
        last.release()
        await newest.value
        #expect(!controller.isLoading)
        #expect(ids(controller) == [303])
        #expect(currentVisits == 2)
    }

    @Test("迟到的磁盘缓存、条目合并及播出时刻补全不能把旧季写回来", arguments: [Stage.cache, .merge, .airTime, .aniList])
    func ignoresStaleStages(_ stage: Stage) async throws {
        let stale = Gate()
        defer { stale.release() }
        let current = Date()
        var deps = sources { date in date == history ? days(111) : days(222) }
        deps.cached = { date in
            guard date == history, stage == .cache else { return nil }
            await stale.pause()
            return days(110)
        }
        deps.merge = { grouped, _ in
            if stage == .merge && grouped.joined().contains(where: { $0.id == 111 }) { await stale.pause() }
            return grouped
        }
        deps.airTimes = { date in if stage == .airTime && date == history { await stale.pause() } }
        deps.aniList = { ids in if stage == .aniList && ids.contains(111) { await stale.pause() } }
        let controller = TimelineController(sources: deps)
        let old = controller.selectSeason(history)
        try await stale.waitForEntry()
        await controller.selectSeason(current).value
        #expect(ids(controller) == [222])
        stale.release()
        await old.value
        #expect(controller.selectedDate == current)
        #expect(ids(controller) == [222])
        #expect(!controller.isTimeOut)
    }

    enum Stage: Equatable, Sendable { case cache, merge, airTime, aniList }

    @Test("无数据可在同一季重试；已有同季列表时刷新失败仍保留列表")
    func retriesAndKeepsLastUsableList() async {
        var calls = 0
        let controller = TimelineController(sources: sources { _ in
            calls += 1
            return calls == 2 ? days(777) : Array(repeating: [], count: 7)
        })
        await controller.loadSeason(history)
        #expect(controller.isTimeOut)
        #expect(!controller.isLoading)
        let retry = controller.selectSeason(controller.selectedDate)
        #expect(!controller.isTimeOut)
        await retry.value
        #expect(ids(controller) == [777])
        await controller.loadSeason() // 下拉刷新不重置到今天。
        #expect(controller.selectedDate == history)
        #expect(ids(controller) == [777])
        #expect(!controller.isTimeOut)
        #expect(calls == 3)
    }
}
