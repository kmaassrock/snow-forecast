import Foundation

/// A ranked mountain. `entry` is nil when its days don't include today, so an old forecast never passes for a current one (01 §4.4).
struct UpcomingListEntry: Identifiable {
    let resort: Resort, entry: ResortUpcoming?, driveSeconds: Double?
    var id: String { resort.id }

    /// The web's order, with mountains whose numbers can't be shown moved last.
    static func ranked(_ feed: UpcomingFeed, catalog: Catalog, filter: UpcomingFilter, sort: UpcomingSort, drive: DriveTimes?, now: Date) -> [UpcomingListEntry] {
        let all = UpcomingAnalyzer.rows(feed, catalog: catalog, filter: filter, sort: sort, drive: drive).map { row in
            UpcomingListEntry(resort: row.resort, entry: row.entry.flatMap { UpcomingAnalyzer.isCurrent($0, row.resort, now: now) ? $0 : nil }, driveSeconds: row.driveSeconds)
        }
        return sort == .drive ? all : all.filter { $0.entry != nil } + all.filter { $0.entry == nil }
    }
}

enum UpcomingText {
    static func measured(_ m: MeasuredSnow?) -> String { m.map { ($0.est == true && $0.inches != nil ? "~" : "") + Format.inches($0.inches) } ?? "–" }

    // MARK: Windows on the map

    static func title(_ w: StormWindow) -> String { switch w { case .past24: "Last 24h"; case .next24: "Next 24h"; case .next3: "Next 3 days"; case .next7: "Next 7 days" } }
    static func long(_ w: StormWindow) -> String { switch w { case .past24: "last 24 hours"; case .next24: "next 24 hours"; case .next3: "next 3 days"; case .next7: "next 7 days" } }
    static func amount(_ e: ResortUpcoming?, _ w: StormWindow) -> String {
        w == .past24 ? measured(e?.recent24) : Format.inches(e.flatMap { UpcomingAnalyzer.amount($0, w) })
    }

    // MARK: Sorts

    static let sortGroups: [(title: String, sorts: [UpcomingSort])] = [
        ("Snow coming", [.next7, .tomorrow]), ("Snow that already fell", [.recent24, .recent48, .recent7, .season]), ("Other", [.drive])]
    static func title(_ s: UpcomingSort) -> String {
        switch s {
        case .next7: "Next 7 days"
        case .tomorrow: "By 9 am tomorrow"
        case .recent24: "Last 24 hours"
        case .recent48: "Last 48 hours"
        case .recent7: "Last 7 days"
        case .season: "Season so far"
        case .drive: "Drive time"
        }
    }
    /// The small number under next 7 days: whatever the list is sorted by, or the last 48 hours.
    static func second(_ e: UpcomingListEntry, _ sort: UpcomingSort) -> String {
        let x = e.entry
        switch sort {
        case .next7, .recent48: return measured(x?.recent48) + " last 48h"
        case .tomorrow: return Format.inches(x?.tomorrowBy9) + " by 9 am"
        case .recent24: return measured(x?.recent24) + " last 24h"
        case .recent7: return measured(x?.recent7) + " last 7 days"
        case .season: return measured(x?.season) + " season" + (x?.pctNormal.map { "\n\(Int(WebMath.round($0)))% of normal" } ?? "")
        case .drive: return e.driveSeconds.map { Format.drive($0) + " drive" } ?? "no route"
        }
    }

    // MARK: Pieces

    static func made(_ feed: UpcomingFeed) -> Date? {
        (try? Date(feed.generated, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(feed.generated, strategy: .iso8601))
    }
    /// "±300 m", "±5 km"
    static func accuracy(_ meters: Double) -> String { meters >= 1000 ? "±\(Int(WebMath.round(meters / 1000))) km" : "±\(Int(WebMath.round(meters))) m" }
    /// "today", "tomorrow", "on Sat Dec 27", by the phone's calendar
    static func onDay(_ day: DayKey, today: DayKey) -> String {
        day == today ? "today" : day == WebMath.addDays(today, 1) ? "tomorrow" : "on \(Format.dayAndDate(day))"
    }
}
