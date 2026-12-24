import CoreLocation
import CoreMotion
import UIKit

/// Records a day on the mountain: GPS and air pressure about once a second, with the phone
/// locked in a pocket. Lives as long as the app does; a view that owned it would end the
/// recording when it went away.
@MainActor
final class TrackRecorder: NSObject, ObservableObject {
    static let shared = TrackRecorder()

    @Published private(set) var recording = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var lastFix: CLLocation?
    @Published private(set) var problem: String?
    /// Finished recordings, newest first.
    @Published private(set) var saved: [URL] = []

    /// A forgotten recording ends itself, so it can't empty the battery overnight.
    static let longest: TimeInterval = 14 * 3600
    /// An unfinished recording is only picked up again this soon after its last line.
    static let resumeWithin: TimeInterval = 3 * 3600
    private static let batteryEvery: TimeInterval = 600

    private let manager = CLLocationManager()
    private var altimeter: CMAltimeter?
    private var keepAlive: CLBackgroundActivitySession?
    private var writer: TrackWriter?
    private var observers: [NSObjectProtocol] = []
    private var lastBattery = Date.distantPast
    private var waitingForPermission = false

    /// The unfinished recording's file name, so it can be picked up after iOS closes the app.
    private var unfinished: String? {
        get { UserDefaults.standard.string(forKey: "unfinishedTrack") }
        set { UserDefaults.standard.set(newValue, forKey: "unfinishedTrack") }
    }

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("tracks", isDirectory: true)

    private override init() {
        super.init()
        manager.delegate = self
        refresh()
    }

    // MARK: Start and stop

    func start() {
        guard !recording else { return }
        problem = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            let name = "ski-\(Self.stamp(.now)).jsonl"
            begin(name, first: TrackEvent(.start, text: Self.aboutPhone))
        default:
            problem = "Location is off for this app. Turn it on in Settings to record."
        }
    }

    func stop(_ why: String = "stopped") {
        guard recording else { return }
        add(TrackEvent(.battery))
        add(TrackEvent(.stop, text: why))
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        altimeter?.stopRelativeAltitudeUpdates()
        altimeter = nil
        keepAlive?.invalidate()
        keepAlive = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        do { try writer?.close() } catch { problem = "The end of this recording couldn't be saved: \(error.localizedDescription)" }
        writer = nil
        unfinished = nil
        recording = false
        startedAt = nil
        lastFix = nil
        UIDevice.current.isBatteryMonitoringEnabled = false
        refresh()
    }

    /// Call when the app launches. Carries on with a recording that was cut off.
    func resumeIfNeeded() {
        guard !recording, let name = unfinished else { return }
        let url = Self.folder.appendingPathComponent(name)
        let last = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard let last, Date.now.timeIntervalSince(last) < Self.resumeWithin else {
            // Too old to carry on. What was recorded is kept as a finished day.
            unfinished = nil
            refresh()
            return
        }
        begin(name, first: TrackEvent(.note, text: TrackNote.reopened))
    }

    private func begin(_ name: String, first: TrackEvent) {
        let url = Self.folder.appendingPathComponent(name)
        do {
            writer = try TrackWriter(url: url)
            // Where you've been stays on this phone, so it's left out of iCloud backups.
            var folder = Self.folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        } catch {
            writer = nil
            problem = "Couldn't start a recording: \(error.localizedDescription)"
            return
        }
        unfinished = name
        recording = true
        startedAt = Self.date(from: name) ?? .now
        lastBattery = .distantPast
        UIDevice.current.isBatteryMonitoringEnabled = true
        add(first)
        logBattery()
        watchPhone()

        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        // Left on, iOS pauses at lunch and doesn't start again until the app is opened.
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        keepAlive = CLBackgroundActivitySession()
        manager.startUpdatingLocation()
        checkPrecise()
        startAltimeter()
        refresh()
    }

    // MARK: Sensors

    private func startAltimeter() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            add(TrackEvent(.note, text: "no pressure sensor"))
            return
        }
        let sensor = CMAltimeter()
        altimeter = sensor
        sensor.startRelativeAltitudeUpdates(to: .main) { data, error in
            let rel = data?.relativeAltitude.doubleValue, kpa = data?.pressure.doubleValue
            let failure = error?.localizedDescription
            MainActor.assumeIsolated { TrackRecorder.shared.pressure(rel: rel, kpa: kpa, failure: failure) }
        }
    }

    private func pressure(rel: Double?, kpa: Double?, failure: String?) {
        guard recording else { return }
        if let failure {
            add(TrackEvent(.note, text: "pressure sensor stopped: \(failure)"))
            altimeter?.stopRelativeAltitudeUpdates()
            altimeter = nil
            return
        }
        var e = TrackEvent(.baro)
        e.rel = rel.flatMap { TrackEvent.round($0, 2) }
        e.kpa = kpa.flatMap { TrackEvent.round($0, 4) }
        add(e)
    }

    private func add(_ fix: CLLocation) {
        var e = TrackEvent(.gps, at: fix.timestamp)
        e.lat = TrackEvent.round(fix.coordinate.latitude, 6)
        e.lon = TrackEvent.round(fix.coordinate.longitude, 6)
        e.ha = TrackEvent.round(fix.horizontalAccuracy, 1)
        // A negative accuracy means iOS has no value.
        if fix.verticalAccuracy > 0 {
            e.alt = TrackEvent.round(fix.altitude, 1)
            e.va = TrackEvent.round(fix.verticalAccuracy, 1)
        }
        if fix.speed >= 0, fix.speedAccuracy >= 0 {
            e.s = TrackEvent.round(fix.speed, 2)
            e.sa = TrackEvent.round(fix.speedAccuracy, 2)
        }
        if fix.course >= 0 { e.c = TrackEvent.round(fix.course, 0) }
        add(e)
    }

    private func logBattery() {
        lastBattery = .now
        add(TrackEvent(.battery))
    }

    private func add(_ event: TrackEvent) {
        var event = event
        if event.k == .battery {
            let level = Double(UIDevice.current.batteryLevel) // -1 when unknown, as in the simulator
            event.level = level >= 0 ? TrackEvent.round(level, 2) : nil
            event.low = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        do {
            try writer?.add(event)
        } catch {
            problem = "This recording isn't being saved: \(error.localizedDescription)"
        }
    }

    // MARK: What can explain a gap

    private func watchPhone() {
        let notes: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "background"),
            (UIApplication.willEnterForegroundNotification, "foreground"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "locked"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "unlocked"),
            (UIApplication.didReceiveMemoryWarningNotification, "low memory"),
            (UIApplication.willTerminateNotification, "closing"),
            (.NSProcessInfoPowerStateDidChange, "low power mode changed"),
        ]
        observers = notes.map { name, text in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TrackRecorder.shared.note(text) }
            }
        }
    }

    private func note(_ text: String) {
        guard recording else { return }
        add(TrackEvent(.note, text: text))
        try? writer?.save()
    }

    /// With Precise Location off, iOS only gives a rough area, which is no use for runs.
    private func checkPrecise() {
        guard manager.accuracyAuthorization == .reducedAccuracy else { return }
        note("precise location off")
        problem = "Precise Location is off, so runs can't be recorded properly. Turn it on in Settings."
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Track")
    }

    // MARK: Saved recordings

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        refresh()
    }

    private func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        saved = files.filter { $0.pathExtension == "jsonl" && $0.lastPathComponent != unfinished }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static let stampFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()

    private static func stamp(_ date: Date) -> String { stampFormat.string(from: date) }

    static func date(from name: String) -> Date? {
        stampFormat.date(from: name.replacingOccurrences(of: "ski-", with: "").replacingOccurrences(of: ".jsonl", with: ""))
    }

    private static var aboutPhone: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "iOS \(UIDevice.current.systemVersion), app build \(version)"
    }
}

// Core Location calls these on the thread the manager was made on, which is the main one.
extension TrackRecorder: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard recording, let startedAt else { return }
            // The first reading is often an old one from before Start.
            for fix in locations where fix.timestamp >= startedAt && fix.horizontalAccuracy >= 0 {
                add(fix)
                lastFix = fix
            }
            if Date.now.timeIntervalSince(lastBattery) >= Self.batteryEvery { logBattery() }
            if Date.now.timeIntervalSince(startedAt) >= Self.longest { stop("ran \(Int(Self.longest / 3600)) hours") }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let text = "location error: \(error.localizedDescription)"
        MainActor.assumeIsolated { note(text) }
    }

    nonisolated func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { note("location paused") }
    }

    nonisolated func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { note("location resumed") }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            let status = self.manager.authorizationStatus
            let allowed = status == .authorizedWhenInUse || status == .authorizedAlways
            if waitingForPermission, status != .notDetermined {
                waitingForPermission = false
                start()
            } else if recording {
                note(allowed ? "location allowed" : "location turned off")
                if !allowed { problem = "Location was turned off, so this recording has stopped getting readings." }
                else if self.manager.accuracyAuthorization == .fullAccuracy { problem = nil }
            }
        }
    }
}
