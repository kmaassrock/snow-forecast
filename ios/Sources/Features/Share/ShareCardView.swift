import SwiftUI

/// Everything the picture shows, worked out the way the page does (share-image.js shareImageData).
struct ShareCardContent {
    struct Tile: Identifiable {
        enum Tone { case plain, powder, good }
        let label: String, value: String, note: String, tone: Tone
        var id: String { label }
    }
    let name: String, region: String, elevation: String
    let tiles: [Tile]
    let bars: [StakeBars.Bar], today: DayKey
    let best: (title: String, why: String)?
    let updated: String, site: String

    /// Nil without a forecast for today or later.
    init?(_ c: MountainContext, report: ResortReport?, station: StationReport?, saved: Bool) {
        let days = Array(c.upcoming.prefix(10)), f = c.forecast, today = f.todayStr
        guard let first = days.first else { return nil }
        name = c.resort.name; region = c.resort.region
        elevation = "\(f.elevation.rawValue.capitalized) mountain · \(Format.feet(meters: c.resort.elevations[f.elevation]))"
        self.today = today
        // Snow only: flakes and day flags have no room at this size.
        bars = days.map { d in
            var b = StakeBars.Bar.forecast(d, c)
            b.flags = []
            return StakeBars.Bar(date: b.date, inches: b.inches, fell: b.fell, type: b.type, flakes: 0, measured: false)
        }

        var tiles: [Tile] = []
        func tone(_ inches: Double) -> Tile.Tone { SnowTheme.isPowder(inches) ? .powder : .plain }
        let start = c.todayIndex ?? 0, fell = first.date == today ? ScoringEngine.fallen(first, c) : 0
        if let total = ForecastEngine.periodTotal(f, from: start, through: start + 4) {
            let ahead = max(0, total.snow - fell), from = Self.day(first.date, today, tomorrow: "Tmw")
            tiles.append(Tile(label: "Next 5 days", value: Format.inches(ahead), note: days.count >= 5 ? "\(from)–\(Format.weekday(days[4].date))" : "", tone: tone(ahead)))
        }
        // Measured snow only. The page's "~" estimate stays off the picture.
        let last = ScoringEngine.last24(c, report: report, station: station)
        if let shown = last.shown, !last.isEstimate {
            let source = last.kind == "resort report" ? last.source : station.map { "\($0.station.name) station" } ?? last.source
            tiles.append(Tile(label: "Last 24 hours", value: Format.inches(shown), note: source, tone: tone(shown)))
        }
        let best = ScoringEngine.bestDay(c)
        if let day = best?.day.date { tiles.append(Tile(label: "Best day", value: Self.day(day, today, tomorrow: "Tmrw"), note: Format.shortDate(day), tone: .good)) }
        self.tiles = tiles
        self.best = best.map { ("Best day to ski: \(ScoringEngine.shortDay($0.day.date))", $0.why.prefix(1).uppercased() + $0.why.dropFirst() + ".") }

        updated = (saved ? "Saved " : "Updated ") + Self.when(f.fetchedAt, now: c.now)
        site = Self.address(AppConfig.siteURL)
    }

    private static func day(_ day: DayKey, _ today: DayKey, tomorrow: String) -> String {
        day == today ? "Today" : day == WebMath.addDays(today, 1) ? tomorrow : Format.weekday(day)
    }
    /// savedWhen: "Wed 10:05 AM", or "Dec 17 10:05 AM" from 6 days back, on this phone's clock.
    static func when(_ at: Date, now: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone
        f.dateFormat = now.timeIntervalSince(at) < 6 * 86_400 ? "EEE h:mm a" : "MMM d h:mm a"
        return f.string(from: at)
    }
    /// "kmaassrock.github.io/snow-forecast"
    static func address(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return (url.host() ?? "") + (path.hasSuffix("/") ? String(path.dropLast()) : path)
    }

    var spoken: String {
        ([name, region, elevation] + tiles.map { "\($0.label), \($0.value), \($0.note)" } + [best?.title, best?.why].compactMap { $0 } + [updated])
            .joined(separator: ". ").replacingOccurrences(of: "..", with: ".").spoken
    }
}

/// The 1080 × 1350 picture (02 §4.14). Always Light, with fixed sizes and shapes only: ImageRenderer leaves scroll views, maps and
/// AsyncImage blank. Numbers named "y" are measured from the top of the picture, and for text they are the baseline.
struct ShareCardView: View {
    static let size = CGSize(width: 1080, height: 1350)
    private static let margin: CGFloat = 64, wide: CGFloat = 952
    let content: ShareCardContent

    var body: some View {
        ZStack(alignment: .topLeading) {
            SnowTheme.C.canvas.frame(width: Self.size.width, height: Self.size.height)
            MountainHeroBackground(elevation: nil, ridgeHeight: 140).frame(width: Self.size.width, height: 430)
            title
            HStack(spacing: 20) { ForEach(content.tiles) { ShareStatTile(tile: $0) } }
                .frame(width: Self.wide, height: 196).offset(x: Self.margin, y: 372)
            chart.frame(width: Self.wide, height: 484).offset(x: Self.margin, y: 596)
            if let best = content.best { bestDay(best) }
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    @ViewBuilder private var title: some View {
        HStack(spacing: 12) {
            Image(systemName: "snowflake")
            Text(verbatim: "Snow Forecast")
        }
        .font(.system(size: 28, weight: .semibold)).foregroundStyle(SnowTheme.C.heroInk2)
        .shareBaseline(x: Self.margin, y: 104)
        Text(verbatim: content.name).font(.system(size: 96, weight: .heavy)).foregroundStyle(SnowTheme.C.heroInk)
            .shareFit(width: Self.wide, minScale: 0.5).shareBaseline(x: Self.margin, y: 200)
        Text(verbatim: content.region).font(.system(size: 40, weight: .medium)).foregroundStyle(SnowTheme.C.heroInk2)
            .shareFit(width: Self.wide, minScale: 0.5).shareBaseline(x: Self.margin, y: 256)
        // Solid enough that white text stays readable over the snowcaps behind it.
        Text(verbatim: content.elevation).font(.system(size: 28, weight: .bold)).foregroundStyle(SnowTheme.C.heroInk).fixedSize()
            .padding(.horizontal, 22).frame(height: 52)
            .background(SnowTheme.C.heroMid.opacity(0.9), in: Capsule())
            .overlay { Capsule().strokeBorder(SnowTheme.C.heroGlassLine, lineWidth: 2) }
            .offset(x: Self.margin, y: 284)
    }

    private var chart: some View {
        ZStack(alignment: .topLeading) {
            SharePanel()
            Text(verbatim: "Next \(content.bars.count) days").font(.system(size: 34, weight: .bold)).foregroundStyle(SnowTheme.C.ink)
                .shareBaseline(x: 32, y: 60)
            Text(verbatim: "Daily snow, inches").font(.system(size: 24, weight: .medium)).foregroundStyle(SnowTheme.C.ink2)
                .frame(width: Self.wide - 64, alignment: .trailing).shareBaseline(x: 32, y: 60)
            StakeBars(bars: content.bars, today: content.today, height: 272, fixedScale: 2.8)
                .frame(width: Self.wide - 48).offset(x: 20, y: 96)
        }
    }

    @ViewBuilder private func bestDay(_ best: (title: String, why: String)) -> some View {
        Text(verbatim: best.title).font(.system(size: 34, weight: .bold)).foregroundStyle(SnowTheme.C.good)
            .shareFit(width: Self.wide, minScale: 0.7).shareBaseline(x: Self.margin, y: 1140)
        Text(verbatim: best.why).font(.system(size: 30, weight: .medium)).foregroundStyle(SnowTheme.C.ink).lineSpacing(4)
            .lineLimit(2).minimumScaleFactor(0.8).frame(width: Self.wide, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            .shareBaseline(x: Self.margin, y: 1184)
    }

    private var footer: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(SnowTheme.C.hairline).frame(width: Self.wide, height: 2).offset(x: Self.margin, y: 1246)
            HStack(alignment: .firstTextBaseline, spacing: 32) {
                Text(verbatim: content.updated).font(.system(size: 26, weight: .medium)).foregroundStyle(SnowTheme.C.ink2).fixedSize()
                Text(verbatim: content.site).font(.system(size: 26, weight: .bold)).foregroundStyle(SnowTheme.C.accent)
                    .lineLimit(1).minimumScaleFactor(0.55).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(width: Self.wide).shareBaseline(x: Self.margin, y: 1298)
        }
    }
}

private struct ShareStatTile: View {
    let tile: ShareCardContent.Tile
    var body: some View {
        GeometryReader { geo in
            let inner = geo.size.width - 52
            ZStack(alignment: .topLeading) {
                SharePanel()
                Text(verbatim: tile.label).font(.system(size: 28, weight: .bold)).foregroundStyle(SnowTheme.C.ink2)
                    .shareFit(width: inner, minScale: 0.7).shareBaseline(x: 26, y: 50)
                Text(verbatim: tile.value).font(.system(size: 84, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(color)
                    .shareFit(width: inner, minScale: 0.48).shareBaseline(x: 26, y: 134)
                Text(verbatim: tile.note).font(.system(size: 26, weight: .medium)).foregroundStyle(SnowTheme.C.ink2)
                    .shareFit(width: inner, minScale: 0.62).shareBaseline(x: 26, y: 172)
            }
        }
    }
    private var color: Color {
        switch tile.tone { case .plain: SnowTheme.C.ink; case .powder: SnowTheme.C.powder; case .good: SnowTheme.C.good }
    }
}

private struct SharePanel: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous).fill(SnowTheme.C.surface)
            .shadow(color: Color(hex: 0x0A1A2F, opacity: 0.10), radius: 12, y: 6)
    }
}

private extension View {
    /// Puts the first baseline at `y` from the top of a top-leading ZStack.
    func shareBaseline(x: CGFloat, y: CGFloat) -> some View { alignmentGuide(.top) { $0[.firstTextBaseline] - y }.offset(x: x) }
    func shareFit(width: CGFloat, minScale: CGFloat) -> some View { lineLimit(1).minimumScaleFactor(minScale).frame(width: width, alignment: .leading) }
}
