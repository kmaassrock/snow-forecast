import Foundation

struct WidgetSnapshot: Hashable, Sendable {                      // nil numbers print "–"
    let resortID: String, name: String, next7: Double?, tomorrow: Double?, last24: Double?, bars: [UpcomingDay], anyPowder: Bool, dataAge: TimeInterval?
}
enum WidgetTimeline {
    private static let powder = 6.0                              // SnowMath lives in Engine, which the widget doesn't compile

    /// One entry now and one at the mountain's midnight. "Tomorrow" follows the clock, never the feed's old todayStr.
    static func entries(_ r: Resort, feed: UpcomingFeed?, now: Date) -> [(date: Date, snapshot: WidgetSnapshot)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = r.timeZone
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        return [now, midnight].map { ($0, snapshot(r, feed, at: $0)) }
    }

    private static func snapshot(_ r: Resort, _ feed: UpcomingFeed?, at time: Date) -> WidgetSnapshot {
        let age = ISOTime.date(feed?.generated).map { max(0, time.timeIntervalSince($0)) }
        func blank() -> WidgetSnapshot { WidgetSnapshot(resortID: r.id, name: r.name, next7: nil, tomorrow: nil, last24: nil, bars: [], anyPowder: false, dataAge: age) }
        guard let entry = feed?.resorts[r.id], entry.stale != true, let built = entry.todayStr else { return blank() }
        let today = max(built, String(WebMath.nowLocalHour(r.tz, now: time).prefix(10))), tomorrow = WebMath.addDays(today, 1)
        let week = Array((entry.days ?? []).filter { $0.date >= today }.prefix(7)), ahead = week.filter { $0.date > today }
        guard !week.isEmpty else { return blank() }
        // The feed's own total belongs to the day it was made. After midnight, add up the days that are left.
        let next7 = built == today ? entry.next7 : week.reduce(0) { $0 + $1.snow }
        return WidgetSnapshot(resortID: r.id, name: r.name, next7: next7, tomorrow: ahead.first { $0.date == tomorrow }?.snow,
                              last24: (age ?? .infinity) < 86_400 ? entry.recent24?.inches : nil, bars: ahead, anyPowder: week.contains { $0.snow >= powder }, dataAge: age)
    }
}
