import Foundation

enum TimelineColumn {
    static let lateNightHourLimit = 6

    static func weekday(bangumiWeekday: Int, updateEpochMs: Int?) -> Int {
        let base = min(7, max(1, bangumiWeekday))
        guard let epoch = updateEpochMs else { return base }
        let date = Date(timeIntervalSince1970: Double(epoch) / 1000)
        let hour = Calendar.current.component(.hour, from: date)
        guard hour < lateNightHourLimit else { return base }
        return base % 7 + 1
    }

    @MainActor
    static func weekday(bangumiWeekday: Int, airTimeOf subjectID: Int) -> Int {
        weekday(
            bangumiWeekday: bangumiWeekday,
            updateEpochMs: BangumiAirTimeService.shared.nextUpdateEpoch(for: subjectID)
        )
    }

    /// 把 Bangumi 原始星期桶（周一…周日）按深夜档规则重新分到 7 列，第 0 个元素是周一。
    @MainActor
    static func regrouped(_ days: [[BangumiItem]]) -> [[BangumiItem]] {
        var grouped: [[BangumiItem]] = Array(repeating: [], count: 7)
        for (day, items) in days.enumerated() where day < 7 {
            for item in items {
                let column = weekday(bangumiWeekday: day + 1, airTimeOf: item.id)
                grouped[column - 1].append(item)
            }
        }
        return grouped
    }
}

@MainActor
enum TimelineWeekdayCache {
    private(set) static var columns: [Int: Int] = [:]

    static func replace(with grouped: [[BangumiItem]]) {
        var next: [Int: Int] = [:]
        for (day, items) in grouped.enumerated() {
            for item in items {
                next[item.id] = day + 1
            }
        }
        columns = next
    }

    static func weekday(of bangumiID: Int) -> Int? {
        columns[bangumiID]
    }
}
