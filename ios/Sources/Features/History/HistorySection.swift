import SwiftUI

/// The History tab (02 §4.6): a station's season against last season and average, and the last 15 days of weather.
struct HistorySection: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            HistorySeasonCard()
            HistoryPastWeatherCard(resort: env.mountain.resort, elevation: env.mountain.elevation)
                .id(env.mountain.resort.id)                      // another mountain starts folded shut, so browsing fetches nothing
        }
    }
}

/// Everything the season card prints (history.js loadHistory).
struct HistorySeasonData: Equatable {
    struct Tile: Equatable, Identifiable { let id: String, value: String, source: String?, isPowder: Bool }
    let station: Station, startYear: Int, isCurrent: Bool
    let days: [SeasonDay], previous: [SeasonDay], average: [Double?]          // average is empty when the station has none
    let tiles: [Tile], lastIndex: Int?, averageLabel: String, note: String

    init(station: Station, startYear y: Int, currentSeason: Int, today: DayKey, depths: [DayKey: Double], normal: SeasonNormalsFeed.Station?) {
        let days = HistoryAnalyzer.series(depths, startYear: y, today: today), previous = HistoryAnalyzer.series(depths, startYear: y - 1, today: today)
        let average = normal?.avg.map { HistoryAnalyzer.average($0, for: days) } ?? []
        let isCurrent = y == currentSeason, i = days.lastIndex { $0.depth != nil }, last = i.map { days[$0] }
        func whole(_ v: Double) -> String { "\(Int(WebMath.round(v)))\"" }

        let peak = days.reduce(nil as SeasonDay?) { ($1.depth ?? -1) > ($0?.depth ?? -1) ? $1 : $0 }
        let biggest = days.reduce(nil as SeasonDay?) { $1.newSnow > ($0?.newSnow ?? 0) ? $1 : $0 }
        let depthNote = [i.flatMap { previous.indices.contains($0) ? previous[$0].depth : nil }.map { "\(isCurrent ? "last season" : "season before") \(whole($0))" },
                         i.flatMap { average.indices.contains($0) ? average[$0] : nil }.map { "avg \(whole($0))" }].compactMap { $0 }.joined(separator: " · ")
        // "By now" only while the latest reading is current; otherwise name the day it's counted to.
        func powder(_ inches: Double, _ normals: [Double]?) -> Tile {
            let usual = last.flatMap { HistoryAnalyzer.powderNormal(normals, on: $0.date) }.map { n in n >= 9.95 ? "\(Int(WebMath.round(n)))" : Self.trimmed(WebMath.round(n * 10) / 10) }
            let when = last.map { d in
                d.date.hasSuffix("-06-30") ? "season normal" : isCurrent && d.date >= WebMath.addDays(today, -2) ? "normal by now" : "normal by \(Format.shortDate(d.date))"
            } ?? ""
            let count = HistoryAnalyzer.powderDays(days, atLeast: inches)
            return Tile(id: "Powder days (\(Int(inches))\"+)", value: last == nil ? "–" : "\(count)", source: usual.map { "\(when) \($0)" } ?? "measured at \(station.name)", isPowder: count > 0)
        }
        tiles = [
            Tile(id: "Season new snow", value: whole(SnowMath.sum(days, \.newSnow)), source: "from depth gains", isPowder: false),
            Tile(id: last.map { $0.date == today ? "Depth today" : "Depth \(Format.shortDate($0.date))" } ?? "Depth", value: last?.depth.map(whole) ?? "–", source: depthNote.isEmpty ? nil : depthNote, isPowder: false),
            Tile(id: "Peak depth", value: peak?.depth.map(whole) ?? "–", source: peak.map { Format.shortDate($0.date) }, isPowder: false),
            Tile(id: "Biggest day", value: biggest.map { whole($0.newSnow) } ?? "–", source: biggest.map { Format.shortDate($0.date) }, isPowder: SnowTheme.isPowder(biggest?.newSnow ?? 0)),
            powder(6, normal?.p6), powder(12, normal?.p12),
        ]
        averageLabel = normal.map { n in
            average.isEmpty ? "Only \(n.seasons) full season\(n.seasons == 1 ? "" : "s") on record, too few for an average" : "Avg of \(n.seasons) seasons"
        } ?? "No long-term average for this station yet"

        var note = "Station: \(station.name) (\(WebMath.grouped(WebMath.round(SnowMath.mToFt(station.elev)))) ft)."
        if !average.isEmpty, let n = normal {
            note += " Average covers \(n.seasons) seasons" + (n.first.flatMap { a in n.last.map { ", \(HistoryAnalyzer.seasonName(a)) to \(HistoryAnalyzer.seasonName($0))" } } ?? "") + "."
        }
        note += " Powder days are days the depth there rose 6\" or 12\" or more from one daily reading to the next\(last != nil && normal?.p6 != nil ? ", and the normal is counted the same way" : "")."
        note += " Snow settles as it piles up, so depth gains miss some of what fell. Resorts measure new snow on a cleared board several times a day, so their reported totals usually run higher than this."
        self.note = note
        self.station = station; startYear = y; self.isCurrent = isCurrent; self.days = days; self.previous = previous; self.average = average; lastIndex = i
    }
    private static func trimmed(_ x: Double) -> String { x == x.rounded() ? "\(Int(x))" : WebMath.fixed(x, 1) }
}

struct HistorySeasonCard: View {
    @Environment(AppEnvironment.self) private var env
    @State private var pick: Pick?                               // sticks only for the mountain it was made on
    @State private var loaded: Loaded?
    @State private var attempt = 0

    private struct Pick { let resortID: String, year: Int }
    private struct Loaded { let resortID: String, key: String, data: HistorySeasonData?, stale: String?, error: String? }

    var body: some View {
        let resort = env.mountain.resort, today = String(WebMath.nowLocalHour(resort.tz, now: .now).prefix(10)), current = HistoryAnalyzer.skiSeason(of: today)
        let year = pick?.resortID == resort.id ? pick?.year ?? current : current, station = station(resort), key = "\(resort.id)|\(station?.id ?? "")|\(year)"
        Card(title: "Snowfall history") {
            if station != nil { menu(resort, year, current) }
        } content: {
            if station == nil {
                ContentUnavailableView("No snow station", systemImage: "ruler", description: Text("There's no snow station near \(resort.name), so no history is available."))
            } else if let loaded, loaded.key == key, let error = loaded.error {
                ModelsRetry(text: error) { attempt += 1 }.frame(minHeight: 160, alignment: .top)
            } else if let loaded, loaded.resortID == resort.id, let data = loaded.data {
                content(data, loaded.stale).opacity(loaded.key == key ? 1 : 0.6)      // the season on screen stays until the new one lands
            } else { placeholder }
        }
        .task(id: "\(key)|\(attempt)") { if let station { await load(resort, station, year, current, today, key) } }
    }

    private func station(_ r: Resort) -> Station? {
        let choices = r.stationChoices, id = env.settings.stationPicks[r.id]
        return choices.first { $0.id == id } ?? choices.first
    }
    private func menu(_ resort: Resort, _ year: Int, _ current: Int) -> some View {
        FilterMenu(title: "\(HistoryAnalyzer.seasonName(year)) season") {
            Picker("Season", selection: Binding { year } set: { pick = Pick(resortID: resort.id, year: $0) }) {
                ForEach((0..<8).map { current - $0 }, id: \.self) { Text("\(HistoryAnalyzer.seasonName($0)) season").tag($0) }
            }
        }
        .fixedSize()
        .accessibilityLabel("Season, \(HistoryAnalyzer.seasonName(year).replacingOccurrences(of: "–", with: " to "))")
    }

    @ViewBuilder private func content(_ d: HistorySeasonData, _ stale: String?) -> some View {
        StatGrid {
            ForEach(d.tiles) { StatTile(value: $0.value, label: $0.id, source: $0.source, valueColor: $0.isPowder ? SnowTheme.C.powder : SnowTheme.C.ink) }
        }
        HistorySeasonChart(data: d)
        if let stale {
            Label(stale, systemImage: "clock.badge.exclamationmark").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.warn).fixedSize(horizontal: false, vertical: true)
        }
        SourceNote(text: d.note)
    }
    /// The finished card's shape, so nothing below moves when the readings land.
    private var placeholder: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            Text("Loading station history…").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            StatGrid { ForEach(0..<6, id: \.self) { _ in StatTile(value: "00\"", label: "Season new snow", source: "from depth gains") } }.redacted(reason: .placeholder).accessibilityHidden(true)
            RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).fill(SnowTheme.C.surface2).frame(height: 340).accessibilityHidden(true)
        }
    }

    private func load(_ resort: Resort, _ station: Station, _ year: Int, _ current: Int, _ today: DayKey, _ key: String) async {
        if loaded?.key == key, loaded?.error != nil { loaded = nil }                     // trying again
        async let normals = env.services.feeds.load(.seasonNormals, policy: .ifStale)
        do {
            let depths = try await env.services.stations.seasonDepths(station, from: "\(year - 1)-09-30", to: "\(year + 1)-06-30")
            let normal = await normals?.value.stations[station.id]
            guard !Task.isCancelled else { return }
            let data = HistorySeasonData(station: station, startYear: year, currentSeason: current, today: today, depths: depths, normal: normal)
            // Only this season can go stale; a past one simply ended.
            let latest = depths.keys.max(), stale = year == current ? latest.flatMap { $0 < WebMath.addDays(today, -3) ? "Latest station reading: \(Format.shortDate($0)) \($0.prefix(4))." : nil } : nil
            loaded = Loaded(resortID: resort.id, key: key, data: data, stale: stale, error: nil)
        } catch {
            guard !Task.isCancelled else { return }
            let offline = error as? ServiceError == .offline
            loaded = Loaded(resortID: resort.id, key: key, data: nil, stale: nil, error: "Couldn't load station history. \(offline ? "Check your connection and try again." : "The station service may be busy.")")
        }
    }
}
