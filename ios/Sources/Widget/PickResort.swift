import AppIntents

// Edit Widget. These types belong to the widget target only: in both targets they would register twice (03 §5.4).

struct ResortEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mountain"
    static let defaultQuery = ResortQuery()
    let id: String
    let name: String
    let region: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(region)") }

    init(_ r: Resort) { id = r.id; name = r.name; region = r.region }
}

/// Reads the widget's own catalog.json, so the list works with no network and before the app has ever been opened.
struct ResortQuery: EntityStringQuery {
    private static let all = BundledDataLoader.resorts.map(ResortEntity.init).sorted { $0.name < $1.name }

    func entities(for identifiers: [String]) async throws -> [ResortEntity] { Self.all.filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [ResortEntity] {
        let text = string.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? Self.all : Self.all.filter { $0.name.localizedStandardContains(text) || $0.region.localizedStandardContains(text) }
    }
    func suggestedEntities() async throws -> [ResortEntity] { Self.all }
    func defaultResult() async -> ResortEntity? { Self.all.first { $0.id == Catalog.defaultResortID } }
}

struct PickResort: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Mountain"
    static let description = IntentDescription("Choose the mountain this widget shows.")
    @Parameter(title: "Mountain") var resort: ResortEntity?
}
