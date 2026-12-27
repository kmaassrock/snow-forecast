import SwiftUI

/// The Daily tab (02 §4.3): powder rating, daily forecast, forecaster notes, lift hours, snowmaking.
struct DailySection: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            if let c = env.mountain.context() {
                let router = env.router, open: (DayKey) -> Void = { router.sheet = .dayDetail($0) }
                DailyPowderGrid(context: c, open: open)
                DailyForecastCard(context: c, trend: env.extras.trend, open: open)
                if DailyText.hasForecasters(c.resort), let notes = env.extras.discussion {
                    DailyForecasterNotesCard(discussion: notes).id(c.resort.id)
                }
                DailyLiftHoursChart(context: c, rangePending: env.mountain.rangePending, open: open).id(c.resort.id)
                DailySnowmakingCard(context: c)
            } else {
                placeholders
            }
        }
        .onChange(of: linkedDay, initial: true) { _, day in
            guard let day else { return }
            env.router.selectedDay = nil                         // once, so coming back to Daily doesn't open it again
            env.router.sheet = .dayDetail(day)
        }
    }

    /// The day a link asked for, once its forecast is here.
    private var linkedDay: DayKey? {
        guard let day = env.router.selectedDay, env.router.resortID == env.mountain.resort.id else { return nil }
        return env.mountain.context()?.upcoming.contains { $0.date == day } == true ? day : nil
    }

    /// The cards at about their final heights, so nothing jumps when the forecast lands.
    private var placeholders: some View {
        ForEach([("Powder rating", 150.0), ("Daily forecast", 900.0), ("Before & during lift hours", 300.0), ("Snowmaking weather", 130.0)], id: \.0) { title, height in
            Card(title: title) {
                RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).fill(SnowTheme.C.surface2).frame(height: height)
                    .accessibilityElement().accessibilityLabel("Loading")
            }
        }
    }
}

/// Fifteen ski days, one row each.
struct DailyForecastCard: View {
    let context: MountainContext
    let trend: ForecastTrendFeed?
    let open: (DayKey) -> Void

    var body: some View {
        let days = Array(context.upcoming.prefix(15))
        Card(title: "Daily forecast", hint: "Tap a day for details") {
            VStack(spacing: 0) {
                ForEach(days) { d in
                    if d.id != days.first?.id { DailyHairline() }
                    DailyRowView(day: d, context: context, trend: trend) { open(d.date) }
                }
            }
        }
    }
}

struct DailyHairline: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Rectangle().fill(contrast == .increased ? SnowTheme.C.ink3 : SnowTheme.C.hairline).frame(height: 0.5).accessibilityHidden(true)
    }
}

/// Small words and symbols shared by the Daily and Hourly tabs.
enum DailyText {
    static func whole(_ x: Double) -> Int { Int(WebMath.round(x)) }
    static func isWeekend(_ day: DayKey) -> Bool { [0, 6].contains(WebMath.weekday(day)) }
    /// "12/26"
    static func monthDay(_ day: DayKey) -> String { "\(Int(day.dropFirst(5).prefix(2)) ?? 0)/\(Int(day.suffix(2)) ?? 0)" }
    /// dayLabel().short: "Today", "Tmw", "Fri"
    static func short(_ day: DayKey, today: DayKey) -> String {
        day == today ? "Today" : day == WebMath.addDays(today, 1) ? "Tmw" : Format.weekday(day)
    }
    /// dayLabel().long: "Today 12/23", "Tomorrow 12/24", "Fri 12/26"
    static func long(_ day: DayKey, today: DayKey) -> String {
        (day == today ? "Today" : day == WebMath.addDays(today, 1) ? "Tomorrow" : Format.weekday(day)) + " " + monthDay(day)
    }
    /// "Today, Tuesday, December 23"
    static func spokenDay(_ day: DayKey, today: DayKey) -> String {
        (day == today ? "Today, " : day == WebMath.addDays(today, 1) ? "Tomorrow, " : "") + Format.fullDay(day)
    }
    /// Canada has no National Weather Service office.
    static func hasForecasters(_ r: Resort) -> Bool { !["BC", "AB", "QC"].contains(r.state) }

    /// icon(): what falls decides first, then the cloud.
    static func symbol(snow: Double, rainIn: Double, cloud: Double, isMix: Bool) -> (name: String, spoken: String) {
        if isMix { return ("cloud.sleet.fill", "rain and snow mix") }
        if snow >= 0.5 { return ("cloud.snow.fill", "snow") }
        if rainIn >= 0.05 { return ("cloud.rain.fill", "rain") }
        if snow >= 0.1 { return ("cloud.snow.fill", "light snow") }
        return cloud < 20 ? ("sun.max.fill", "sunny") : cloud < 75 ? ("cloud.sun.fill", "partly cloudy") : ("cloud.fill", "cloudy")
    }
    static func symbol(_ d: DayForecast) -> (name: String, spoken: String) {
        symbol(snow: d.snow, rainIn: d.rainIn, cloud: d.cloud, isMix: ScoringEngine.flags(d).contains { $0.key == "mix" })
    }
    static func wind(_ dir: Double?, _ mph: Double) -> String { [dir.map(Format.compass), "\(whole(mph))"].compactMap { $0 }.joined(separator: " ") }
    static func spokenWind(_ dir: Double?, _ mph: Double) -> String {
        let names = ["N": "north", "NE": "northeast", "E": "east", "SE": "southeast", "S": "south", "SW": "southwest", "W": "west", "NW": "northwest"]
        let from = dir.flatMap { names[Format.compass($0)] }.map { $0 + " " } ?? ""
        return "\(from)wind \(whole(mph)) miles per hour"
    }
}
