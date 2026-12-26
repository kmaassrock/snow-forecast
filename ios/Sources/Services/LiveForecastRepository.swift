import Foundation

/// Mountain forecasts from Open-Meteo. Every forecast it hands out is built from the raw answers: correcting an already corrected one is wrong.
actor LiveForecastRepository: ForecastRepository {
    typealias Builder = @Sendable (_ r: Resort, _ e: Elevation, _ models: OpenMeteoHourly, _ ensemble: OpenMeteoHourly?, _ calibration: ResortCalibration?,
                                   _ leadBias: LeadBiasFeed?, _ missing: [ModelID], _ now: Date) -> Forecast
    struct Waits: Sendable { var partial: TimeInterval = 6, range: TimeInterval = 15 }

    private let client: OpenMeteoClient, feeds: any FeedRepository, cache: ForecastCache, waits: Waits
    private let now: @Sendable () -> Date, build: Builder
    private var past: [String: Remembered<OpenMeteoHourly>] = [:], runs: [String: Remembered<OpenMeteoHourly>] = [:]
    private var lightSlots = 4, lightQueue: [CheckedContinuation<Void, Never>] = []

    init(http: any HTTPClient, feeds: any FeedRepository, cache: ForecastCache = ForecastCache(), waits: Waits = Waits(), now: @escaping @Sendable () -> Date = { .now },
         build: @escaping Builder = { ForecastEngine.build(resort: $0, elevation: $1, deterministic: $2, ensemble: $3, calibration: $4, leadBias: $5, missing: $6, fetchedAt: $7, now: $7) }) {
        client = OpenMeteoClient(http: http); self.feeds = feeds; self.cache = cache; self.waits = waits; self.now = now; self.build = build
    }

    func saved(_ resort: Resort, _ elevation: Elevation) async -> Forecast? { await cache.load(resort, elevation, now: now()) }

    nonisolated func updates(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) -> AsyncThrowingStream<ForecastUpdate, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do { try await self.run(resort, elevation, policy) { continuation.yield($0) }; continuation.finish() } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private enum Arrival: Sendable { case group(Int, Result<OpenMeteoHourly, Error>), ensemble(OpenMeteoHourly?), partialDue, rangeOverdue }

    private nonisolated func run(_ r: Resort, _ e: Elevation, _ policy: RefreshPolicy, _ yield: @Sendable (ForecastUpdate) -> Void) async throws {
        let saved = await cache.load(r, e, now: now())
        if let saved { yield(.saved(saved)) }
        if policy == .cacheOnly { if saved == nil { throw ServiceError.offline }; return }
        // A favorites card's save has no likely range, so the mountain page still fetches its own.
        if policy == .ifStale, let saved, saved.hasEnsemble, ForecastCache.isFresh(saved.fetchedAt, now()) { return }
        let mayShowPartial = saved.map { now().timeIntervalSince($0.fetchedAt) >= 6 * 3600 } ?? true
        let groups = OpenMeteoClient.groups(for: r), client = client, waits = waits
        refreshCorrections()

        try await withThrowingTaskGroup(of: Arrival.self) { tasks in
            defer { tasks.cancelAll() }
            for (i, models) in groups.enumerated() {
                tasks.addTask { do { return .group(i, .success(try await client.forecast(r, e, models: models))) } catch { return .group(i, .failure(error)) } }
            }
            tasks.addTask { .ensemble(try? await client.ensemble(r, e)) }
            tasks.addTask { try await Task.sleep(for: .seconds(waits.partial)); return .partialDue }

            var parts: [Int: OpenMeteoHourly] = [:], firstError: Error?, answered = 0
            var ensemble: OpenMeteoHourly?, ensembleDone = false, partialDue = false
            func rebuilt() async -> Forecast {
                let merged = OpenMeteoHourly.merged(parts.sorted { $0.key < $1.key }.map(\.value))!
                let missing = groups.indices.filter { parts[$0] == nil }.flatMap { groups[$0] }.filter { !$0.isReference }
                return await make(r, e, merged, ensemble, missing)
            }
            func finish(_ f: Forecast) async {
                await cache.save(f, r, now: now())
                yield(ensemble == nil ? .rangeUnavailable : .range(f))
            }
            for try await arrival in tasks {
                try Task.checkCancellation()
                switch arrival {
                case .group(let i, let result):
                    answered += 1
                    switch result { case .success(let hourly): parts[i] = hourly; case .failure(let error): firstError = firstError ?? error }
                    if answered == groups.count {
                        guard !parts.isEmpty else { throw firstError ?? ServiceError.offline }
                        let f = await rebuilt()
                        try Task.checkCancellation()
                        yield(.models(f, rangePending: !ensembleDone))
                        if ensembleDone { return await finish(f) }
                        await cache.save(f, r, now: now())
                        tasks.addTask { try await Task.sleep(for: .seconds(waits.range)); return .rangeOverdue }
                        continue
                    }
                case .ensemble(let hourly):
                    ensemble = hourly; ensembleDone = true
                    if answered == groups.count { return hourly == nil ? yield(.rangeUnavailable) : await finish(rebuilt()) }
                case .partialDue: partialDue = true
                case .rangeOverdue: return yield(.rangeUnavailable)
                }
                if partialDue, mayShowPartial, !parts.isEmpty, answered < groups.count { yield(.partial(await rebuilt())) }
            }
        }
    }

    /// Favorites and Compare: one request, no likely range. A few at a time, because Open-Meteo refuses too many at once.
    func light(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) async throws -> Forecast {
        let saved = await cache.load(resort, elevation, now: now())
        if let saved, policy == .cacheOnly || (policy == .ifStale && ForecastCache.isFresh(saved.fetchedAt, now())) { return saved }
        if policy == .cacheOnly { throw ServiceError.offline }
        await takeSlot()
        defer { giveSlot() }
        try Task.checkCancellation()
        refreshCorrections()
        let hourly = try await client.forecast(resort, elevation, models: OpenMeteoClient.groups(for: resort).flatMap { $0 })
        let f = await make(resort, elevation, hourly, nil, [])
        await cache.save(f, resort, now: now())
        return f
    }
    private func takeSlot() async { if lightSlots > 0 { lightSlots -= 1 } else { await withCheckedContinuation { lightQueue.append($0) } } }
    private func giveSlot() { if lightQueue.isEmpty { lightSlots += 1 } else { lightQueue.removeFirst().resume() } }

    /// Kept for the hour, per mountain and elevation.
    func pastWeather(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly {
        let key = "\(resort.id):\(elevation)"
        if let hit = past[key], hit.fresh(now(), 3600) { return hit.value }
        let got = try await client.pastWeather(resort, elevation)
        past[key] = Remembered(value: got, at: now())
        return got
    }
    func previousRuns(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly {
        let key = "\(resort.id):\(elevation)"
        if let hit = runs[key], hit.fresh(now(), 3600) { return hit.value }
        let got = try await client.previousRuns(resort, elevation)
        runs[key] = Remembered(value: got, at: now())
        return got
    }

    // MARK: Building

    /// Calibration and lead bias ship in the app, so a forecast never waits for them. A newer copy that lands in time is used by the next rebuild.
    /// Not tied to the caller, so leaving the page doesn't throw the download away.
    private nonisolated func refreshCorrections() {
        Task { [feeds] in
            async let a = feeds.load(.calibration, policy: .ifStale)
            async let b = feeds.load(.leadBias, policy: .ifStale)
            _ = await (a, b)
        }
    }
    private nonisolated func make(_ r: Resort, _ e: Elevation, _ models: OpenMeteoHourly, _ ensemble: OpenMeteoHourly?, _ missing: [ModelID]) async -> Forecast {
        let calibration = await feeds.current(.calibration)?.value.resorts[r.id], bias = await feeds.current(.leadBias)?.value
        return build(r, e, models, ensemble, calibration, bias, missing, now())
    }
}
