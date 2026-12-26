import Foundation

/// Daily snow on the ground, published a week or more late: history only.
struct EnvironmentCanadaClient: Sendable {
    let http: any HTTPClient
    private struct Answer: Decodable {
        struct Day: Decodable { let LOCAL_DATE: String, SNOW_ON_GROUND: Double? }        // "2026-12-15 00:00:00", cm
        struct Feature: Decodable { let properties: Day }
        let features: [Feature]
    }
    func depths(_ station: String, from: DayKey, to: DayKey) async throws -> [DayKey: Double] {
        let url = URL("https://api.weather.gc.ca/collections/climate-daily/items",
                      query: ["f": "json", "CLIMATE_IDENTIFIER": station, "datetime": "\(from)/\(to)", "limit": "1000", "properties": "LOCAL_DATE,SNOW_ON_GROUND"])
        let days = try await http.json(Answer.self, url).features.map(\.properties)
        return Dictionary(days.compactMap { d in d.SNOW_ON_GROUND.map { (String(d.LOCAL_DATE.prefix(10)), $0 / 2.54) } }, uniquingKeysWith: { _, b in b })
    }
}
