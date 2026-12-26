import WidgetKit

struct WidgetSnowEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var isPlaceholder = false
}

struct SnowTimelineProvider: AppIntentTimelineProvider {
    private static let path = "data/upcoming.json"

    /// Equal bars and hidden numbers, so nothing here can be read as a forecast.
    func placeholder(in context: Context) -> WidgetSnowEntry {
        let bars = (1...6).map { UpcomingDay(date: WebMath.addDays("2026-12-23", $0), snow: 3, q: nil, fell: nil, n: nil, l: nil, g: nil) }
        let snapshot = WidgetSnapshot(resortID: Catalog.defaultResortID, name: "Purgatory", next7: 12, tomorrow: 3, last24: 3, bars: bars, anyPowder: false, dataAge: nil)
        return WidgetSnowEntry(date: .now, snapshot: snapshot, isPlaceholder: true)
    }

    /// The gallery draws the copy on the phone, when there is one, so it never waits for the network.
    func snapshot(for configuration: PickResort, in context: Context) async -> WidgetSnowEntry {
        let saved = context.isPreview ? Self.saved() : nil
        let feed = if let saved { saved } else { await Self.latest() }
        return entries(configuration, feed)[0]
    }

    /// The site's data changes every 3 hours. The second entry moves "Tomorrow" on at the mountain's midnight.
    func timeline(for configuration: PickResort, in context: Context) async -> Timeline<WidgetSnowEntry> {
        Timeline(entries: entries(configuration, await Self.latest()), policy: .after(.now.addingTimeInterval(3 * 3600)))
    }

    private func entries(_ configuration: PickResort, _ feed: UpcomingFeed?) -> [WidgetSnowEntry] {
        let all = BundledDataLoader.resorts, id = configuration.resort?.id ?? Catalog.defaultResortID
        guard let resort = all.first(where: { $0.id == id }) else {
            // A mountain that has left the list keeps its name and says there is no forecast.
            let gone = WidgetSnapshot(resortID: id, name: configuration.resort?.name ?? "Snow forecast", next7: nil, tomorrow: nil, last24: nil, bars: [], anyPowder: false, dataAge: nil)
            return [WidgetSnowEntry(date: .now, snapshot: gone)]
        }
        return WidgetTimeline.entries(resort, feed: feed, now: .now).map { WidgetSnowEntry(date: $0.date, snapshot: $0.snapshot) }
    }

    // MARK: The feed

    /// The site's file, or the last good copy when the check fails or the new file can't be read.
    private static func latest() async -> UpcomingFeed? {
        guard let fresh = try? await DataStore.revalidate(path), let feed = decode(fresh) else { return saved() }
        DataStore.save(fresh, path)
        return feed
    }
    private static func saved() -> UpcomingFeed? { DataStore.saved(path).flatMap(decode) }
    private static func decode(_ e: DataStore.Envelope) -> UpcomingFeed? { try? LenientJSON.decode(UpcomingFeed.self, from: e.body) }
}
