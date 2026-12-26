import Foundation

/// api.weather.gov, for US mountains. Alerts live in memory for 10 minutes and are never written to disk.
actor NWSClient: WeatherServiceRepository {
    private struct Office: Codable { var cwa: String, city: String }
    private struct Product: Codable { let id: String, text: String, issued: String?; var at: Date }
    private struct Point: Decodable { struct P: Decodable { let cwa: String? }; let properties: P }
    private struct Listing: Decodable { struct Item: Decodable { let id: String, issuanceTime: String? }
        let graph: [Item]
        enum CodingKeys: String, CodingKey { case graph = "@graph" } }
    private struct Text: Decodable { let productText: String?, issuanceTime: String? }

    private static let api = "https://api.weather.gov", timeout: TimeInterval = 12, keptOffices = 3
    private static let abroad: Set<String> = ["BC", "AB", "QC"]
    private let http: any HTTPClient, defaults: UserDefaults, file: URL
    private var alerts: [String: Remembered<[WeatherAlert]>] = [:]
    private var noOffice = Set<String>()                         // asked this visit, and there is none
    private var products: [String: Product]?

    init(http: any HTTPClient, defaults: UserDefaults = .standard, folder: URL = .cachesDirectory.appending(path: "SnowForecast", directoryHint: .isDirectory)) {
        self.http = http; self.defaults = defaults; file = folder.appending(path: "nws-afd.json")
    }
    private static func place(_ r: Resort) -> String { WebMath.fixed(r.lat, 4) + "," + WebMath.fixed(r.lon, 4) }

    func alerts(_ r: Resort, now: Date) async throws -> [WeatherAlert] {
        if Self.abroad.contains(r.state) { return [] }
        let list: [WeatherAlert]
        if let hit = alerts[r.id], hit.fresh(now, 600) { list = hit.value } else {
            let (data, _) = try await http.data(URL(string: "\(Self.api)/alerts/active?point=\(Self.place(r))")!, headers: ["Accept": "application/geo+json"], timeout: Self.timeout, tries: 1)
            list = try NWSAlerts.pick(data, now: now)
            alerts[r.id] = Remembered(value: list, at: now)
        }
        return list.filter { $0.ends.map { $0 > now } ?? true }
    }

    func discussion(_ r: Resort, now: Date) async throws -> ForecastDiscussion {
        guard !Self.abroad.contains(r.state), !noOffice.contains(r.id) else { throw ServiceError.noOffice }
        var office = try await office(r)
        let (product, stale) = try await product(office.cwa, now)
        let parsed = AFDParser.parse(product.text, cwa: office.cwa, issued: ISOTime.date(product.issued), isStale: stale)
        if parsed.office != office.cwa, parsed.office != office.city { office.city = parsed.office; keep(office, r) }
        return parsed
    }

    // MARK: Office: asked once per mountain, kept forever

    private func keep(_ o: Office, _ r: Resort) { defaults.set(try? JSONEncoder().encode(o), forKey: "nws-office:\(r.id)") }
    private func office(_ r: Resort) async throws -> Office {
        func isOffice(_ s: String) -> Bool { s.count == 3 && s.allSatisfy { $0.isASCII && $0.isUppercase } }
        if let saved = defaults.data(forKey: "nws-office:\(r.id)").flatMap({ try? JSONDecoder().decode(Office.self, from: $0) }), isOffice(saved.cwa) { return saved }
        do {
            let cwa = (try await http.json(Point.self, URL(string: "\(Self.api)/points/\(Self.place(r))")!, timeout: Self.timeout).properties.cwa ?? "").uppercased()
            guard isOffice(cwa) else { throw ServiceError.noOffice }
            let office = Office(cwa: cwa, city: "")
            keep(office, r)
            return office
        } catch ServiceError.http(404), ServiceError.http(400), ServiceError.noOffice { noOffice.insert(r.id); throw ServiceError.noOffice }
    }

    // MARK: Discussion: 30 minutes, last 3 offices on disk for when the service is down

    private func saved() -> [String: Product] {
        if let products { return products }
        let read = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Product].self, from: $0) } ?? [:]
        products = read
        return read
    }
    private func keep(_ p: Product, _ cwa: String) {
        var all = saved()
        all[cwa] = p
        all = Dictionary(uniqueKeysWithValues: all.sorted { $0.value.at > $1.value.at }.prefix(Self.keptOffices).map { ($0.key, $0.value) })
        products = all
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
    private func product(_ cwa: String, _ now: Date) async throws -> (Product, stale: Bool) {
        let old = saved()[cwa]
        if let old, (0..<1800).contains(now.timeIntervalSince(old.at)) { return (old, false) }
        do {
            guard let top = try await http.json(Listing.self, URL(string: "\(Self.api)/products/types/AFD/locations/\(cwa)")!, timeout: Self.timeout).graph.first else { throw ServiceError.badData }
            if var same = old, same.id == top.id { same.at = now; keep(same, cwa); return (same, false) }     // no need to download it again
            let id = top.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? top.id
            let text = try await http.json(Text.self, URL(string: "\(Self.api)/products/\(id)")!, timeout: Self.timeout)
            guard let body = text.productText, !body.isEmpty else { throw ServiceError.badData }
            let product = Product(id: top.id, text: body, issued: text.issuanceTime ?? top.issuanceTime, at: now)
            keep(product, cwa)
            return (product, false)
        } catch {
            guard let old, !(error is CancellationError) else { throw error }
            return (old, true)
        }
    }
}
