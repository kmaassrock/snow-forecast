import Foundation

/// The JSON files the website publishes. Shows the best copy on the phone, then checks for a newer one.
actor HostedFeedsClient: FeedRepository {
    private struct Stamp: Decodable { let generated: String?, updated: String?; var text: String { generated ?? updated ?? "" } }
    private struct Copy: Sendable { let value: any Sendable, stamp: String, fetchedAt: Date }
    private let session: URLSession, now: @Sendable () -> Date
    private var decoded: [String: Copy] = [:]                 // the saved copy, decoded once per download
    private var bundled: [String: (value: any Sendable, stamp: String)] = [:]
    private var unsaved: [String: DataStore.Envelope] = [:]   // roads: memory only
    private var checks: [String: Task<Bool, Never>] = [:]     // true when the network answered

    /// The session never caches: iOS would otherwise write road status to disk.
    init(session: URLSession = URLSessionHTTPClient.memoryOnly, now: @escaping @Sendable () -> Date = { .now }) { self.session = session; self.now = now }

    func current<V>(_ feed: Feed<V>) async -> Loaded<V>? { best(feed, envelope(feed), .disk) }

    func load<V>(_ feed: Feed<V>, policy: RefreshPolicy) async -> Loaded<V>? {
        let have = envelope(feed)
        if policy == .cacheOnly { return best(feed, have, .disk) }
        if policy == .ifStale, let have, (0..<feed.maxAge).contains(now().timeIntervalSince(have.checkedAt)), let loaded = best(feed, have, .disk) { return loaded }
        let check: Task<Bool, Never>
        if let running = checks[feed.path] { check = running } else {
            check = Task { await self.refresh(feed) }
            checks[feed.path] = check
        }
        let answered = await check.value
        if checks[feed.path] == check { checks[feed.path] = nil }
        return best(feed, envelope(feed), answered ? .network : .disk)
    }

    /// A new body must decode before it replaces the saved copy, so a broken upload can't wipe good data.
    private func refresh<V>(_ feed: Feed<V>) async -> Bool {
        if feed.saved, var old = DataStore.saved(feed.path), old.etag != nil, decode(feed, old) == nil {
            old.etag = nil; DataStore.save(old, feed.path)    // this version can't read it, so a 304 would leave it stuck
        }
        guard let new = try? await DataStore.revalidate(feed.path, session: session) else { return false }
        if feed.saved, let old = DataStore.saved(feed.path), old.fetchedAt == new.fetchedAt { return true }   // 304
        guard let copy = decode(feed, new) else { return false }
        decoded[feed.path] = copy
        if feed.saved { DataStore.save(new, feed.path) } else { unsaved[feed.path] = new }
        return true
    }

    private func envelope<V>(_ feed: Feed<V>) -> DataStore.Envelope? { feed.saved ? DataStore.saved(feed.path) : unsaved[feed.path] }
    private func decode<V>(_ feed: Feed<V>, _ e: DataStore.Envelope) -> Copy? {
        guard let value = try? LenientJSON.decode(V.self, from: e.body) else { return nil }
        return Copy(value: value, stamp: (try? JSONDecoder().decode(Stamp.self, from: e.body))?.text ?? "", fetchedAt: e.fetchedAt)
    }

    /// The newer of the saved and the bundled copy by `generated` or `updated`: an app update can carry fresher data than an old save.
    private func best<V>(_ feed: Feed<V>, _ saved: DataStore.Envelope?, _ origin: Loaded<V>.Origin) -> Loaded<V>? {
        var copy: Copy?
        if let saved {
            if let known = decoded[feed.path], known.fetchedAt == saved.fetchedAt { copy = known } else { copy = decode(feed, saved); decoded[feed.path] = copy }
        }
        if feed.bundled, bundled[feed.path] == nil, let url = BundledDataLoader.url((feed.path as NSString).lastPathComponent.replacingOccurrences(of: ".json", with: "")),
           let data = try? Data(contentsOf: url), let value = try? LenientJSON.decode(V.self, from: data) {
            bundled[feed.path] = (value, (try? JSONDecoder().decode(Stamp.self, from: data))?.text ?? "")
        }
        if let seed = bundled[feed.path], seed.stamp > (copy?.stamp ?? ""), let value = seed.value as? V { return Loaded(value: value, fetchedAt: nil, origin: .bundle) }
        return copy.flatMap { c in (c.value as? V).map { Loaded(value: $0, fetchedAt: c.fetchedAt, origin: origin) } }
    }
}
