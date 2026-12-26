import SwiftUI

/// Mountains with no grade, folded shut. A tap opens the forecast.
struct ScoreboardNamesCard: View {
    let title: String, explanation: String
    let names: [(resort: Resort, note: String)]
    let open: (Resort) -> Void

    var body: some View {
        DisclosureCard(title: "\(title) (\(names.count))") {
            LazyVStack(alignment: .leading, spacing: 0) {
                ModelsHint(explanation).padding(.bottom, SnowTheme.Space.s)
                ForEach(names, id: \.resort.id) { item in
                    SnowTheme.C.hairline.frame(height: 0.5)
                    Button { open(item.resort) } label: {
                        HStack(spacing: SnowTheme.Space.s) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.resort.name).font(.subheadline.weight(.medium)).foregroundStyle(SnowTheme.C.ink)
                                Text(item.note).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
                        }
                        .padding(.vertical, 6).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.resort.name), \(item.note)".spoken).accessibilityHint("Opens the forecast").accessibilityAddTraits(.isButton)
                }
            }
        }
    }
}

/// How much the raw models over-promised at each lead time, across every station (scoreboard.js renderLeads).
struct ScoreboardFurtherOutCard: View {
    let bias: LeadBiasFeed

    var body: some View {
        Card(title: "Further out", hint: "Before the correction, all stations") {
            ModelsHint("Across every station, on days the raw models called for a snowy day: how much they promised compared with what fell, and the cut now made for that lead time before showing it. Over 100% means the models over-promised.")
            ModelsTable(columns: [("Days ahead", 1), ("Models promised, % of what fell", 1.5), ("Correction", 1.2), ("Snowy dates", 1)], rows: [1, 2, 3, 5, 7, 10].compactMap(row))
        }
    }
    private func row(_ day: Int) -> ModelsTableRow? {
        guard let lead = bias.leads?["\(day)"] else { return nil }
        let promised = lead.ratio.flatMap { $0 > 0 ? "\(Int(WebMath.round(100 / $0)))%" : nil } ?? "–"
        let cut = bias.factors["\(day)"].map { $0 < 1 ? ModelsText.correction($0) : "none" } ?? "–"
        return ModelsTableRow(id: "\(day)", cells: [ModelsTableCell(text: "\(day) day\(day > 1 ? "s" : "")"), ModelsTableCell(text: promised, isBold: true),
                                                    ModelsTableCell(text: cut, spoken: cut.replacingOccurrences(of: "−", with: "minus ")), ModelsTableCell(text: lead.snowyDates.map { "\($0)" } ?? "–")])
    }
}

/// scoreboard.html "How it's measured".
struct ScoreboardMethodCard: View {
    var body: some View {
        Card(title: "How it's measured") {
            ModelsBullets(points: [
                ("At the station, not the resort.", "Each mountain is scored at its snow station (SNOTEL, BC snow station, NOAA or Environment Canada, named on every row), usually a few miles away and at a different elevation. A resort's own snow report can read higher or lower."),
                ("A storm", "is one or more days in a row with measurable snow water at the station, adding up to at least 0.3\" of water. Measured snow is the rise in the station's snow depth, which runs a little under true snowfall as new snow settles."),
                ("The forecast", "is what was shown 1 and 3 days before each day of the storm, after the over-forecast correction. Forecasts are snow water, so they're turned into inches with each storm's own measured snow-to-water ratio: this scores how much fell, not how fluffy it was."),
                ("Close", "means within 25% or 2\", whichever is bigger. Typical miss is the middle miss per storm (half the storms missed by more). Lean is all forecast snow against all measured snow: \"high\" means the forecast promised more than fell."),
                ("Grades", "come from the share of close forecasts, 1 and 3 days out together: A 80%+, B 65%+, C 50%+, D 35%+, F below. A mountain needs at least 3 storms to get one."),
                ("Storms are picked from what fell,", "so a storm the forecast missed counts here, but a forecast storm that never came doesn't. The day-by-day check covers that: a snowy day (at least 0.15\" of water, about 2\" of snow) is caught if the forecast showed at least half that, and a false alarm is a snowy day forecast when almost nothing fell."),
                ("Left out:", "storms where the snow depth didn't rise (rain, or snow that melted as it fell), and days a station's sensor had a gap. Mountains without a scored station aren't scored. Environment Canada posts a week or more late, so its storms show up late."),
                ("Small numbers early in the season.", "A handful of storms can swing a grade a full letter, and one big storm can carry the lean. Treat early grades as a first look."),
            ])
        }
    }
}
