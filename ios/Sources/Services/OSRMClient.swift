import Foundation

/// Driving times to every mountain in one request to the public OSRM router. They ignore winter closures.
struct OSRMClient: RoutingRepository {
    private struct Answer: Decodable { let code: String, durations: [[Double?]]? }
    let http: any HTTPClient
    private var search: PlaceSearchClient { PlaceSearchClient(http: http) }
    init(http: any HTTPClient) { self.http = http }

    func places(matching query: String) async throws -> [Place] { try await search.search(query) }

    /// `accuracy` means the phone's own location: its label is looked up here. The spot is rounded to about 1 km before anything is sent or saved.
    func driveTimes(from p: Place, accuracy: Double?, resorts: [Resort], now: Date) async throws -> DriveTimes {
        let lat = WebMath.fixed(p.lat, 2), lon = WebMath.fixed(p.lon, 2)
        let spots = ["\(lon),\(lat)"] + resorts.map { "\($0.base[1]),\($0.base[0])" }        // the base area; a ski area's center can snap to a back road
        let url = URL("https://router.project-osrm.org/table/v1/driving/" + spots.joined(separator: ";"), query: ["sources": "0", "annotations": "duration"])
        async let label = accuracy != nil || p.label.isEmpty ? search.name(lat: p.lat, lon: p.lon) : p.label
        let answer = try await http.json(Answer.self, url)
        guard answer.code == "Ok", let row = answer.durations?.first, row.count == resorts.count + 1 else { throw ServiceError.badData }
        let times = Dictionary(uniqueKeysWithValues: zip(resorts, row.dropFirst()).compactMap { r, s in s.map { (r.id, $0) } })     // no number: no road there
        return DriveTimes(lat: Double(lat)!, lon: Double(lon)!, label: await label, accuracy: accuracy, at: now, times: times)
    }
}
