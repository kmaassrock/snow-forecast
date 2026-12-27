import Foundation

enum BundledDataLoader {
    /// App and tests carry the folder "BundledData"; the widget carries catalog.json at its root. Tries both.
    static func url(_ name: String, in bundle: Bundle = here) -> URL? {
        bundle.url(forResource: name, withExtension: "json", subdirectory: "BundledData") ?? bundle.url(forResource: name, withExtension: "json")
    }
    static func decode<T: Decodable>(_ type: T.Type, _ name: String) -> T? { url(name).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(type, from: $0) } }
    static var here: Bundle { Bundle(for: Token.self) }                                  // .main is xctest in the unhosted test bundle
    private final class Token {}

    private struct CatalogFile: Decodable { let states: [StateName], resorts: [Resort] }
    private struct CamFile: Decodable { let cams: [String: [Cam]], pages: [String: String] }
    private struct RoadFile: Decodable { let sites: [String: [NamedLink]], cottonwoods: [String] }
    private struct TopicFile: Decodable { let prefix: String, tiers: [Int], weekendRegions: [String] }
    private static let file = decode(CatalogFile.self, "catalog")
    static let resorts: [Resort] = file?.resorts ?? []                                   // all the widget needs
    static let catalog: Catalog = {
        let cams = decode(CamFile.self, "cams"), roads = decode(RoadFile.self, "road-sites"), topics = decode(TopicFile.self, "alert-topics")
        let passes = decode([PassInfo].self, "passes") ?? []
        return Catalog(resorts: resorts, byID: Dictionary(uniqueKeysWithValues: resorts.map { ($0.id, $0) }), states: file?.states ?? [],
                       cams: cams?.cams ?? [:], camPages: cams?.pages ?? [:], reportLinks: decode([String: String].self, "report-links") ?? [:],
                       passes: Dictionary(uniqueKeysWithValues: passes.map { ($0.key, $0) }), roadSites: roads?.sites ?? [:], cottonwoods: Set(roads?.cottonwoods ?? []),
                       alertTopicPrefix: topics?.prefix ?? "", alertTiers: topics?.tiers ?? [], weekendRegions: topics?.weekendRegions ?? [])
    }()
}
