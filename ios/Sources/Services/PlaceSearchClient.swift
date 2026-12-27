import Foundation

/// Towns and ZIP codes by name, and the name of a rounded spot.
struct PlaceSearchClient: Sendable {
    let http: any HTTPClient
    private struct Answer: Decodable {
        struct Hit: Decodable { let name: String, latitude: Double, longitude: Double, country_code: String?, admin1: String? }
        let results: [Hit]?                                      // missing when nothing matches
    }
    private struct Reverse: Decodable { let address: [String: String]? }
    private static let west: Set<String> = ["Colorado", "Utah", "California", "New Mexico", "Arizona", "Wyoming", "Nevada", "Idaho", "Montana", "Oregon", "Washington"]

    /// Ski country first: the western states, the rest of the US, Canada, elsewhere; 6 at most. One place means there is nothing to choose:
    /// a US ZIP, a single match, or a single western one. Empty means no match.
    func search(_ query: String) async throws -> [Place] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let hits = try await http.json(Answer.self, URL("https://geocoding-api.open-meteo.com/v1/search", query: ["name": text, "count": "30", "language": "en"])).results ?? []
        let ranked = hits.enumerated().map { (rank: Self.rank($0.element), at: $0.offset, hit: $0.element) }.sorted { ($0.rank, $0.at) < ($1.rank, $1.at) }.prefix(6)
        let isZIP = text.count == 5 && text.allSatisfy { $0.isASCII && $0.isNumber }, west = ranked.filter { $0.rank == 0 }
        let pick = (isZIP ? ranked.first { $0.rank <= 1 } : nil) ?? (west.count == 1 ? west[0] : nil)
        return (pick.map { [$0] } ?? Array(ranked)).map { Self.place($0.hit) }
    }
    private static func rank(_ h: Answer.Hit) -> Int { h.country_code == "US" ? (west.contains(h.admin1 ?? "") ? 0 : 1) : h.country_code == "CA" ? 2 : 3 }
    private static func place(_ h: Answer.Hit) -> Place {
        let state = h.admin1.map { $0.isEmpty ? "" : ", \($0)" } ?? "", country = h.country_code.map { $0.isEmpty || $0 == "US" ? "" : " (\($0))" } ?? ""
        return Place(lat: h.latitude, lon: h.longitude, label: plain(h.name + state + country))
    }
    /// Names come from public map data.
    private static func plain(_ s: String) -> String { s.filter { $0 != "<" && $0 != ">" } }

    /// "Durango, CO", or the numbers when the lookup fails. Only the rounded spot is sent.
    func name(lat: Double, lon: Double) async -> String {
        let lat = WebMath.fixed(lat, 2), lon = WebMath.fixed(lon, 2)
        let url = URL("https://nominatim.openstreetmap.org/reverse", query: ["format": "json", "zoom": "12", "lat": lat, "lon": lon])
        guard let a = try? await http.json(Reverse.self, url).address,
              let town = ["city", "town", "village", "hamlet", "suburb", "county"].lazy.compactMap({ a[$0] }).first(where: { !$0.isEmpty }) else { return "\(lat), \(lon)" }
        let state = a["ISO3166-2-lvl4"]?.split(separator: "-").dropFirst().first.map { ", \($0)" } ?? ""
        return Self.plain(town + state)
    }
}
