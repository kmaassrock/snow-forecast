import SwiftUI

/// How the forecasts did against what each mountain's station measured (scoreboard.js). Pushed from Models and the More menu.
struct ScoreboardScreen: View {
    let region: String?
    @Environment(AppEnvironment.self) private var env
    @State private var state: String?                            // nil: every mountain
    @State private var board: ScoreboardFeed?
    @State private var storms: StormCheckFeed?
    @State private var bias: LeadBiasFeed?
    @State private var hasLoaded = false
    @State private var expanded: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(region: String?) {
        self.region = region
        _state = State(initialValue: region?.uppercased())
    }

    private var states: [String] { var seen = Set<String>(); return env.catalog.resorts.map(\.state).filter { seen.insert($0).inserted } }

    var body: some View {
        let all = env.catalog.resorts, state = states.contains(state ?? "") ? state : nil      // an unknown region shows everything
        ScrollView {
            LazyVStack(spacing: SnowTheme.Space.m) {
                Text(subtitle).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).frame(maxWidth: .infinity, alignment: .leading)
                filters(state)
                if board != nil || storms != nil {
                    let rows = ScoreboardAnalyzer.rows(all, board: board, stormCheck: storms).filter { state == nil || $0.resort.state == state }
                    summary(ScoreboardAnalyzer.overall(all.filter { state == nil || $0.state == state }, board: board, stormCheck: storms), rows, state)
                    ranking(rows.filter { $0.kind == .ranked }, state)
                    ungraded(rows)
                } else if hasLoaded {
                    Card(title: "How the forecasts did") { ModelsRetry(text: "Couldn't load the scores. Check your connection and try again.") { Task { await load() } } }
                } else {
                    Card(title: "How the forecasts did") { ModelsHint("Loading scores…").frame(minHeight: 300, alignment: .top) }
                }
                if let bias, bias.leads != nil { ScoreboardFurtherOutCard(bias: bias) }
                ScoreboardMethodCard()
            }
            .padding(SnowTheme.Space.l)
        }
        .background(SnowTheme.C.canvas)
        .navigationTitle("Forecast scoreboard").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load(.force) }
    }

    private var subtitle: String {
        let since = board?.since ?? bias?.logsSince, updated = board?.updated ?? storms?.updated
        return "Forecasts checked against what each mountain's station measured" + (since.map { ", since \(Format.shortDate($0))" } ?? "") + (updated.map { " · updated \(Format.shortDate($0))" } ?? "")
    }
    private func stateName(_ code: String) -> String { env.catalog.states.first { $0.code == code }?.name ?? code }

    private func filters(_ chosen: String?) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SnowTheme.Space.s) {
                    FilterChip(title: "All", isOn: chosen == nil) { state = nil }.id("All").accessibilityLabel("All states and provinces")
                    ForEach(states, id: \.self) { code in FilterChip(title: code, isOn: chosen == code) { state = code }.id(code).accessibilityLabel(stateName(code)) }
                }
            }
            .contentMargins(.horizontal, SnowTheme.Space.l, for: .scrollContent)
            .onAppear { if let chosen { reader.scrollTo(chosen, anchor: .center) } }
        }
        .padding(.horizontal, -SnowTheme.Space.l)
        .sensoryFeedback(.selection, trigger: chosen)
    }

    // MARK: Summary

    private func summary(_ o: ScoreboardOverall, _ rows: [ScoreboardRow], _ state: String?) -> some View {
        let one = o.score.oneDay, three = o.score.threeDay, days = o.days[1]
        return Card(title: "How the forecasts did", hint: "Storms this season, as they were forecast") {
            StatGrid {
                StatTile(value: "\(o.score.storms)", label: "Storms scored", source: "at \(o.stations) station\(o.stations == 1 ? "" : "s")")
                StatTile(value: ScoreboardText.percent(one.close, of: one.n), label: "Close, 1 day out", source: one.n > 0 ? "\(one.close) of \(one.n) storms" : "none yet")
                StatTile(value: ScoreboardText.percent(three.close, of: three.n), label: "Close, 3 days out", source: three.n > 0 ? "\(three.close) of \(three.n) storms" : "none yet")
                StatTile(value: one.n > 0 ? ScoreboardText.miss(one.miss) : "–", label: "Typical miss", source: three.n > 0 ? "1 day out · \(ScoreboardText.miss(three.miss)) at 3 days" : "1 day out")
                StatTile(value: ScoreboardText.lean(o.score.lean), label: "Lean", source: "all forecasts vs. measured")
                if let days, days.snowyDays > 0 {
                    StatTile(value: ScoreboardText.percent(days.caught, of: days.snowyDays), label: "Snowy days caught", source: "1 day out · \(ScoreboardText.falseAlarms(days.falseAlarms))")
                }
            }
            let lead = lead(o, rows, state)
            Text(lead).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true).accessibilityLabel(lead.spoken)
            if o.isPartial { ModelsHint("For now this uses each station's last 5 storms; the season-long scoreboard builds with the next morning's scoring run.") }
        }
    }
    private func lead(_ o: ScoreboardOverall, _ rows: [ScoreboardRow], _ state: String?) -> String {
        let one = o.score.oneDay, three = o.score.threeDay, place = state.map(stateName) ?? "every scored mountain"
        func count(_ kind: ScoreboardRow.Kind) -> Int { rows.filter { $0.kind == kind }.count }
        var out = "No storms have been scored for \(place) yet."
        if o.score.storms > 0 {
            out = "For \(place), the forecast shown 1 day before a storm was within 25% (or 2\") of what the station measured \(ScoreboardText.percent(one.close, of: one.n)) of the time"
                + (three.n > 0 ? ", and \(ScoreboardText.percent(three.close, of: three.n)) of the time 3 days before." : ".")
        }
        out += " \(count(.ranked)) of \(rows.count) mountains \(count(.ranked) == 1 ? "has" : "have") \(ScoreboardAnalyzer.minStorms)+ storms and a grade."
        if count(.tooFew) > 0 { out += " \(count(.tooFew)) \(count(.tooFew) == 1 ? "has" : "have") too few storms so far." }
        if count(.notScored) > 0 { out += " \(count(.notScored)) \(count(.notScored) == 1 ? "has" : "have") no station to score against." }
        return out
    }

    // MARK: Mountains

    private func ranking(_ rows: [ScoreboardRow], _ state: String?) -> some View {
        Card(title: "By mountain", hint: "Most accurate first. Tap a mountain for its storms.") {
            if rows.isEmpty {
                ModelsHint("No mountain\(state.map { " in \(stateName($0))" } ?? "") has \(ScoreboardAnalyzer.minStorms) scored storms yet.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { SnowTheme.C.hairline.frame(height: 0.5) }
                        if let score = row.score {
                            ScoreboardStationRow(rank: i + 1, row: row, score: score, days: record(row.resort)?.days, isExpanded: expanded.contains(row.id)) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { _ = expanded.remove(row.id) ?? expanded.insert(row.id).memberAfterInsert }
                            } open: { env.router.open(resort: row.resort.id) }
                        }
                    }
                }
            }
        }
    }
    private func record(_ r: Resort) -> ScoreboardFeed.Station? { r.stations.first.flatMap { board?.stations[$0.id] } }

    @ViewBuilder private func ungraded(_ rows: [ScoreboardRow]) -> some View {
        let few = rows.filter { $0.kind == .tooFew }, none = rows.filter { $0.kind == .notScored }
        if !few.isEmpty {
            ScoreboardNamesCard(title: "Too few storms to grade", explanation: "Fewer than \(ScoreboardAnalyzer.minStorms) storms measured and forecast at the station so far. Mountains added recently start with none.",
                                names: few.map { row in
                                    let n = row.score?.storms ?? 0, since = record(row.resort).map { " · scoring since \(Format.shortDate($0.from))" } ?? ""
                                    return (row.resort, "\(row.resort.state) · \(n) storm\(n == 1 ? "" : "s")\(since)")
                                }) { env.router.open(resort: $0.id) }
        }
        if !none.isEmpty {
            ScoreboardNamesCard(title: "Not scored", explanation: "No station to score against. California state sensors aren't in the daily scoring yet.",
                                names: none.map { row in
                                    let why = row.resort.stations.first.map { $0.source == .cdec ? "California state sensor" : "non-SNOTEL station" } ?? "no station nearby"
                                    return (row.resort, "\(row.resort.state) · \(why)")
                                }) { env.router.open(resort: $0.id) }
        }
    }

    // MARK: Loading

    /// The phone's copies draw first, then whatever the network adds.
    private func load(_ policy: RefreshPolicy = .ifStale) async {
        let feeds = env.services.feeds
        if board == nil { board = await feeds.current(.scoreboard)?.value }
        if storms == nil { storms = await feeds.current(.stormCheck)?.value }
        if bias == nil { bias = await feeds.current(.leadBias)?.value }
        async let freshBoard = feeds.load(.scoreboard, policy: policy)
        async let freshStorms = feeds.load(.stormCheck, policy: policy)
        async let freshBias = feeds.load(.leadBias, policy: policy)
        if let fresh = await freshBoard { board = fresh.value }
        if let fresh = await freshStorms { storms = fresh.value }
        if let fresh = await freshBias { bias = fresh.value }
        hasLoaded = true
    }
}
