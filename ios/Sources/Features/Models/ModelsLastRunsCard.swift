import SwiftUI

/// Each model's next 7 days as its last three runs saw them (app.js renderRuns).
struct ModelsLastRunsCard: View {
    enum Runs { case loading, failed, rows([ModelRunRow]) }
    let runs: Runs
    let retry: () -> Void

    var body: some View {
        Card(title: "Last 3 runs", hint: "Is each model trending up or down?") {
            switch runs {
            case .loading: ModelsHint("Loading earlier model runs…").frame(minHeight: 160, alignment: .top)
            case .failed: ModelsRetry(text: "Earlier model runs are unavailable right now.", action: retry)
            case .rows(let rows) where rows.isEmpty: ModelsHint("No model has enough overlapping hours to compare its runs.")
            case .rows(let rows):
                ModelsTable(columns: [("Model", 1.7), ("2 days ago", 1), ("Yesterday", 1.15), ("Now", 0.8), ("Trend", 1.25)], rows: rows.map(row))
                SourceNote(text: "Each model's snow for the next 7 days as forecast by its run today, 24 hours ago and 48 hours ago, over the same hours. Models with a shorter reach (HRRR's runs go 2 days out) show only the hours their runs share, and skip the 48-hour-old run when it doesn't reach them. Models with less than a day in common are left out.")
            }
        }
    }

    private func row(_ r: ModelRunRow) -> ModelsTableRow {
        let ink = r.model.isReference ? SnowTheme.C.ink2 : SnowTheme.C.ink
        let trend = switch r.word {
        case "rising": ("arrow.up", SnowTheme.C.good)
        case "falling": ("arrow.down", SnowTheme.C.danger)
        default: ("arrow.right", SnowTheme.C.ink2)
        }
        return ModelsTableRow(id: r.model.rawValue, cells: [
            ModelsTableCell(text: r.model.name, note: reach(r.hours), color: ink, dot: r.model),
            ModelsTableCell(text: Format.inches(r.d2), color: r.d2 == nil ? SnowTheme.C.ink3 : ink, spoken: r.d2 == nil ? "its run then doesn't reach these hours" : nil),
            ModelsTableCell(text: Format.inches(r.d1), color: ink),
            ModelsTableCell(text: Format.inches(r.now), isBold: true, color: ink),
            ModelsTableCell(text: r.word, color: trend.1, symbol: trend.0),
        ])
    }
    /// "next 48 hr" or "next 5.5 days", when a model covers clearly less than the week.
    private func reach(_ hours: Int) -> String? {
        let days = Double(hours) / 24
        guard days < 6.5 else { return nil }
        if days < 1.5 { return "next \(hours) hr" }
        let half = WebMath.round(days * 2) / 2
        return "next \(half == half.rounded() ? "\(Int(half))" : "\(half)") days"
    }
}
