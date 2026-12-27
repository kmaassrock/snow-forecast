import SwiftUI

/// The resort's own numbers first, the station's where it has none, field by field (app.js renderSnowReport).
struct SummarySnowReportCard: View {
    @Environment(AppEnvironment.self) private var env
    @State private var hasWaited = false

    private struct Cell: Identifiable { let label: String, value: String, source: String; var id: String { label } }

    var body: some View {
        let r = env.mountain.resort, report = env.extras.report, station = env.extras.station, picked = pickedStation(r)
        let cells = cells(report, station)
        Card(title: "Snow report") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                if cells.isEmpty {
                    Text(emptyText(r, picked)).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2).fixedSize(horizontal: false, vertical: true)
                } else {
                    StatGrid { ForEach(cells) { StatTile(value: $0.value, label: $0.label, source: $0.source) } }
                }
                let sources = sources(r, report, station), link = reportLink(r, report)
                if !sources.isEmpty || link != nil { SourceNote(text: sources, link: link) }
                if r.stationChoices.count >= 2 { measuredAt(r, picked) }
            }
        }
        .task(id: "\(r.id) \(picked?.id ?? "")") {               // a slow station isn't a silent one
            hasWaited = false
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { hasWaited = true }
        }
    }

    // MARK: Numbers

    private func cells(_ rep: ResortReport?, _ st: StationReport?) -> [Cell] {
        var out: [Cell] = []
        func percent(_ v: Double) -> String { "\(Int(WebMath.round(v)))%" }
        if let v = rep?.new24 { out.append(Cell(label: "Last 24 hours", value: Format.inches(v), source: "resort report")) }
        else if let v = st?.h24 { out.append(Cell(label: "Last 24 hours", value: Format.inches(v), source: "station")) }
        if let v = rep?.baseDepth { out.append(Cell(label: "Base depth", value: Format.inches(v), source: rep?.depthSrc.flatMap { $0.isEmpty ? nil : $0 } ?? "resort · mid-mountain")) }
        else if let v = st?.depth { out.append(Cell(label: "Snow depth", value: Format.inches(v), source: "station")) }
        if let v = rep?.season { out.append(Cell(label: "Season snowfall", value: Format.inches(v), source: "resort report")) }
        else if let v = st?.season { out.append(Cell(label: "Season snowfall", value: Format.inches(v), source: "station, since Oct 1")) }
        if let v = st?.pctNormal { out.append(Cell(label: "Snowpack vs. normal", value: percent(v), source: "snow water, 1991–2020")) }
        if let v = rep?.pctOpen {
            out.append(Cell(label: "Terrain open", value: percent(v), source: rep?.liftsOpen.map { "\(Int(WebMath.round($0))) lifts" } ?? "resort report"))
        }
        return out
    }
    private func emptyText(_ r: Resort, _ s: Station?) -> String {
        guard let s else { return "No snow report or nearby snow station for \(r.name)." }
        if s.source == .eccc { return "\(s.name) (Environment Canada) publishes a week or more late, so there's no current report. Its season history is on the History tab." }
        return hasWaited ? "No current reading from the \(s.name) station." : "Checking the \(s.name) station…"
    }

    // MARK: Sources

    private func sources(_ r: Resort, _ rep: ResortReport?, _ st: StationReport?) -> String {
        var notes: [String] = []
        if let rep {
            let when = rep.reportedAt.flatMap(SummaryClock.instant).map { "reported \(SummaryClock.weekdayTime($0, r))" }
                ?? SummaryClock.instant(rep.fetchedAt).map { "checked \(SummaryClock.weekdayTime($0, r))" }
            notes.append(["\(r.name) snow report", when].compactMap { $0 }.joined(separator: ", "))
        }
        if let s = st?.station { notes.append("\(s.name) \(kind(s)) (\(feet(s)) ft)") }
        return notes.isEmpty ? "" : "Sources: \(notes.joined(separator: " · "))."
    }
    private func reportLink(_ r: Resort, _ rep: ResortReport?) -> (title: String, url: URL)? {
        if let url = rep.flatMap({ URL(string: $0.source) }), url.isWeb { return ("\(r.name) snow report", url) }
        return env.catalog.reportLinks[r.id].flatMap { URL(string: $0) }.map { ("\(r.name)'s own snow report", $0) }
    }
    private func kind(_ s: Station) -> String {
        switch s.source {
        case .snotel: "SNOTEL station"; case .cdec: "state snow sensor"; case .asws: "BC snow station"
        case .acis: "NOAA weather station"; case .eccc: "Environment Canada station"
        }
    }
    private func feet(_ s: Station) -> String { WebMath.grouped(WebMath.round(SnowMath.mToFt(s.elev))) }

    // MARK: Measured at

    private func pickedStation(_ r: Resort) -> Station? {
        let choices = r.stationChoices, id = env.settings.stationPicks[r.id]
        return choices.first { $0.id == id } ?? choices.first
    }
    private func title(_ s: Station, _ r: Resort) -> String {
        let lat = r.base.count == 2 ? r.base[0] : r.lat, lon = r.base.count == 2 ? r.base[1] : r.lon
        let miles = Int(WebMath.round(SnowMath.distanceKm(lat, lon, s.lat, s.lon) * 0.621))
        return "\(s.name) · \(miles) mi · \(feet(s)) ft\(s.id == r.stationChoices.first?.id ? " (default)" : "")"
    }
    /// The default is stored as no pick at all. RootView reloads the station and the lists when this changes.
    private func pick(_ r: Resort) -> Binding<String> {
        let settings = env.settings, first = r.stationChoices.first?.id
        return Binding { pickedStation(r)?.id ?? "" } set: { id in
            if id == first { settings.stationPicks.removeValue(forKey: r.id) } else { settings.stationPicks[r.id] = id }
        }
    }
    private func measuredAt(_ r: Resort, _ picked: Station?) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Menu {
                Picker("Measured at", selection: pick(r)) { ForEach(r.stationChoices) { Text(title($0, r)).tag($0.id) } }.pickerStyle(.inline)
            } label: {
                HStack(spacing: SnowTheme.Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Measured at").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                        Text(picked.map { title($0, r) } ?? "").font(SnowTheme.F.body.weight(.medium)).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.accent)
                }
                .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, SnowTheme.Space.s).frame(minHeight: 52)
                .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Measured at").accessibilityValue(picked.map { title($0, r).spoken } ?? "")
            SourceNote(text: "Stations off the hill can read high or low. Your pick changes the measured snow on this iPhone; the forecast stays tuned to the default.")
        }
    }
}
