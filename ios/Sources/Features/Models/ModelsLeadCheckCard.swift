import SwiftUI

/// How much each lead time's forecasts over-promised, and the correction applied (app.js renderLeadCheck).
struct ModelsLeadCheckCard: View {
    let bias: LeadBiasFeed?
    @State private var showsAll = false

    var body: some View {
        Card(title: "Forecast check", hint: "How much forecasts over-promise, and the correction applied") {
            if let bias {
                let days = bias.factors.keys.compactMap(Int.init).sorted(), shown = showsAll ? days : Array(days.prefix(7))
                ModelsHint("On snowy days, forecasts tend to promise more snow than actually falls, so each day's snow is reduced by the amount below for how far ahead it is.")
                ModelsTable(columns: [("Days ahead", 42), ("Correction", 63), ("Based on", 106), ("Snowy dates", 41), ("Forecast vs. what fell", 53)], rows: shown.map { row($0, bias) })
                if days.count > 7 {
                    Button(showsAll ? "Show fewer" : "Show all \(days.count)") { withAnimation(.easeInOut(duration: 0.25)) { showsAll.toggle() } }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                        .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                }
                SourceNote(text: method(bias))
            } else {
                ModelsHint("Not available yet.")
            }
        }
    }

    private func row(_ day: Int, _ b: LeadBiasFeed) -> ModelsTableRow {
        let key = String(day), factor = b.factors[key] ?? 1, lead = b.leads?[key], share = b.measuredShare?[key].map { Int($0) } ?? 0
        let basis = share > 0 ? "\(share)% this season" : day <= 7 ? "Past winters" : "Day 7 (not yet measured)"
        let correction = ModelsText.correction(factor)
        let promised = lead?.ratio.flatMap { $0 > 0 ? "\(Int(WebMath.round(100 / $0)))%" : nil }
        return ModelsTableRow(id: key, cells: [
            ModelsTableCell(text: "\(day) day\(day > 1 ? "s" : "")"),
            ModelsTableCell(text: correction, isBold: true, spoken: correction.replacingOccurrences(of: "−", with: "minus ")),
            ModelsTableCell(text: basis, note: share > 0 ? "\(100 - share)% past winters" : nil, color: SnowTheme.C.ink2),
            ModelsTableCell(text: "\(lead?.snowyDates ?? lead?.snowyDays ?? 0)"),
            ModelsTableCell(text: promised ?? "–"),
        ])
    }
    private func method(_ b: LeadBiasFeed) -> String {
        "Snow is never raised. From day 5 on the forecast leans more and more toward the middle of the 82 ensemble runs, which swing far less than the few models that reach that far: by day 12 the middle run is 80% of the number. "
            + (b.logsSince.map { "Scoring started \(Format.shortDate($0)). " } ?? "")
            + "Each correction blends what this season's scoring has measured with past winters, leaning more on this season as separate snowy dates add up (past winters count as \(Int(b.priorDates ?? 30)) dates; one storm hits many stations, so it counts once per date, not once per station)."
    }
}
