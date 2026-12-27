import Foundation
import Observation

/// The light forecasts (one request, no likely range) behind Favorites, shared lists and Compare. The screen owns one, so a card
/// that scrolls away keeps its forecast.
@MainActor @Observable final class FavoritesForecastStore {
    private struct Key: Hashable { let id: String, elevation: Elevation }
    private var forecasts: [Key: Forecast] = [:]
    private var failedAt: [Key: Date] = [:]
    private(set) var now = Date.now                              // moves every minute, for ages and "already fell"

    /// Nil until something is loaded, and when the saved copy no longer reaches today at the mountain.
    func context(_ r: Resort, _ e: Elevation) -> MountainContext? {
        guard var f = forecasts[Key(id: r.id, elevation: e)] else { return nil }
        let today = Self.today(r, now)
        guard f.days.contains(where: { $0.date == today }) else { return nil }
        f.todayStr = today
        return MountainContext(resort: r, forecast: f, now: now)
    }
    func hasFailed(_ r: Resort, _ e: Elevation) -> Bool { failedAt[Key(id: r.id, elevation: e)] != nil }

    /// Runs while the screen shows: each forecast refreshes by itself once it is 30 minutes old, and 5 minutes after a failure.
    func keepFresh(_ resorts: [Resort], _ e: Elevation, from repository: any ForecastRepository) async {
        var retryAfter: TimeInterval = 0
        while !Task.isCancelled {
            now = .now
            await load(resorts, e, from: repository, retryAfter: retryAfter)
            retryAfter = 300
            try? await Task.sleep(for: .seconds(60))
        }
    }
    func refresh(_ resorts: [Resort], _ e: Elevation, from repository: any ForecastRepository) async {
        await load(resorts, e, from: repository, policy: .force)
        now = .now
    }

    private func load(_ resorts: [Resort], _ e: Elevation, from repository: any ForecastRepository, policy: RefreshPolicy = .ifStale, retryAfter: TimeInterval = 0) async {
        await withTaskGroup(of: Void.self) { group in
            for r in resorts where policy == .force || isDue(r, e, retryAfter) {
                group.addTask { await self.load(r, e, from: repository, policy: policy) }
            }
        }
    }
    private func isDue(_ r: Resort, _ e: Elevation, _ retryAfter: TimeInterval) -> Bool {
        let key = Key(id: r.id, elevation: e)
        if let failed = failedAt[key], now.timeIntervalSince(failed) < retryAfter { return false }
        guard let f = forecasts[key] else { return true }
        return f.todayStr != Self.today(r, now) || !ForecastCache.isFresh(f.fetchedAt, now)
    }
    /// The saved copy first, then the network. A failure leaves the saved copy up.
    private func load(_ r: Resort, _ e: Elevation, from repository: any ForecastRepository, policy: RefreshPolicy) async {
        let key = Key(id: r.id, elevation: e)
        if forecasts[key] == nil, let saved = await repository.saved(r, e), forecasts[key] == nil { forecasts[key] = saved }
        do {
            let fresh = try await repository.light(r, e, policy: policy)
            forecasts[key] = fresh
            failedAt[key] = nil
        } catch { if !Task.isCancelled { failedAt[key] = .now } }
    }
    private static func today(_ r: Resort, _ now: Date) -> DayKey { String(WebMath.nowLocalHour(r.tz, now: now).prefix(10)) }
}
