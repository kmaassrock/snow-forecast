import Foundation

/// The last 2 hours of radar: every third 10-minute picture, ending on the newest.
actor RainViewerClient: RadarRepository {
    private struct Answer: Decodable {
        struct Frame: Decodable { let time: Double, path: String }
        struct Radar: Decodable { let past: [Frame] }
        let host: String, radar: Radar
    }
    private let http: any HTTPClient
    private var list: Remembered<[RadarFrame]>?
    init(http: any HTTPClient) { self.http = http }

    func frames(now: Date) async throws -> [RadarFrame] {
        if let list, list.fresh(now, 600) { return list.value }
        let answer = try await http.json(Answer.self, URL(string: "https://api.rainviewer.com/public/weather-maps.json")!)
        let frames = RadarTiles.pick(answer.radar.past).map { RadarFrame(time: Date(timeIntervalSince1970: $0.time), urlTemplate: "\(answer.host)\($0.path)/256/{z}/{x}/{y}/2/1_1.png") }
        guard !frames.isEmpty else { throw ServiceError.badData }
        list = Remembered(value: frames, at: now)
        return frames
    }
}

/// Pictures for RadarTileOverlay: `RadarTileOverlay(template: frame.urlTemplate) { try await RadarTileLoader.shared.data($0) }`.
/// Sixteen zoom 9 tiles share one zoom 7 picture, so requests under way are shared and finished ones kept, in memory only.
actor RadarTileLoader {
    static let shared = RadarTileLoader()
    private let session: URLSession
    private var loading: [URL: Task<Data, Error>] = [:]
    init(session: URLSession? = nil) {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = URLCache(memoryCapacity: 50 << 20, diskCapacity: 0)
        c.requestCachePolicy = .returnCacheDataElseLoad          // a past picture never changes
        c.timeoutIntervalForRequest = 20; c.httpMaximumConnectionsPerHost = 6
        self.session = session ?? URLSession(configuration: c)
    }
    func data(_ url: URL) async throws -> Data {
        if let task = loading[url] { return try await task.value }
        let task = Task { [session] in
            var request = URLRequest(url: url)
            request.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw ServiceError.http(status) }
            return data
        }
        loading[url] = task
        defer { loading[url] = nil }
        return try await task.value
    }
}
