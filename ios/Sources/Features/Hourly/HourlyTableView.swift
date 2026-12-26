import SwiftUI

/// Every hour as a row: the time stays put while the rest scrolls sideways.
struct HourlyTableView: View {
    let hours: [HourForecast], today: DayKey
    /// Set for one ski day, whose first hours belong to the afternoon before.
    var skiDay: DayKey?
    @ScaledMetric(relativeTo: .footnote) private var unit: CGFloat = 1

    private enum HourlyRow: Identifiable {
        case separator(id: String, text: String), hour(HourForecast)
        var id: String { switch self { case .separator(let id, _): id; case .hour(let h): h.time } }
    }
    private static let columns: [(title: String, spoken: String, width: CGFloat)] = [
        ("Sky", "Sky", 36), ("Snow", "Snow", 46), ("Ratio", "Ratio", 44), ("Precip", "Precip", 50), ("Temp", "Temperature", 44), ("Feels", "Feels like", 44),
        ("Wind", "Wind", 54), ("Gust", "Gusts", 42), ("RH", "Humidity", 44), ("Cloud", "Cloud", 48), ("Snow lvl", "Snow level", 62)]
    private var rowHeight: CGFloat { 30 * unit }
    private var timeWidth: CGFloat { 54 * unit }

    var body: some View {
        let rows = rows
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                header("Time").frame(width: timeWidth, height: rowHeight, alignment: .leading)
                ForEach(rows) { row in
                    switch row {
                    case .separator(_, let text):                // runs on over the scrolling side
                        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).fixedSize().padding(.leading, SnowTheme.Space.xs)
                            .frame(width: timeWidth, height: rowHeight, alignment: .leading).background(SnowTheme.C.surface2)
                    case .hour(let h):
                        Text(Format.hour(h.time)).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(SnowTheme.C.ink).padding(.leading, SnowTheme.Space.xs)
                            .frame(width: timeWidth, height: rowHeight, alignment: .leading).background(shade(h)).overlay(alignment: .bottom) { DailyHairline() }
                            .overlay(alignment: .trailing) { Rectangle().fill(SnowTheme.C.hairline).frame(width: 0.5) }
                    }
                }
            }
            .lineLimit(1)
            .accessibilityHidden(true)                           // each row on the right says its own time
            .zIndex(1)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) { ForEach(Self.columns, id: \.title) { header($0.title).frame(width: $0.width * unit, height: rowHeight) } }.accessibilityHidden(true)
                    ForEach(rows) { row in
                        switch row {
                        case .separator(_, let text):
                            SnowTheme.C.surface2.frame(width: Self.columns.reduce(0) { $0 + $1.width } * unit, height: rowHeight)
                                .accessibilityElement().accessibilityLabel(text).accessibilityAddTraits(.isHeader)
                        case .hour(let h): cells(h)
                        }
                    }
                }
            }
        }
    }

    private var rows: [HourlyRow] {
        var out: [HourlyRow] = []
        for (i, h) in hours.enumerated() {
            if i == 0 { out.append(.separator(id: "start", text: skiDay != nil && h.date != skiDay ? "From 4 pm the day before" : DailyText.long(h.date, today: today))) }
            else if h.date != hours[i - 1].date { out.append(.separator(id: "day \(h.date)", text: DailyText.long(h.date, today: today))) }
            if h.hour == SnowMath.liftsOpen { out.append(.separator(id: "lifts \(h.date)", text: "Lifts open")) }
            out.append(.hour(h))
        }
        return out
    }
    private func header(_ text: String) -> some View { Text(text).font(.caption.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3).lineLimit(1).minimumScaleFactor(0.8) }
    private func shade(_ h: HourForecast) -> Color { h.hour >= SnowMath.liftsOpen && h.hour < SnowMath.liftsClose ? SnowTheme.C.liftHours : .clear }

    private func cells(_ h: HourForecast) -> some View {
        let sky = DailyText.symbol(snow: h.snow * 6, rainIn: SnowMath.mmToIn(h.rain) * 6, cloud: h.cloud, isMix: HourlyText.kind(h) == .mix)
        let ratio = h.swe > 0.05 ? "\(DailyText.whole(h.snow / SnowMath.mmToIn(h.swe))):1" : "", level = HourlyText.snowLevel(h)
        let texts = [h.snow >= 0.05 ? WebMath.fixed(h.snow, 1) + "\"" : "", ratio, h.pop.map { "\($0)%" } ?? "", "\(DailyText.whole(h.tempF))°", "\(DailyText.whole(h.feelsF))°",
                     DailyText.wind(h.dir, h.wind), "\(DailyText.whole(h.gust))", "\(DailyText.whole(h.rh))%", "\(DailyText.whole(h.cloud))%", level.map(ScoringEngine.levelLabel) ?? ""]
        return HStack(spacing: 0) {
            Image(systemName: sky.name).symbolRenderingMode(.hierarchical).font(.footnote).foregroundStyle(SnowTheme.C.ink2).frame(width: Self.columns[0].width * unit, height: rowHeight)
            ForEach(Array(zip(texts, Self.columns.dropFirst()).enumerated()), id: \.offset) { i, cell in
                Text(cell.0).font(.footnote.weight(i == 0 ? .semibold : .regular)).monospacedDigit().foregroundStyle(SnowTheme.C.ink).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: cell.1.width * unit, height: rowHeight)
                    .background(i == 0 && !cell.0.isEmpty ? heat(h.snow * 6) : .clear)
            }
        }
        .background(shade(h))
        .overlay(alignment: .bottom) { DailyHairline() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HourlyText.when(h, today: today))
        .accessibilityValue(spoken(texts, sky.spoken))
    }
    /// heat(): deeper for a faster rate, always light enough for ink.
    private func heat(_ sixHours: Double) -> Color { sixHours < 0.1 ? .clear : SnowTheme.C.cellSnow.opacity(min(1, 0.35 + sixHours / 10)) }

    private func spoken(_ texts: [String], _ sky: String) -> String {
        let named = zip(Self.columns.dropFirst(), texts).filter { !$0.1.isEmpty }.map { column, text in
            "\(column.spoken) " + text.replacingOccurrences(of: "°", with: " degrees").replacingOccurrences(of: ":1", with: " to 1").replacingOccurrences(of: "%", with: " percent").spoken
        }
        return ([sky] + named).joined(separator: ", ")
    }
}
