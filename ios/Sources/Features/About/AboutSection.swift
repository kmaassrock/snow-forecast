import SwiftUI

/// The mountain's vital stats, terrain, passes and nearest airports (app.js renderAbout, 02 §4.8).
/// The host gives it a scroll view and side margins.
struct AboutSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var feed: AboutFeed?
    @State private var asked = false

    var body: some View {
        let resort = env.mountain.resort, entry = feed?.resorts[resort.id], facts = entry?.facts
        VStack(spacing: SnowTheme.Space.m) {
            Card(title: "About \(resort.name)") {
                if let facts { AboutStats(facts: facts) } else if asked {
                    Text("No details for \(resort.name) yet.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
            }
            if let terrain = facts?.terrain?.value { Card(title: "Terrain") { AboutTerrain(terrain: terrain) } }
            passes(resort)
            gettingThere(resort, facts)
            links(resort, entry?.wiki)
            NoticeRow(symbol: "list.number", "Every \(stateName(resort)) mountain, ranked by the snow coming", tone: .accent) { rankings(pass: nil, region: resort.state) }
            if entry != nil {
                SourceNote(text: "Sources: \(entry?.wiki == nil ? "" : "the Wikipedia article (CC BY-SA 4.0), ")OpenStreetMap contributors via OpenSkiMap (ODbL) and OurAirports. Airport distances are straight-line. Listed elevations are checked against the mapped lifts, and lift counts against OpenStreetMap; numbers the sources disagree on are left out.")
                    .padding(.horizontal, SnowTheme.Space.xs)
            }
        }
        .task {
            if let saved = await env.services.feeds.current(.about) { feed = saved.value }
            if let fresh = await env.services.feeds.load(.about, policy: .ifStale) { feed = fresh.value }
            if !Task.isCancelled { asked = true }
        }
    }

    private func stateName(_ r: Resort) -> String { env.catalog.states.first { $0.code == r.state }?.name ?? r.state }
    /// Rankings is the root of Upcoming, so anything pushed over it goes first.
    private func rankings(pass: PassID?, region: String?) {
        env.router.paths[.upcoming] = []
        env.router.open(.rankings(pass: pass, region: region))
    }

    private func passes(_ r: Resort) -> some View {
        let passes = env.catalog.passes(for: r.id)
        return Card(title: "Passes") {
            if passes.isEmpty {
                Text("Not on the Epic, Ikon or Indy pass.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            } else {
                HStack(spacing: SnowTheme.Space.s) {
                    ForEach(passes, id: \.self) { p in
                        Button { rankings(pass: p, region: nil) } label: {
                            PassBadge(pass: p).frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(p.label) Pass")
                        .accessibilityHint("Shows all its mountains, ranked by the snow coming")
                    }
                }
                Text("\(passes.map(\.label).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) \(passes.count > 1 ? "are" : "is") good here. Partner resorts can have blackout dates or day limits. Tap a pass to see all its mountains, ranked by the snow coming.")
                    .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func gettingThere(_ r: Resort, _ facts: AboutFeed.Facts?) -> some View {
        func airport(_ a: AboutFeed.Airport) -> String { "\(a.name) (\(a.iata)), about \(Int(WebMath.round(a.miles))) miles away" }
        return Card(title: "Getting there") {
            if let town = facts?.town?.value { AboutFactRow(label: "Nearest city", value: town) } else { AboutFactRow(label: "Area", value: r.region) }
            if let a = facts?.airport?.value { AboutFactRow(label: "Nearest airport", value: airport(a)) }
            if let a = facts?.bigAirport?.value { AboutFactRow(label: "Nearest major airport", value: airport(a)) }
        }
    }

    @ViewBuilder private func links(_ r: Resort, _ wiki: AboutFeed.Wiki?) -> some View {
        let all: [(title: String, symbol: String, url: URL)] = [("\(r.name) website", "globe", r.website), ("Their snow report", "snowflake", env.catalog.reportLinks[r.id]), ("Wikipedia", "book", wiki?.url)]
            .compactMap { title, symbol, address in address.flatMap(URL.init(string:)).map { (title, symbol, $0) } }
        if !all.isEmpty {
            Card(title: "Links") {
                VStack(spacing: 0) { ForEach(all, id: \.title) { AboutLinkRow(title: $0.title, symbol: $0.symbol, url: $0.url) } }
            }
        }
    }
}

private struct AboutLinkRow: View {
    let title: String, symbol: String, url: URL
    var body: some View {
        SafariLink(url: url) {
            HStack(spacing: SnowTheme.Space.s) {
                Image(systemName: symbol).frame(minWidth: 22).accessibilityHidden(true)
                Text(title).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
            }
            .font(SnowTheme.F.body.weight(.medium)).foregroundStyle(SnowTheme.C.accent)
            .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
    }
}

private struct AboutFactRow: View {
    let label: String, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            Text(value).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A tile per known fact, each with its source, and one line naming the facts nobody lists. Elevations here are already feet.
private struct AboutStats: View {
    private struct Stat: Identifiable { let id: String, value: String, source: String }
    let facts: AboutFeed.Facts

    var body: some View {
        let f = facts, stats = [
            stat("Summit", f.top, feet), stat("Base", f.base, feet), stat("Vertical", f.vertical, feet), stat("Skiable acres", f.acres, WebMath.grouped),
            stat("Runs", f.runs, whole), stat("Lifts", f.lifts, whole), stat("Average snowfall", f.snowfall) { whole($0) + "\"" }
        ].compactMap { $0 }
        let missing = [("skiable acres", f.acres), ("runs", f.runs), ("lifts", f.lifts), ("average snowfall", f.snowfall)].filter { $0.1 == nil }.map(\.0)
        if !stats.isEmpty { StatGrid { ForEach(stats) { StatTile(value: $0.value, label: $0.id, source: $0.source) } } }
        if !missing.isEmpty {
            Text("Not listed in our sources: \(missing.joined(separator: ", ")).").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func stat(_ label: String, _ fact: AboutFeed.Fact<Double>?, _ text: (Double) -> String) -> Stat? {
        fact.map { f in Stat(id: label, value: text(f.value), source: [Self.sources[f.source], f.lifts.map { "lifts reach \(feet($0))" }].compactMap { $0 }.joined(separator: " · ")) }
    }
    private func feet(_ v: Double) -> String { WebMath.grouped(v) + "′" }
    private func whole(_ v: Double) -> String { String(Int(WebMath.round(v))) }
    private static let sources = ["both": "Wikipedia + OpenStreetMap", "osm": "OpenStreetMap", "wikipedia": "Wikipedia", "ourairports": "OurAirports"]
}

/// Share of the mapped runs by difficulty. The numbers are in the key, so nothing depends on telling the colors apart.
private struct AboutTerrain: View {
    let terrain: AboutFeed.Terrain

    var body: some View {
        let parts: [(name: String, share: Double, color: Color)] = [
            ("Beginner", terrain.beginner, SnowTheme.C.terrainBeginner), ("Intermediate", terrain.intermediate, SnowTheme.C.terrainIntermediate),
            ("Advanced", terrain.advanced, SnowTheme.C.terrainAdvanced), ("Expert", terrain.expert, SnowTheme.C.terrainExpert)]
        let drawn = parts.filter { $0.share > 0 }, total = max(1, SnowMath.sum(drawn.map(\.share)))     // rounded shares can add up to 101
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            GeometryReader { geo in
                let width = max(0, geo.size.width - 2 * CGFloat(max(0, drawn.count - 1)))
                HStack(spacing: 2) { ForEach(drawn, id: \.name) { p in p.color.frame(width: width * p.share / total) } }
            }
            .frame(height: 16).clipShape(Capsule())
            FlowLayout(spacing: SnowTheme.Space.m) {
                ForEach(parts, id: \.name) { p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(p.color).frame(width: 11, height: 11)
                        Text("\(p.name) \(Int(WebMath.round(p.share)))%").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.map { "\($0.name) \(Int(WebMath.round($0.share))) percent" }.joined(separator: ", "))
        SourceNote(text: "Share of the runs mapped on OpenStreetMap, by difficulty.")
    }
}
