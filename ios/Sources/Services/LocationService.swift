import CoreLocation
import Foundation
import Observation

/// The phone's location, only when a screen asks for it. Callers round it before it leaves the phone.
@MainActor @Observable final class LocationService: NSObject, LocationProviding {
    private(set) var status: CLAuthorizationStatus = .notDetermined
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var waiting: [CheckedContinuation<CLLocation, Error>] = []
    @ObservationIgnored private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        status = manager.authorizationStatus
    }
    func requestAuthorization() { if status == .notDetermined { manager.requestWhenInUseAuthorization() } }

    /// Asks for permission first if nobody has. Throws CLError(.denied) without it, and .timeout when there's no fix 15 s after permission.
    func current() async throws -> CLLocation {
        if status == .denied || status == .restricted { throw CLError(.denied) }
        if let last = manager.location, status != .notDetermined, last.horizontalAccuracy >= 0, (0..<600).contains(-last.timestamp.timeIntervalSinceNow) { return last }
        return try await withCheckedThrowingContinuation { c in
            waiting.append(c)
            if status == .notDetermined { requestAuthorization() } else if waiting.count == 1 { locate() }
        }
    }
    private func locate() {
        manager.requestLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.finish(.failure(ServiceError.timeout)) }
        }
    }
    private func finish(_ result: Result<CLLocation, Error>) {
        timeout?.cancel(); timeout = nil
        let all = waiting
        waiting = []
        for c in all { c.resume(with: result) }
    }
    private func changed(to new: CLAuthorizationStatus) {
        status = new
        guard !waiting.isEmpty, new != .notDetermined else { return }
        if new == .denied || new == .restricted { finish(.failure(CLError(.denied))) } else { locate() }
    }
}

extension LocationService: CLLocationManagerDelegate {           // Core Location calls back on the thread that made the manager: main
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let new = manager.authorizationStatus
        MainActor.assumeIsolated { changed(to: new) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        MainActor.assumeIsolated { finish(.success(last)) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        MainActor.assumeIsolated { finish(.failure(denied ? CLError(.denied) : ServiceError.offline)) }
    }
}
