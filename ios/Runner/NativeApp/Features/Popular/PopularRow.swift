import Foundation

enum PopularListSource: Hashable, Sendable {
    case trending
    case season
    case ranked
    case collected
    case tag(String)

    var title: String {
        switch self {
        case .trending: String(localized: "热门番组")
        case .season: String(localized: "本季新番")
        case .ranked: String(localized: "综合排名")
        case .collected: String(localized: "收藏榜")
        case .tag(let tag): tag
        }
    }
}

/// 首页「本季新番」与「更多」列表共用的展示顺序：
/// 先按时间表同一套规则重新分组（凌晨 6 点前的深夜档顺延到后一天，尚未加载 airTime 的番回落到原始星期），
/// 再从今天对应的放送星期开始循环往后排（今天 → 明天 → … → 昨天），同一天内按评分从高到低，没出分的排在该天末尾。
enum SeasonShelfOrder {
    @MainActor
    static func ordered(_ days: [[BangumiItem]], today: Date = Date()) -> [BangumiItem] {
        let grouped = TimelineColumn.regrouped(days)
        let start = max(0, min(6, DateTimeHelper.isoWeekday(today) - 1))
        var seen = Set<Int>()
        var result: [BangumiItem] = []
        for offset in 0..<7 {
            let day = (start + offset) % 7
            var ranked: [(index: Int, item: BangumiItem)] = []
            for (index, item) in grouped[day].enumerated() where seen.insert(item.id).inserted {
                ranked.append((index, item))
            }
            ranked.sort { lhs, rhs in
                let left = lhs.item.ratingScore
                let right = rhs.item.ratingScore
                let leftScored = left > 0
                let rightScored = right > 0
                if leftScored != rightScored { return leftScored }
                if leftScored, left != right { return left > right }
                return lhs.index < rhs.index
            }
            result.append(contentsOf: ranked.map { $0.item })
        }
        return result
    }
}

struct PopularRow: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var items: [PopularPoster]
    var list: PopularListSource?

    init(id: String, title: String, items: [PopularPoster], list: PopularListSource?) {
        self.id = id
        self.title = title
        self.items = items
        self.list = list
    }
}
