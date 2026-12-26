import Foundation
import XCTest

/// Answers URLSession requests from memory. Each test registers its own host-independent path, so tests can't meet each other's answers.
final class StubProtocol: URLProtocol {
    struct Reply { var status = 200, headers: [String: String] = [:], body = Data(), error: URLError.Code? = nil }
    nonisolated(unsafe) private static var handlers: [String: (URLRequest) -> Reply] = [:]
    private static let lock = NSLock()
    /// `match` is any part of the address.
    static func on(_ match: String, _ handler: @escaping (URLRequest) -> Reply) { lock.withLock { handlers[match] = handler } }
    static func reset() { lock.withLock { handlers = [:] } }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]; c.urlCache = nil
        return URLSession(configuration: c)
    }()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let address = request.url!.absoluteString
        let handler = Self.lock.withLock { Self.handlers.first { address.contains($0.key) }?.value }
        let reply = handler?(request) ?? Reply(error: .notConnectedToInternet)
        if let code = reply.error { client?.urlProtocol(self, didFailWithError: URLError(code)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// An HTTPClient that answers by address after an optional delay, and remembers what was asked.
actor MockHTTP: HTTPClient {
    struct Answer: Sendable { var body = Data(), error: ServiceError?, delay: TimeInterval = 0 }
    private let answer: @Sendable (URL, Int) -> Answer
    private(set) var asked: [URL] = []
    init(_ answer: @escaping @Sendable (URL, Int) -> Answer) { self.answer = answer }
    func data(_ url: URL, headers: [String: String], timeout: TimeInterval, tries: Int) async throws -> (Data, HTTPURLResponse) {
        asked.append(url)
        let a = answer(url, asked.count)
        if a.delay > 0 { try await Task.sleep(for: .seconds(a.delay)) }
        if let error = a.error { throw error }
        return (a.body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    @discardableResult func next() -> Int { lock.withLock { n += 1; return n } }
    var value: Int { lock.withLock { n } }
}

extension XCTestCase {
    /// A folder of the test's own, removed afterwards.
    func scratchFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "snow-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    func scratchDefaults() throws -> UserDefaults {
        let id = "services.\(UUID().uuidString)", d = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults(suiteName: id)?.removePersistentDomain(forName: id) }
        return d
    }
    func resort(_ id: String) throws -> Resort { try XCTUnwrap(BundledDataLoader.catalog.byID[id]) }
    func time(_ iso: String) throws -> Date { try XCTUnwrap(ISOTime.date(iso)) }
}
func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }

func upcomingDay(_ date: DayKey, _ snow: Double, n: Double? = nil) -> UpcomingDay { UpcomingDay(date: date, snow: snow, q: nil, fell: nil, n: n, l: nil, g: nil) }
func upcomingFeed(_ entries: [String: ResortUpcoming], generated: String = "2026-12-23T17:00:00.000Z") -> UpcomingFeed { UpcomingFeed(generated: generated, resorts: entries, stations: nil) }

/// The smallest forecast that covers `days` days from `first`.
func smallForecast(_ id: String, _ e: Elevation = .mid, first: DayKey, days: Int = 3, ensemble: Bool = true, missing: [ModelID] = [], fetchedAt: Date) -> Forecast {
    let list = (0..<days).map { k -> DayForecast in
        let date = WebMath.addDays(first, k)
        let hour = HourForecast(time: date + "T10:00", date: date, skiDate: date, hour: 10, isEmpty: false, perModel: [.gfs: 1], perRain: [:], perWeather: [.gfs: .init(t: 20, w: 5, g: 9, sl: 4000)],
                                nModels: 1, feelsF: 10, rh: 80, snow: 1, swe: 2, rain: 0, tempF: 20, wind: 5, gust: 9, cloud: 50, dir: 270, freezeFt: nil, pop: nil)
        return DayForecast(date: date, hours: [hour], past: false, snow: 1, swe: 2, rainIn: 0, slr: 12, overnight: 0, lifts: 1, fallen: 0, hi: 20, lo: 10, feelsHi: 10, feelsLo: 0, rh: 80, wind: 5, gust: 9,
                           liftGust: 9, dir: 270, cloud: 50, snowLevel: nil, perModel: [.gfs: 1], nModels: 1, modelMin: 1, modelMax: 1, range: nil, pop: nil, rawSnow: nil, leadFactor: nil)
    }
    return Forecast(resortID: id, elevation: e, days: list, ens: [:], todayStr: first, hasEnsemble: ensemble, missing: missing, fetchedAt: fetchedAt)
}
