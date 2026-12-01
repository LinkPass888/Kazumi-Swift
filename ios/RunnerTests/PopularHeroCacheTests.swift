import Foundation
import Testing
@testable import Runner

@MainActor
struct PopularHeroCacheTests {
    @Test("轮播十个番的文字条目信息随热门缓存落盘，并保留原时间戳一起过期")
    func heroTextInfoCachedAndExpiresWithTrendingRow() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopularHeroCacheTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let key = PopularRowCache.key("trending", source: PopularRowCache.currentSource)
        let savedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let initialItems = (1...10).map { id in
            PopularPoster(id: id, name: "Anime \(id)", imageURL: "https://example.invalid/\(id).jpg")
        }

        let writerCache = PopularRowCache(directory: directory)
        writerCache.store(initialItems, for: key, savedAt: savedAt)

        let enrichedItems = (1...10).map { id in
            PopularPoster(
                id: id,
                name: "Anime \(id)",
                nameCn: "番剧 \(id)",
                imageURL: "https://example.invalid/\(id).jpg",
                summary: "第 \(id) 部的完整简介文本。",
                airDate: "2026-10-01",
                rating: 8.0 + Double(id) * 0.1,
                totalEpisodes: 12 + id
            )
        }
        writerCache.updateEnrichedItems(enrichedItems, enrichedIDs: Set(1...10), for: key)

        // 保留初始 savedAt，保证文字条目信息跟随封面所在的热门行同时过期。
        #expect(writerCache.savedAt(for: key) == savedAt)
        #expect(writerCache.isFresh(key, ttl: PopularRowCache.TTL.fast, now: savedAt.addingTimeInterval(6 * 24 * 60 * 60)))
        #expect(!writerCache.isFresh(key, ttl: PopularRowCache.TTL.fast, now: savedAt.addingTimeInterval(7 * 24 * 60 * 60)))

        // 等待后台写盘完成后，用新的 PopularRowCache / PopularController 模拟冷启动读取。
        try await Task.sleep(for: .milliseconds(150))

        let readerCache = PopularRowCache(directory: directory)
        #expect(readerCache.savedAt(for: key) == savedAt)
        #expect(readerCache.enrichedIDs(for: key) == Set(1...10))

        let controller = PopularController(cache: readerCache)
        #expect(controller.paintFromCache())
        #expect(controller.heroItems.count == 10)
        for (index, item) in controller.heroItems.enumerated() {
            let id = index + 1
            #expect(item.id == id)
            #expect(item.nameCn == "番剧 \(id)")
            #expect(item.summary == "第 \(id) 部的完整简介文本。")
            #expect(item.airDate == "2026-10-01")
            #expect(item.totalEpisodes == 12 + id)
        }
    }
}
