import Foundation
import Observation

/// The last 2 hours of radar as a loop. Its two loops run in SwiftUI tasks, so leaving the map or the app stops both.
@MainActor @Observable final class RadarPlayer {
    enum Phase { case off, loading, ready, failed }
    private(set) var phase: Phase = .off
    private(set) var frames: [RadarFrame] = []                   // oldest first
    private(set) var index = 0
    private(set) var isPlaying = true
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var asked: Set<URL> = []         // for the frames on show
    @ObservationIgnored private var tiles: Set<RadarTileKey> = []
    @ObservationIgnored private var pending = 0
    private static let refreshSeconds = 600.0

    var isNewest: Bool { index == frames.count - 1 }
    /// "7:20 AM · latest"
    var timeText: String { frames.indices.contains(index) ? Self.clock.string(from: frames[index].time) + (isNewest ? " · latest" : "") : "" }
    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f
    }()

    // MARK: Controls

    func togglePlaying() { isPlaying.toggle() }
    /// Moving the scrubber pauses the loop.
    func scrub(to i: Int) {
        isPlaying = false
        if frames.indices.contains(i), i != index { index = i }
    }
    func turnOff() {
        phase = .off; frames = []; index = 0; hasStarted = false
        asked = []; tiles = []
    }

    // MARK: Loops

    /// Loads the list of frames now and every 10 minutes, sooner after a failure.
    func keepFresh(from radar: any RadarRepository, reduceMotion: Bool) async {
        if !hasStarted { hasStarted = true; isPlaying = !reduceMotion }
        while !Task.isCancelled {
            if frames.isEmpty { phase = .loading }
            do {
                let fresh = try await radar.frames(now: .now)
                if Task.isCancelled { return }
                if fresh.isEmpty { fail() } else { show(fresh) }
            } catch {
                if Task.isCancelled { return }
                fail()
            }
            try? await Task.sleep(for: .seconds(phase == .failed ? 60 : Self.refreshSeconds))
        }
    }
    /// Half a second a frame, a longer hold on the newest. Starts once every frame's pictures are in, or after 10 seconds.
    func animate() async {
        guard frames.count > 1 else { return }
        var waited = 0.0
        while !Task.isCancelled, waited < 10, tiles.isEmpty || pending > 0 { waited += 0.25; try? await Task.sleep(for: .milliseconds(250)) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(isNewest ? 1500 : 500))
            if !Task.isCancelled, isPlaying, frames.count > 1 { index = (index + 1) % frames.count }
        }
    }

    private func show(_ fresh: [RadarFrame]) {
        phase = .ready
        guard fresh != frames else { return }
        let time = !isPlaying && !isNewest && frames.indices.contains(index) ? frames[index].time : nil
        frames = fresh
        index = time.flatMap { t in fresh.firstIndex { $0.time == t } } ?? fresh.count - 1
        asked = []; tiles = []                                   // MapKit asks again for what's on screen
    }
    /// Old pictures would pass for current ones, so a failed refresh takes them down once the newest is 40 minutes old.
    private func fail() {
        if let newest = frames.last, Date.now.timeIntervalSince(newest.time) < 2400 { return }
        frames = []; index = 0; phase = .failed
    }

    // MARK: Pictures

    /// MapKit asked for a tile of the frame on show. The other frames need the same one, so the loop doesn't flicker.
    func need(_ key: RadarTileKey) {
        guard phase == .ready else { return }
        tiles.insert(key)
        preload(key)
    }
    private func preload(_ key: RadarTileKey) {
        for url in frames.compactMap({ key.url($0.urlTemplate) }) where asked.insert(url).inserted {
            pending += 1
            Task {
                _ = try? await RadarTileBudget.shared.data(url)
                pending -= 1
            }
        }
    }
}
