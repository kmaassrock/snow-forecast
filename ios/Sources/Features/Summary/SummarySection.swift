import SwiftUI

/// The first section: snow summary, right now, snow report, cams (02 §4.2). Each card stands alone when another has nothing to show.
struct SummarySection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var held: Forecast?                           // the last one drawn, dimmed while another elevation loads

    var body: some View {
        let m = env.mountain, live = m.context()
        let c = live ?? (m.phase == .loading ? held : nil).flatMap { $0.resortID == m.resort.id ? MountainContext(resort: m.resort, forecast: $0, now: .now) : nil }
        VStack(spacing: SnowTheme.Space.m) {
            if let c {
                Group {
                    SummarySnowCard(c: c)
                    SummaryHelpCard(c: c)
                    SummaryRightNowCard(c: c)
                }
                .opacity(live == nil ? 0.6 : 1).disabled(live == nil)
            } else if m.phase == .loading {                      // after a failure the screen says so itself, even while it tries again
                SummaryPlaceholder()
            }
            SummarySnowReportCard()
            CamsCard()
            links
        }
        .id(m.resort.id)                                         // a new mountain starts fresh: strip position, chosen day, first bar growth
        .onChange(of: m.forecast?.fetchedAt, initial: true) { if let f = m.forecast { held = f } }
    }

    private var links: some View {
        VStack(spacing: 0) {
            link("How accurate are these forecasts?", "target") { env.router.push(.scoreboard(region: nil)) }
            Divider().overlay(SnowTheme.C.hairline).padding(.leading, SnowTheme.Space.l)
            link("Add the Home Screen widget", "square.grid.2x2") { env.router.sheet = .widgetHelp }
        }
        .cardSurface()
    }
    private func link(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: SnowTheme.Space.m) {
                Image(systemName: symbol).foregroundStyle(SnowTheme.C.ink2).frame(minWidth: 24)
                Text(title).foregroundStyle(SnowTheme.C.ink).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
            }
            .font(SnowTheme.F.body).padding(.horizontal, SnowTheme.Space.l).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The real layout with nothing in it, so nothing jumps when the forecast lands.
private struct SummaryPlaceholder: View {
    private static let day = "2026-01-05"
    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            Card(title: "") {
                VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Next 5 days").font(SnowTheme.F.cardTitle)
                        Text("14\"").font(.system(size: 64, weight: .heavy, design: .rounded))
                        Text("Light · through Sat").font(SnowTheme.F.label)
                    }
                    StatGrid { StatTile(value: "4\"", label: "Last 24 hrs", source: "resort report"); StatTile(value: "Fri", label: "Best day", source: "6\" by 9 am") }
                    StakeBars(bars: (0..<15).map { StakeBars.Bar(date: WebMath.addDays(Self.day, $0), inches: [2, 1, 4, 3, 1][$0 % 5], fell: 0, type: nil, flakes: 0, measured: false) },
                              today: Self.day, showStakeMarks: false)
                    Text("Snow Thu Dec 25 through Fri Dec 26: about 11\", light. Best day to ski: Fri Dec 26, 6\" by 9 am, light winds.").font(SnowTheme.F.body)
                }
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
                SummaryStatusLine()
            }
            Card(title: "Right now") {
                VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                    Text("18° Partly cloudy").font(SnowTheme.F.bigNumber)
                    ForEach(0..<4, id: \.self) { _ in Text("Wind and gusts, W 12 mph").font(SnowTheme.F.body) }
                }
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
            }
        }
    }
}

/// How old the forecast is, for which elevation, and what is still on its way. Redrawn every minute.
struct SummaryStatusLine: View {
    @Environment(AppEnvironment.self) private var env
    @State private var isSlow = false

    var body: some View {
        let m = env.mountain
        TimelineView(.everyMinute) { clock in
            let status = ForecastStatus.line(m, slow: isSlow, now: clock.date)
            Text(status.text).font(SnowTheme.F.caption).monospacedDigit()
                .foregroundStyle(status.tone == .error ? SnowTheme.C.danger : SnowTheme.C.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(status.text.spoken)
        }
        .task(id: "\(m.resort.id) \(m.elevation.rawValue) \(m.forecast == nil && m.isRefreshing)") {
            isSlow = false
            guard m.forecast == nil else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { isSlow = true }
        }
    }
}

/// Times at the mountain, as the web prints them.
enum SummaryClock {
    /// "Wed 10:05 AM"
    static func weekdayTime(_ d: Date, _ r: Resort) -> String { text(d, r, "EEE h:mm a") }
    /// "10am"
    static func hour(_ d: Date, _ r: Resort) -> String { text(d, r, "ha").lowercased() }
    static func instant(_ iso: String) -> Date? {
        (try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(iso, strategy: .iso8601))
    }
    private static func text(_ d: Date, _ r: Resort, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = r.timeZone; f.dateFormat = format
        return f.string(from: d)
    }
}
