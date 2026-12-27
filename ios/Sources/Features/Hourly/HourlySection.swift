import SwiftUI

/// The Hourly tab (02 §4.4): the next 72 hours as four charts, or the same hours as a table.
struct HourlySection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var showsTable = false

    var body: some View {
        if let c = env.mountain.context() {
            let now = c.nowKey, hours = Array(c.upcoming.flatMap(\.hours).filter { $0.time >= now }.prefix(72))
            Card(title: "Next 3 days, hour by hour", hint: showsTable ? "Slide sideways for more columns" : "Tap or slide sideways for exact values") {
                if hours.isEmpty {
                    Text("No hourly forecast right now.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                } else {
                    if showsTable {
                        HourlyTableView(hours: hours, today: c.forecast.todayStr)
                    } else {
                        HourlyMultiPanelChart(hours: hours, context: c).id("\(c.resort.id) \(c.forecast.elevation.rawValue)")
                    }
                    FilterChip(title: showsTable ? "Show as chart" : "Show as table", symbol: showsTable ? "chart.xyaxis.line" : "tablecells") { showsTable.toggle() }
                }
            }
        } else {
            Card(title: "Next 3 days, hour by hour") {
                RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).fill(SnowTheme.C.surface2).frame(height: 620)
                    .accessibilityElement().accessibilityLabel("Loading")
            }
        }
    }
}
