import SwiftUI

/// The Models tab (02 §4.5): what each model says, how it has changed, and how good these forecasts have been.
struct ModelsSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var bias: LeadBiasFeed?
    @State private var calibration: CalibrationFeed?
    @State private var storms: StormCheckFeed?
    @State private var runs: LoadedRuns?
    @State private var attempt = 0

    private struct LoadedRuns { let key: String, hourly: OpenMeteoHourly? }   // hourly nil: the request failed
    private var key: String { "\(env.mountain.resort.id)-\(env.mountain.elevation)" }

    var body: some View {
        let resort = env.mountain.resort, now = runs?.key == key ? runs : nil
        VStack(spacing: SnowTheme.Space.m) {
            if let c = env.mountain.context() {
                ModelsRangeCard(context: c)
                ModelsMatrixCard(matrix: ModelsMatrix(c, delta: now?.hourly.map { RunTrendAnalyzer.deltaVsYesterday(previous: $0, c) } ?? [:]))
                ModelsLastRunsCard(runs: now.map { $0.hourly.map { .rows(Self.lastRuns(previous: $0, c)) } ?? .failed } ?? .loading) { attempt += 1 }
            } else {
                waiting
            }
            ModelsStormCheckCard(resort, storms) { env.router.push(.scoreboard(region: nil)) }
            ModelsLeadCheckCard(bias: bias)
            ModelsMethodCard(resort: resort, calibration: calibration)
        }
        .task(id: "\(resort.id)-\(env.mountain.elevation)-\(attempt)") { await load() }
    }

    /// Without its hours in our forecast, a model's earlier runs can't be put in our inches and would all read 0".
    private static func lastRuns(previous: OpenMeteoHourly, _ c: MountainContext) -> [ModelRunRow] {
        let hours = c.upcoming.flatMap(\.hours)
        return RunTrendAnalyzer.rows(previous: previous, c).filter { row in hours.contains { $0.perModel[row.model] != nil } }
    }

    @ViewBuilder private var waiting: some View {
        if case .failed = env.mountain.phase {
            Card(title: "Forecast range") { ModelsRetry(text: "Can't reach the forecast. Check your connection and try again.") { env.mountain.refresh(.force) } }
        } else {
            Card(title: "Forecast range") { ModelsHint("Loading forecast models…").frame(minHeight: 340, alignment: .top) }
            Card(title: "Precipitation by model") { Color.clear.frame(height: 380).accessibilityHidden(true) }
        }
    }

    /// The hosted files draw from the phone's copy at once; earlier runs always need the network.
    private func load() async {
        let feeds = env.services.feeds
        if bias == nil { bias = await feeds.current(.leadBias)?.value }
        if calibration == nil { calibration = await feeds.current(.calibration)?.value }
        if storms == nil { storms = await feeds.current(.stormCheck)?.value }
        async let previous: Void = loadRuns()
        async let freshBias = feeds.load(.leadBias, policy: .ifStale)
        async let freshCalibration = feeds.load(.calibration, policy: .ifStale)
        async let freshStorms = feeds.load(.stormCheck, policy: .ifStale)
        if let fresh = await freshBias { bias = fresh.value }
        if let fresh = await freshCalibration { calibration = fresh.value }
        if let fresh = await freshStorms { storms = fresh.value }
        await previous
    }
    private func loadRuns() async {
        let wanted = key
        if runs?.key == wanted, runs?.hourly == nil { runs = nil }                       // trying again after a failure
        let hourly = try? await env.services.forecasts.previousRuns(env.mountain.resort, env.mountain.elevation)
        guard !Task.isCancelled, wanted == key else { return }
        runs = LoadedRuns(key: wanted, hourly: hourly)
    }
}
