import Foundation

/// App Group storage plus one conditional GET. The widget uses this directly; the app goes through HostedFeedsClient.
/// The container is nil in builds signed without the entitlement, so group storage falls back to the target's own sandbox.
enum DataStore {
    struct Envelope: Codable, Sendable { var fetchedAt: Date, checkedAt: Date, etag: String?, body: Data }   // dates kept here, so no file-timestamp API
    /// Only what the background check and widget need (alertRules, alertsSent). Everything else is UserDefaults.standard.
    nonisolated(unsafe) static let group: UserDefaults = groupContainer == nil ? .standard : UserDefaults(suiteName: AppConfig.appGroup) ?? .standard
    static let groupContainer: URL? = AppConfig.appGroup.isEmpty ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConfig.appGroup)
    /// upcoming.json is shared with the widget; every other feed stays in the app's Caches/SnowForecast/feeds.
    static func folder(for path: String) -> URL {
        path == "data/upcoming.json" ? (groupContainer ?? .cachesDirectory) : .cachesDirectory.appending(path: "SnowForecast/feeds", directoryHint: .isDirectory)
    }
    /// "data/upcoming.json" → …/data_upcoming.plist. The old app's data_upcoming.json is left alone; that data is fetched again.
    private static func file(_ path: String) -> URL {
        folder(for: path).appending(path: (path as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: "_") + ".plist", directoryHint: .notDirectory)
    }
    static func saved(_ path: String) -> Envelope? {                                     // "data/upcoming.json"
        (try? Data(contentsOf: file(path))).flatMap { try? PropertyListDecoder().decode(Envelope.self, from: $0) }
    }
    static func save(_ envelope: Envelope, _ path: String) {                            // .atomic, binary property list
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        guard let data = try? encoder.encode(envelope) else { return }
        try? FileManager.default.createDirectory(at: folder(for: path), withIntermediateDirectories: true)
        try? data.write(to: file(path), options: .atomic)
    }
    /// 304: the saved copy with a new checkedAt (already stored). 200: the new body, NOT saved yet; the caller decodes it first, then calls save. Anything else throws.
    static func revalidate(_ path: String, session: URLSession = .shared) async throws -> Envelope {
        var request = URLRequest(url: AppConfig.siteURL.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        let old = saved(path)
        if let etag = old?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let now = Date.now
        if http.statusCode == 304, var same = old { same.checkedAt = now; save(same, path); return same }
        guard http.statusCode == 200, !body.isEmpty else { throw URLError(.badServerResponse) }
        return Envelope(fetchedAt: now, checkedAt: now, etag: http.value(forHTTPHeaderField: "Etag"), body: body)
    }
}

/// Decodes a hosted file one entry at a time when the whole file doesn't decode, so one bad mountain can't lose the other 134.
enum LenientJSON {
    static func decode<V: Decodable>(_ type: V.Type, from data: Data) throws -> V {
        let decoder = JSONDecoder()
        do { return try decoder.decode(type, from: data) } catch {
            guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw error }
            let groups = root.filter { $0.value is [String: Any] }.map(\.key)
            func fits(_ object: [String: Any]) -> Bool {
                (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? decoder.decode(type, from: $0) } != nil
            }
            var bare = root
            for g in groups { bare[g] = [String: Any]() }
            guard fits(bare) else { throw error }                                        // the file itself is wrong, not one of its entries
            for g in groups {
                guard let entries = root[g] as? [String: Any] else { continue }
                var kept: [String: Any] = [:]
                for (key, value) in entries {
                    var one = bare
                    one[g] = [key: value]
                    if fits(one) { kept[key] = value; continue }
                    guard let list = value as? [Any] else { continue }                   // roads: drop the bad road, keep the mountain's others
                    let good = list.filter { one[g] = [key: [$0]]; return fits(one) }
                    if !good.isEmpty { kept[key] = good }
                }
                if kept.isEmpty, !entries.isEmpty { throw error }
                root[g] = kept
            }
            return try decoder.decode(type, from: JSONSerialization.data(withJSONObject: root))
        }
    }
}

/// "2026-12-23T19:51:29.412Z", the same without fractions, or with an offset such as NWS's "-07:00".
enum ISOTime {
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
}
