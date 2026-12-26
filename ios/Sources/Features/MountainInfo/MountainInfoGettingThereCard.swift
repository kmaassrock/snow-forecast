import SwiftUI

/// Drive time, directions to the base area and road status (app.js renderGettingThere, roadStatusHTML).
struct MountainInfoGettingThereCard: View {
    let resort: Resort
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var roads: RoadsFeed?
    @State private var asked = false

    var body: some View {
        Card(title: "Getting there") {
            driveLine
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SnowTheme.Space.s) { mapButtons }
                VStack(spacing: SnowTheme.Space.s) { mapButtons }
            }
            VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                Text("Road conditions").font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader)
                TimelineView(.everyMinute) { status(now: $0.date) }     // an old report has to leave the screen by itself
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(links, id: \.url) { l in if let url = URL(string: l.url) { MountainInfoLinkRow(title: l.name, url: url) } }
                }
            }
            SourceNote(text: "Directions go to the main base area. Mountain roads close for storms and avalanche control; check before you leave on a powder day.")
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                let loaded = await env.services.feeds.load(.roads, policy: .ifStale)
                guard !Task.isCancelled else { return }
                roads = loaded?.value ?? roads
                asked = true
                try? await Task.sleep(for: .seconds(1800))
            }
        }
    }

    // MARK: Drive and directions

    @ViewBuilder private var driveLine: some View {
        if let drive = env.settings.drive {
            let from = drive.label.flatMap { $0.isEmpty ? nil : $0 } ?? "your location"
            if let seconds = drive.times[resort.id] {
                Label {
                    Text("About \(Text(Format.drive(seconds)).fontWeight(.bold)) from \(from) in good conditions").fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "car.fill").foregroundStyle(SnowTheme.C.ink3) }
                    .font(SnowTheme.F.body).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
            } else {
                locationButton("No drive time from \(from). Choose another place")
            }
        } else { locationButton("Set your location to see the drive time") }
    }
    private func locationButton(_ title: String) -> some View {
        Button { env.router.sheet = .location } label: {
            Label(title, systemImage: "car.fill").font(SnowTheme.F.body.weight(.medium)).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(SnowTheme.C.accent)
    }
    /// Both open outside the app: the addresses belong to the Maps apps, which an in-app Safari page can't start.
    @ViewBuilder private var mapButtons: some View {
        if resort.base.count >= 2 {
            let spot = "\(resort.base[0]),\(resort.base[1])"
            mapButton("Apple Maps", "https://maps.apple.com/?daddr=\(spot)", filled: true)
            mapButton("Google Maps", "https://www.google.com/maps/dir/?api=1&destination=\(spot)", filled: false)
        }
    }
    private func mapButton(_ title: String, _ address: String, filled: Bool) -> some View {
        Button { if let url = URL(string: address) { openURL(url) } } label: {
            Label(title, systemImage: filled ? "arrow.triangle.turn.up.right.diamond.fill" : "map")
                .font(SnowTheme.F.body.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, SnowTheme.Space.m).frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget)
                .foregroundStyle(filled ? SnowTheme.C.onAccent : SnowTheme.C.accent)
                .background { if filled { Capsule().fill(SnowTheme.C.accent) } else { Capsule().strokeBorder(SnowTheme.C.accent, lineWidth: 1) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Directions in \(title)")
    }

    // MARK: Roads

    private static let life: TimeInterval = 12 * 3600
    private var links: [NamedLink] {
        (env.catalog.cottonwoods.contains(resort.id) ? [NamedLink(name: "Cottonwood Canyons (UDOT)", url: "https://cottonwoodcanyons.udot.utah.gov/")] : [])
            + (env.catalog.roadSites[resort.state] ?? [])
    }
    /// A road checked more than 12 hours ago, or at an unreadable time, is never shown.
    private func current(_ now: Date) -> [MountainInfoRoadRow.Item] {
        (roads?.mountains[resort.id] ?? []).enumerated().compactMap { i, road in
            guard let at = ISOTime.date(road.at), let checked = road.checked.isEmpty ? at : ISOTime.date(road.checked),
                  now.timeIntervalSince(checked) < Self.life else { return nil }
            return .init(id: i, road: road, at: at)
        }
    }
    @ViewBuilder private func status(now: Date) -> some View {
        let rows = current(now)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                ForEach(rows) { MountainInfoRoadRow(item: $0, zone: resort.timeZone, now: now) }
                MountainInfoHint("Checked every 3 hours from the official road feed. Tap a source or the links below for live conditions.")
            }
        } else if asked, roads == nil {
            MountainInfoHint("Live road status isn't available right now. The links below have it.")
        }
    }
}

/// Dot and word for how bad it is, then the road, its status, when it was reported and by whom.
struct MountainInfoRoadRow: View {
    struct Item: Identifiable { let id: Int, road: RoadsFeed.Road, at: Date }
    let item: Item, zone: TimeZone, now: Date

    private var severity: Int? { item.road.severity.map { min(3, max(0, $0)) } }
    private var word: String? { severity.map { ["Open", "Advisory", "Restrictions", "Closed or chains on all"][$0] } }

    var body: some View {
        let road = item.road, color = SnowTheme.C.road(severity), when = MountainInfoTime.clock(item.at, zone, now: now)
        let status = road.status + (road.where_.map { $0.isEmpty ? "" : ", near \($0)" } ?? "")
        HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
            Image(systemName: severity == nil ? "circle" : "circle.fill").font(.caption2).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    FlowLayout(spacing: 6) {
                        Text(road.road).fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink)
                        if let word { Text(word).fontWeight(.semibold).foregroundStyle(color) }
                    }
                    Text(status).foregroundStyle(SnowTheme.C.ink)
                    if let detail = road.detail, !detail.isEmpty { Text(detail).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2) }
                }
                .font(SnowTheme.F.body).fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([road.road, word, status, road.detail].compactMap { $0?.spoken }.joined(separator: ". "))
                source(when)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func source(_ when: String) -> some View {
        if let url = URL(string: item.road.url), url.scheme == "https" {
            SafariLink(url: url) {
                HStack(spacing: 4) {
                    Text("\(when) ·").foregroundStyle(SnowTheme.C.ink3)
                    Text(item.road.source).foregroundStyle(SnowTheme.C.accent)
                    Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(SnowTheme.C.accent).accessibilityHidden(true)
                }
                .font(SnowTheme.F.caption).monospacedDigit().frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
            .accessibilityLabel("\(item.road.source), reported \(when)")
        } else {
            Text("\(when) · \(item.road.source)").font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
        }
    }
}
