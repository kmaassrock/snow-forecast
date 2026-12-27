import SwiftUI

/// Three days of snow depth at every station near the mountain (app.js nearbyStationsHTML). Nothing loads until it's opened.
struct MountainInfoStationsCard: View {
    private struct Loaded { let rows: [NearbyStationRow], at: Date }
    let resort: Resort
    @Environment(AppEnvironment.self) private var env
    @State private var loaded: Loaded?

    var body: some View {
        DisclosureCard(title: "Nearby stations, hour by hour",
                       hint: "Snow depth over the last 3 days at every snow station near this mountain, not just the one the Snow Report uses.") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.l) {
                if let loaded { list(loaded) } else {
                    HStack(spacing: SnowTheme.Space.s) { ProgressView(); MountainInfoHint("Loading station readings…") }.frame(minHeight: SnowTheme.minTarget)
                }
            }
            .task {                                              // the card builds this only while open; readings are kept 20 minutes
                if let loaded, Date.now.timeIntervalSince(loaded.at) < 1200 { return }
                let now = Date.now, rows = await env.services.stations.nearby(resort, now: now)
                if !Task.isCancelled { loaded = Loaded(rows: rows, at: now) }
            }
        }
    }

    @ViewBuilder private func list(_ l: Loaded) -> some View {
        let missing = l.rows.compactMap { row -> String? in if case .missing(let why) = row.kind { "\(row.station.name) (\(why))" } else { nil } }
        let shown = l.rows.filter { if case .missing = $0.kind { false } else { true } }
        if shown.isEmpty { MountainInfoHint("None of the stations near \(resort.name) has a recent reading right now.") }
        ForEach(shown) { row in
            MountainInfoStationRow(row: row, resort: resort, now: l.at, tag: tag(row.station))
            Divider().overlay(SnowTheme.C.hairline)
        }
        if !missing.isEmpty { MountainInfoHint("No recent readings from \(missing.joined(separator: ", ")).") }
        if !shown.isEmpty {
            SourceNote(text: "Each line is snow depth over the last 3 days, oldest on the left; the faint marks are 48 and 24 hours ago. The 24 and 48 hour changes are in snow depth, so settling snow can show as a small drop, and sensors wobble by an inch or so. A ~ means part of the change comes from a once-a-day reading. Distances are from the base area. Stations off the hill can read high or low.")
        }
    }
    private func tag(_ s: Station) -> String? {
        s.id == resort.stations.first?.id ? "default" : s.id == env.settings.stationPicks[resort.id] ? "your pick" : nil
    }
}

struct MountainInfoStationRow: View {
    let row: NearbyStationRow, resort: Resort, now: Date, tag: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isDaily: Bool { if case .daily = row.kind { true } else { false } }
    private var noun: String { isDaily ? "new snow" : "change" }

    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                FlowLayout(spacing: 6) {
                    Text(row.station.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                    if let tag {
                        Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(SnowTheme.C.ink2).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous))
                    }
                }
                Text(place).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
            }
            MountainInfoDepthLine(points: row.points, now: now)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: SnowTheme.Space.s))
            layout {
                number(Self.change(row.d24, row.approx24), "24 hr \(noun)", up: (row.d24 ?? 0) >= 1)
                number(Self.change(row.d48, row.approx48), "48 hr \(noun)", up: (row.d48 ?? 0) >= 1)
                number(Format.inches(row.depth), "on the ground", up: false)
            }
            Text(foot).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
    private func number(_ value: String, _ label: String, up: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(up ? SnowTheme.C.good : SnowTheme.C.ink)
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Text

    private var place: String {
        let s = row.station, lat = resort.base.first ?? resort.lat, lon = resort.base.count > 1 ? resort.base[1] : resort.lon
        let miles = Int(WebMath.round(SnowMath.distanceKm(lat, lon, s.lat, s.lon) / 1.609344))
        return "\(miles) mi · \(Format.feet(meters: s.elev)) · \(Self.network(s.source))"
    }
    private var foot: String {
        var parts: [String] = []
        if let last = row.points.last?.at {
            // An observer's reading is stamped midnight, standard time, at the start of the morning it was taken.
            parts.append(isDaily ? "Read the morning of \(MountainInfoTime.day(last.addingTimeInterval(6 * 3600), resort.timeZone))" : "Last reading \(MountainInfoTime.dayAndClock(last, resort.timeZone))")
        }
        if let t = row.tempF { parts.append("\(Int(WebMath.round(t)))°F") }
        switch row.kind {
        case .mixed: parts.append("Hour by hour for the last 30 hours, once a day before that. Our copy of this network updates every 3 hours.")
        case .daily: parts.append("Read once a day by an observer. The 24 and 48 hour numbers are the new snow they measured.")
        case .hourly, .missing: break
        }
        return parts.joined(separator: " · ")
    }
    private var spoken: String {
        [row.station.name, tag, place.spoken.replacing(/\bmi\b/) { _ in "miles" },
         "24 hour \(noun), \(Self.spokenChange(row.d24, row.approx24))", "48 hour \(noun), \(Self.spokenChange(row.d48, row.approx48))",
         row.depth.map { "\(Format.spokenInches($0)) on the ground" }, foot.spoken].compactMap { $0 }.joined(separator: ". ")
    }
    static func network(_ s: Station.Source) -> String {
        switch s {
        case .snotel: "SNOTEL station"
        case .cdec: "state snow sensor"
        case .asws: "BC snow station"
        case .acis: "NOAA weather station"
        case .eccc: "Environment Canada station"
        }
    }
    /// fmtChange: +3", −1", 0", with "~" when it leans on a once-a-day reading.
    static func change(_ v: Double?, _ approximate: Bool) -> String {
        guard let v else { return "–" }
        return (approximate ? "~" : "") + (abs(v) < 0.5 ? "0" : (v > 0 ? "+" : "−") + "\(Int(WebMath.round(abs(v))))") + "\""
    }
    private static func spokenChange(_ v: Double?, _ approximate: Bool) -> String {
        guard let v else { return "no data" }
        return abs(v) < 0.5 ? "none" : (v > 0 ? "up " : "down ") + Format.spokenInches(WebMath.round(abs(v)), estimated: approximate)
    }
}

/// 72 hours of depth in 44pt. Every row covers the same hours; each has its own depth scale, at least 4" tall.
private struct MountainInfoDepthLine: View {
    let points: [StationReport.Depth], now: Date
    private static let span: TimeInterval = 72 * 3600

    var body: some View {
        let start = now.addingTimeInterval(-Self.span), drawn = points.filter { $0.at >= start && $0.at <= now }
        if drawn.count < 2 {
            Text("Too few readings to draw").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                Canvas { g, size in draw(drawn, from: start, in: &g, size) }.frame(height: 44)
                HStack { Text("3 days ago"); Spacer(); Text("now") }.font(.caption2).foregroundStyle(SnowTheme.C.ink3)
            }
        }
    }
    private func draw(_ drawn: [StationReport.Depth], from start: Date, in g: inout GraphicsContext, _ size: CGSize) {
        let low = drawn.map(\.inches).min() ?? 0, high = max(low + 4, drawn.map(\.inches).max() ?? 0)
        func x(_ d: Date) -> CGFloat { d.timeIntervalSince(start) / Self.span * size.width }
        let spots = drawn.map { CGPoint(x: x($0.at), y: size.height - 4 - ($0.inches - low) / (high - low) * (size.height - 10)) }
        for hours in [48.0, 24] {
            let mark = x(now.addingTimeInterval(-hours * 3600))
            g.stroke(Path { $0.move(to: CGPoint(x: mark, y: 0)); $0.addLine(to: CGPoint(x: mark, y: size.height)) },
                     with: .color(SnowTheme.C.ink3.opacity(0.6)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
        }
        let line = Path { $0.addLines(spots) }
        var area = line
        area.addLine(to: CGPoint(x: spots[spots.count - 1].x, y: size.height)); area.addLine(to: CGPoint(x: spots[0].x, y: size.height)); area.closeSubpath()
        g.fill(area, with: .color(SnowTheme.C.amt3.opacity(0.18)))
        g.stroke(line, with: .color(SnowTheme.C.amt3), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        for (p, spot) in zip(drawn, spots) where p.isDaily {
            g.fill(Path(ellipseIn: CGRect(x: spot.x - 3, y: spot.y - 3, width: 6, height: 6)), with: .color(SnowTheme.C.amt3))
        }
    }
}
