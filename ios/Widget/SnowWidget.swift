import AppIntents
import SwiftUI
import WidgetKit

@main
struct SnowWidgets: WidgetBundle {
    var body: some Widget { SnowWidget() }
}

// MARK: Picking the mountain (long-press the widget > Edit Widget)

struct ResortEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Mountain"
    static var defaultQuery = ResortQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ResortQuery: EntityStringQuery {
    private func all() async -> [ResortEntity] {
        await DataStore.resorts().map { ResortEntity(id: $0.id, name: $0.name) }.sorted { $0.name < $1.name }
    }
    func entities(for identifiers: [String]) async throws -> [ResortEntity] {
        await all().filter { identifiers.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [ResortEntity] {
        await all().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }
    func suggestedEntities() async throws -> [ResortEntity] { await all() }
}

struct PickResort: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Mountain"
    static var description = IntentDescription("Choose the mountain this widget shows.")
    @Parameter(title: "Mountain") var resort: ResortEntity?
}

// MARK: Timeline

struct SnowEntry: TimelineEntry {
    let date: Date
    let id: String
    let name: String
    let forecast: ResortForecast?
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnowEntry {
        SnowEntry(date: .now, id: AppConfig.defaultResort, name: "Purgatory", forecast: nil)
    }

    func snapshot(for configuration: PickResort, in context: Context) async -> SnowEntry {
        await entry(for: configuration, fresh: !context.isPreview)
    }

    func timeline(for configuration: PickResort, in context: Context) async -> Timeline<SnowEntry> {
        // The site's data updates every 3 hours.
        Timeline(entries: [await entry(for: configuration, fresh: true)], policy: .after(.now.addingTimeInterval(3 * 3600)))
    }

    private func entry(for configuration: PickResort, fresh: Bool) async -> SnowEntry {
        let id = configuration.resort?.id ?? AppConfig.defaultResort
        let name = configuration.resort?.name
            ?? DataStore.bundledResorts.first { $0.id == id }?.name ?? "Purgatory"
        let up = fresh ? await DataStore.upcoming() : DataStore.cachedUpcoming()
        return SnowEntry(date: .now, id: id, name: name, forecast: up?.resorts[id])
    }
}

// MARK: Views

struct SnowWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SnowWidget", intent: PickResort.self, provider: Provider()) { entry in
            SnowWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.11, green: 0.23, blue: 0.4), Color(red: 0.055, green: 0.09, blue: 0.15)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .widgetURL(URL(string: "\(urlScheme)://resort/\(entry.id)"))
        }
        .configurationDisplayName("Snow forecast")
        .description("New snow coming at one mountain.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }

    private var urlScheme: String { Bundle.main.object(forInfoDictionaryKey: "URLScheme") as? String ?? "snowforecast" }
}

struct SnowWidgetView: View {
    let entry: SnowEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            if let f = entry.forecast {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Format.inches(f.next7)).font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("next 7 days").font(.caption2).foregroundStyle(.white.opacity(0.75))
                }
                if family == .systemMedium {
                    bars(f)
                } else {
                    Spacer(minLength: 0)
                    Text("Tomorrow \(Format.inches(f.tomorrow?.snow))").font(.caption.weight(.semibold))
                    if let r = f.recent24?.inches {
                        Text("Last 24 h \(Format.inches(r))").font(.caption2).foregroundStyle(.white.opacity(0.75))
                    }
                }
            } else {
                Spacer()
                Text("No forecast yet").font(.caption).foregroundStyle(.white.opacity(0.75))
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The next 7 days as bars, like the site's strip.
    private func bars(_ f: ResortForecast) -> some View {
        let days = Array((f.days ?? []).filter { $0.date > (f.todayStr ?? "") }.prefix(7))
        let top = max(days.map(\.snow).max() ?? 0, 6)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(days, id: \.date) { d in
                VStack(spacing: 2) {
                    Text(d.snow >= 1 ? Format.inches(d.snow) : "").font(.system(size: 10, weight: .semibold))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(d.snow >= 6 ? Color.purple : Color(red: 0.6, green: 0.8, blue: 1))
                        .frame(height: max(2, 44 * d.snow / top))
                    Text(String(Format.weekday(d.date).prefix(2))).font(.system(size: 10)).foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}
