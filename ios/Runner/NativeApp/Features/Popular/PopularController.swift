//
//  PopularController.swift
//  Kazumi
//
//  推荐页（竖版焦点区 + 横向货架）的数据装配。
//
//  四行固定（Ato 2739 / 2820）：本季新番 / 热门番组 / 综合排名 / 收藏榜，每行 10 条
//  （LP 2740：一个分组十条差不多，滑不到的点「更多」）。
//  焦点区吃热门番组那行的前 10 条，不单独发请求；热门番组货架也完整显示这 10 条。
//
//  取数口径（LP 2733 / Ato 2734 / LP 2827）：
//  * 进页面先把缓存画出来，再后台刷新，冷启动不空页等网；
//  * 没过期的行不重新拉（热门番组 7 天，其余三行 15 天）；
//  * 轮播十个番补全后的文字条目信息随热门番组缓存一并落盘，跟着同一份过期时间更新；
//  * 支持下拉刷新强制重新拉取所有行与轮播条目详情。
//

import Foundation
import Observation

@MainActor
@Observable
final class PopularController {
    /// 每行条数。LP 定的「一个分组十条」。
    static let rowSize = 10
    /// 焦点区最多几张。
    static let heroLimit = 10

    private(set) var rows: [PopularRow] = []
    /// 每行货架需要抑制缩放源的重复番剧 ID 缓存（避免在视图 body 中逐帧重算）。
    private(set) var shelfSuppressedZoomIDs: [String: Set<Int>] = [:]
    /// 首屏还在等第一批数据（缓存和网络都还没结果）。
    private(set) var isLoading = true
    /// 四行全空且网络也失败。
    private(set) var isFailed = false

    /// 焦点区那几张：热门番组的前 10 条。
    ///
    /// 单独存一份供轮播字段补全使用；热门番组货架不剔除这些条目，仍完整显示这 10 条。
    private(set) var heroItems: [PopularPoster] = []

    private let cache: PopularRowCache
    /// 详情缓存（焦点区补简介复用这份，不另开一套）。
    private let subjectCache = BangumiSubjectCache.shared
    /// `load()` 在途去重任务，避免多处 `onAppear` / 重试并发拉取。
    private var loadTask: Task<Void, Never>?
    /// 下拉刷新在途去重任务。
    private var refreshTask: Task<Void, Never>?

    init(cache: PopularRowCache = .shared) {
        self.cache = cache
    }

    /// 四行的定义：键名、标题、过期时间。
    private struct RowSpec {
        let name: String
        let title: String
        let ttl: TimeInterval
        let list: PopularListSource
    }

    private var specs: [RowSpec] {
        [
            RowSpec(name: "season", title: String(localized: "本季新番"), ttl: PopularRowCache.TTL.slow, list: .season),
            RowSpec(name: "trending", title: String(localized: "热门番组"), ttl: PopularRowCache.TTL.fast, list: .trending),
            RowSpec(name: "ranked", title: String(localized: "综合排名"), ttl: PopularRowCache.TTL.slow, list: .ranked),
            // 收藏数变得慢，跟综合排名同档走慢缓存（Ato 2820）。
            RowSpec(name: "collected", title: String(localized: "收藏榜"), ttl: PopularRowCache.TTL.slow, list: .collected),
        ]
    }

    /// 某一行的缓存键（带镜像来源）。
    ///
    /// 本季新番、综合排名、收藏榜都带季度标签（LP 2983）：换季那一刻键就变了，
    /// 旧键自然失效、自动重取一次。热门番组不带——它本来就是 7 天一轮。
    private func cacheKey(for spec: RowSpec) -> String {
        let seasonScoped = spec.name == "season" || spec.name == "ranked" || spec.name == "collected"
        return PopularRowCache.key(
            spec.name,
            source: PopularRowCache.currentSource,
            extra: seasonScoped ? PopularRowCache.currentSeasonTag() : nil
        )
    }

    /// 用缓存把页面先画出来。返回是否画到了东西。
    @discardableResult
    func paintFromCache() -> Bool {
        // 已有数据时不重读磁盘、不覆写 rows，避免从详情页返回触发整页与所有缩放源全量重排。
        guard rows.isEmpty else { return true }
        var painted: [PopularRow] = []
        for spec in specs {
            let key = cacheKey(for: spec)
            guard let items = cache.items(for: key), !items.isEmpty else { continue }
            if spec.name == "trending" {
                enrichedHeroIDs.formUnion(cache.enrichedIDs(for: key))
            }
            painted.append(makeRow(spec, items: items))
        }
        guard !painted.isEmpty else { return false }
        setRows(painted)
        isLoading = false
        return true
    }

    /// 刷新：在途去重，仅拉取真正过期的行，未过期的行保持原样。
    func load() async {
        if let existing = refreshTask ?? loadTask {
            await existing.value
            return
        }
        if rows.isEmpty { isLoading = true }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(force: false)
        }
        loadTask = task
        await task.value
        loadTask = nil
    }

    /// 下拉刷新：忽略过期时间，强制重新拉取所有行及轮播十部番的条目文字信息。
    func refresh() async {
        if let existing = refreshTask {
            await existing.value
            return
        }
        if let existingLoad = loadTask {
            await existingLoad.value
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(force: true)
        }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    private func performLoad(force: Bool) async {
        let specs = self.specs
        let stale = force ? specs : specs.filter { !cache.isFresh(cacheKey(for: $0), ttl: $0.ttl) }
        guard !stale.isEmpty else {
            isLoading = false
            isFailed = rows.isEmpty
            // 四行都在缓存期内时先还原已缓存在本地的补全状态，再补一次缺失项。
            if let trendingSpec = specs.first(where: { $0.name == "trending" }) {
                enrichedHeroIDs.formUnion(cache.enrichedIDs(for: cacheKey(for: trendingSpec)))
            }
            await enrichAllHeroes(force: false)
            return
        }

        // 仅并行拉取真正过期的行（或下拉刷新时的全部行），未过期的行不发网络请求。
        let staleNames = Set(stale.map(\.name))
        let results = await withTaskGroup(of: (String, [PopularPoster]).self) { group in
            for spec in stale {
                let name = spec.name
                group.addTask {
                    let items = await Self.fetchRow(named: name)
                    return (name, items)
                }
            }
            var fetched: [String: [PopularPoster]] = [:]
            for await (name, items) in group {
                fetched[name] = items
            }
            return fetched
        }

        var trendingRefreshed = false
        var updated: [PopularRow] = []
        for spec in specs {
            let key = cacheKey(for: spec)
            if staleNames.contains(spec.name), let fresh = results[spec.name], !fresh.isEmpty {
                cache.store(fresh, for: key)
                if spec.name == "trending" { trendingRefreshed = true }
                updated.append(makeRow(spec, items: fresh))
            } else if let cached = cache.items(for: key), !cached.isEmpty {
                // 拉失败或本轮不用拉：有缓存就继续用旧的，别把已经画出来的行弄没。
                if spec.name == "trending" {
                    enrichedHeroIDs.formUnion(cache.enrichedIDs(for: key))
                }
                updated.append(makeRow(spec, items: cached))
            }
        }

        if trendingRefreshed {
            enrichedHeroIDs.removeAll()
        }
        if !updated.isEmpty || !force {
            setRows(updated)
        }
        isLoading = false
        isFailed = rows.isEmpty

        // 焦点区补简介（Ato 2761 破例）：补全后回写进热门番组缓存，随封面所在行一起过期。
        await enrichAllHeroes(force: force && trendingRefreshed)
    }

    private func setRows(_ newRows: [PopularRow]) {
        rows = newRows
        shelfSuppressedZoomIDs = Self.computeShelfSuppressedZoomIDs(for: newRows)
    }

    /// 为每行货架计算需要抑制缩放源的重复番剧 ID（只保留首次出现的那张，避免同 Namespace 冲突）。
    private static func computeShelfSuppressedZoomIDs(for rows: [PopularRow]) -> [String: Set<Int>] {
        var seen = Set<Int>()
        var result: [String: Set<Int>] = [:]
        for row in rows {
            var suppressed = Set<Int>()
            for poster in row.items {
                if !seen.insert(poster.id).inserted {
                    suppressed.insert(poster.id)
                }
            }
            result[row.id] = suppressed
        }
        return result
    }

    /// 把一组条目装成一行。
    ///
    /// 热门番组那行和焦点区展示同一批条目：焦点区取前 10 条，货架也直接取前 10 条，不做剔除。
    private func makeRow(_ spec: RowSpec, items: [PopularPoster]) -> PopularRow {
        guard spec.name == "trending" else {
            return PopularRow(id: spec.name, title: spec.title, items: items, list: spec.list)
        }
        setHeroItems(Array(items.prefix(Self.heroLimit)))
        return PopularRow(
            id: spec.name,
            title: spec.title,
            items: Array(items.prefix(Self.rowSize)),
            list: spec.list
        )
    }

    /// 换焦点区那一批时，把已经补到的字段留下来（LP 6741）。
    ///
    /// 从详情页返回会先拿缓存重画一遍，缓存里是趋势榜那批精简条目（无简介、无话数），
    /// 直接换上去，刚补好的集数就没了——「有 → 进详情 → 返回 → 没」就是这么来的。
    /// 同一张海报以新到的为准，新到的缺什么就用旧的补什么。
    private func setHeroItems(_ items: [PopularPoster]) {
        let known = Dictionary(heroItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        heroItems = items.map { fresh in
            guard let old = known[fresh.id] else { return fresh }
            var merged = fresh
            if merged.totalEpisodes == 0 { merged.totalEpisodes = old.totalEpisodes }
            if merged.summary.isEmpty { merged.summary = old.summary }
            if merged.airDate.isEmpty { merged.airDate = old.airDate }
            if merged.rating == 0 { merged.rating = old.rating }
            if merged.imageURL.isEmpty { merged.imageURL = old.imageURL }
            return merged
        }
    }

    // MARK: - 焦点区简介

    /// 已经从详情缓存里读过的条目，不重复读。
    private var enrichedHeroIDs: Set<Int> = []

    /// 给焦点区的某一张补上简介、年份、话数。
    ///
    /// 趋势榜给的是精简条目（无简介、无日期、无话数），完整信息只在详情接口里。
    /// 顺序是：热门缓存已存 → 详情缓存 → 没有才发一次请求。命中缓存时冷启动零额外请求。
    func enrichHero(_ id: Int, force: Bool = false) async {
        guard force || !enrichedHeroIDs.contains(id) else { return }

        // 缓存里有就直接用（详情页那份，24 小时有效，后台读盘不阻塞主线程）。
        if !force, let cached = await subjectCache.cachedItemAsync(for: id), !cached.summary.isEmpty {
            enrichedHeroIDs.insert(id)
            applyHeroDetail(cached)
            return
        }
        // 请求失败不记账：这一轮没拿到，下次进页面还能再试（LP 6737）。
        // 记在成功之后，而不是发请求之前——之前记在前面，一次失败就整场都不再补了。
        guard let fresh = await BangumiAPI.info(id: id) else { return }
        enrichedHeroIDs.insert(id)
        applyHeroDetail(fresh)
    }

    /// 焦点区轮播里的每一张并发补一次，不是只补第一张（LP 6737 / Ato 6738）：
    /// 轮播会自己往后翻，翻到没补过的那几张，集数就是空的——「有时有有时没有」就是这么来的。
    private func enrichAllHeroes(force: Bool = false) async {
        let ids = heroItems.map(\.id).filter { force || !enrichedHeroIDs.contains($0) }
        guard !ids.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask {
                    await self.enrichHero(id, force: force)
                }
            }
        }
        persistEnrichedHeroes()
    }

    /// 把补全后的十部轮播番剧文字条目信息回写进热门缓存，保持原有过期时间。
    private func persistEnrichedHeroes() {
        guard let trendingSpec = specs.first(where: { $0.name == "trending" }), !heroItems.isEmpty else { return }
        let heroIDs = Set(heroItems.map(\.id)).intersection(enrichedHeroIDs)
        guard !heroIDs.isEmpty else { return }
        let key = cacheKey(for: trendingSpec)
        cache.updateEnrichedItems(heroItems, enrichedIDs: heroIDs, for: key)
    }

    /// 把详情里的完整信息换回焦点区那一张，其他字段（封面地址）保持不动。
    private func applyHeroDetail(_ item: BangumiItem) {
        guard let itemIndex = heroItems.firstIndex(where: { $0.id == item.id }) else { return }
        let old = heroItems[itemIndex]
        var enriched = PopularPoster(item)
        if !old.imageURL.isEmpty {
            enriched.imageURL = old.imageURL
        }
        guard enriched != old else { return }
        heroItems[itemIndex] = enriched
    }

    // MARK: - 取数（不碰 UI 状态，方便并行）

    private static func fetchRow(named name: String) async -> [PopularPoster] {
        switch name {
        case "trending": return await fetchTrending()
        case "season": return await fetchSeason()
        case "ranked": return await fetchRanked()
        case "collected": return await fetchCollected()
        default: return []
        }
    }

    private static func fetchTrending() async -> [PopularPoster] {
        // 焦点区和货架都想展示同样的 10 条，只按两者中较大的条数拉一次。
        let limit = max(rowSize, heroLimit)
        let items = BangumiAcceleration.isMirrorEnabled
            ? await BangumiAPI.mirrorPopular(limit: limit, offset: 0)
            : await BangumiAPI.trends(limit: limit, offset: 0)
        return (items ?? []).map(PopularPoster.init)
    }

    private static func fetchSeason() async -> [PopularPoster] {
        let range = AnimeSeason.seasonRange(for: Date())
        let groups = await BangumiAPI.mirrorSeasonCalendar(start: range.start, end: range.end)
        // 接口按周一到周日分 7 组，铺一行就按星期顺序平铺。
        let flat = groups.flatMap { $0 }
        return flat.prefix(rowSize).map(PopularPoster.init)
    }

    private static func fetchRanked() async -> [PopularPoster] {
        let items = await BangumiAPI.ranked(limit: rowSize, offset: 0)
        return (items ?? []).map(PopularPoster.init)
    }

    private static func fetchCollected() async -> [PopularPoster] {
        let items = await BangumiAPI.collected(limit: rowSize, offset: 0)
        return (items ?? []).map(PopularPoster.init)
    }
}
