import Foundation
import Observation

/// The open mountain. The only owner of its forecast; tabs read it and never fetch forecasts themselves.
@MainActor @Observable final class MountainStore {
    enum Phase: Equatable { case loading, partial, ready, failed(ServiceError) }   // failed with a forecast = still showing the saved copy
    private(set) var resort: Resort
    private(set) var forecast: Forecast?
    private(set) var phase: Phase = .loading
    private(set) var isRefreshing = false
    private(set) var isOffline = false
    private(set) var rangePending = false
    private(set) var elevation: Elevation            // restored at launch, back to .mid whenever the mountain changes
    @ObservationIgnored private let forecasts: any ForecastRepository
    @ObservationIgnored private var task: Task<Void, Never>?
    init(resort: Resort, elevation: Elevation, forecasts: any ForecastRepository) { self.resort = resort; self.elevation = elevation; self.forecasts = forecasts }
    private var hour: HourKey = ""                   // read by `context`, so views redraw when the hour turns at the mountain
    func context(now: Date = .now) -> MountainContext? { _ = hour; return forecast.map { MountainContext(resort: resort, forecast: $0, now: now) } }
    func show(_ r: Resort) { guard r.id != resort.id else { return }; resort = r; elevation = .mid; forecast = nil; isOffline = false; rangePending = false; phase = .loading; refresh(.ifStale) }
    func select(_ e: Elevation) { guard e != elevation else { return }; elevation = e; forecast = nil; isOffline = false; rangePending = false; phase = .loading; refresh(.ifStale) }
    /// Every few minutes while the app is open, and on return to it: moves "already fell" along with the clock,
    /// fetches after 30 minutes, tries again after a failure, and starts over when the mountain reaches a new day.
    func tick(now: Date = .now) {
        let key = WebMath.nowLocalHour(resort.tz, now: now)
        if key != hour { hour = key }
        guard !isRefreshing else { return }
        guard let forecast, phase == .ready else { return refresh(.ifStale) }
        if forecast.todayStr != key.prefix(10) { refresh(.force) } else if now.timeIntervalSince(forecast.fetchedAt) >= 1800 { refresh(.ifStale) }
    }
    func refresh(_ policy: RefreshPolicy) {
        task?.cancel(); isRefreshing = true
        let r = resort, e = elevation, stream = forecasts.updates(r, e, policy: policy)
        task = Task { [weak self] in
            do { for try await u in stream where !Task.isCancelled { self?.apply(u) } } catch { if !Task.isCancelled { self?.fail(error) } }
            if !Task.isCancelled { self?.isRefreshing = false }
        }
    }
    private func fail(_ e: Error) { let s = e as? ServiceError ?? .badData; isOffline = s == .offline; rangePending = false; phase = .failed(s) }
    private func apply(_ u: ForecastUpdate) { switch u {
        case .saved(let f): forecast = f; isOffline = false; phase = .ready
        case .partial(let f): forecast = f; isOffline = false; phase = .partial
        case .models(let f, let pending): forecast = f; rangePending = pending; isOffline = false; phase = .ready
        case .range(let f): forecast = f; rangePending = false
        case .rangeUnavailable: rangePending = false } }
}
