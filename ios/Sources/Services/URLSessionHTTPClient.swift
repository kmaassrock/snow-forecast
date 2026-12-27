import Foundation

/// GET with the app's User-Agent, retries, and one shared request for callers asking for the same thing at once.
/// Nothing it fetches is ever written to disk: weather alerts, avalanche danger and road status must not outlive the app.
actor URLSessionHTTPClient: HTTPClient {
    private struct Flight { let id: UUID, task: Task<(Data, HTTPURLResponse), Error>; var waiting: Int }
    private let session: URLSession
    private let pause: @Sendable (TimeInterval) async throws -> Void
    private var flights: [String: Flight] = [:]

    /// `pause` waits between tries; tests replace it.
    init(session: URLSession = URLSessionHTTPClient.memoryOnly, pause: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.session = session; self.pause = pause
    }
    /// No cache at all, in memory or on disk. Each client keeps what it may, for as long as it may.
    static let memoryOnly: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Waits 1.5 s × try after a timeout or network error and 2 s × try after a 429 or 5xx. Any other status stops at once.
    func data(_ url: URL, headers: [String: String] = [:], timeout: TimeInterval = 20, tries: Int = 1) async throws -> (Data, HTTPURLResponse) {
        let key = url.absoluteString + headers.sorted { $0.key < $1.key }.map { "\n\($0.key): \($0.value)" }.joined()
        let flight: Flight
        if let shared = flights[key] { flight = shared; flights[key]?.waiting += 1 } else {
            let id = UUID(), session = session, pause = pause
            flight = Flight(id: id, task: Task { try await Self.fetch(url, headers, timeout, tries, session, pause) }, waiting: 1)
            flights[key] = flight
        }
        defer { if flights[key]?.id == flight.id { flights[key] = nil } }
        let result = try await withTaskCancellationHandler { try await flight.task.value } onCancel: { Task { await self.leave(key, flight.id) } }
        try Task.checkCancellation()
        return result
    }

    /// The request stops only when everybody who wanted it has gone.
    private func leave(_ key: String, _ id: UUID) {
        guard var flight = flights[key], flight.id == id else { return }
        flight.waiting -= 1
        if flight.waiting > 0 { flights[key] = flight } else { flight.task.cancel(); flights[key] = nil }
    }

    private static func fetch(_ url: URL, _ headers: [String: String], _ timeout: TimeInterval, _ tries: Int, _ session: URLSession,
                              _ pause: @Sendable (TimeInterval) async throws -> Void) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        for attempt in 1... {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ServiceError.badData }
                if (200..<300).contains(http.statusCode) { return (data, http) }
                guard attempt < tries, http.statusCode == 429 || http.statusCode >= 500 else { throw ServiceError.http(http.statusCode) }
                try await pause(2 * Double(attempt))
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                guard attempt < tries else { throw error.code == .timedOut ? ServiceError.timeout : .offline }
                try await pause(1.5 * Double(attempt))
            }
        }
        throw ServiceError.offline
    }
}

extension HTTPClient {
    /// One GET, decoded off the main actor. 20 s and a single try unless a service needs otherwise.
    func json<T: Decodable>(_ type: T.Type, _ url: URL, headers: [String: String] = [:], timeout: TimeInterval = 20, tries: Int = 1) async throws -> T {
        let (data, _) = try await data(url, headers: headers, timeout: timeout, tries: tries)
        do { return try JSONDecoder().decode(type, from: data) } catch { throw ServiceError.badData }
    }
}
extension URL {
    /// `base` plus a query, in the order given.
    init(_ base: String, query: KeyValuePairs<String, String>) {
        var c = URLComponents(string: base)!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")   // a bare + reads as a space
        self = c.url!
    }
}

/// A value kept in memory for a while. Failures are never kept.
struct Remembered<Value: Sendable>: Sendable {
    let value: Value, at: Date
    func fresh(_ now: Date, _ seconds: TimeInterval) -> Bool { (0..<seconds).contains(now.timeIntervalSince(at)) }
}
