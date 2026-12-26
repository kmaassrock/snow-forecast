import MapKit
import UIKit

/// One zoom 7 or shallower picture. RainViewer has nothing deeper: it answers 200 with a "Zoom Level Not Supported" picture.
struct RadarTileKey: Hashable, Sendable {
    let z: Int, x: Int, y: Int
    func url(_ template: String) -> URL? {
        URL(string: template.replacingOccurrences(of: "{z}", with: "\(z)").replacingOccurrences(of: "{x}", with: "\(x)").replacingOccurrences(of: "{y}", with: "\(y)"))
    }
}

/// One radar picture over the whole map. Past zoom 7 it enlarges the right part of the zoom 7 tile.
final class RadarTileOverlay: MKTileOverlay {                    // maximumZ stays above 7, or MapKit stops drawing when zoomed in
    let frame: RadarFrame
    private let load: @Sendable (URL) async throws -> Data
    private let onNeed: @Sendable (RadarTileKey) -> Void

    init(frame: RadarFrame, onNeed: @escaping @Sendable (RadarTileKey) -> Void, load: @escaping @Sendable (URL) async throws -> Data) {
        self.frame = frame; self.onNeed = onNeed; self.load = load
        super.init(urlTemplate: nil)
        maximumZ = 19; canReplaceMapContent = false
    }

    override func loadTile(at p: MKTileOverlayPath) async throws -> Data {
        let s = RadarTiles.source(z: p.z, x: p.x, y: p.y), key = RadarTileKey(z: s.z, x: s.x, y: s.y)
        guard let url = key.url(frame.urlTemplate) else { throw URLError(.badURL) }
        onNeed(key)
        let data = try await load(url)
        guard s.z != p.z else { return data }
        guard let part = UIImage(data: data)?.cgImage?.cropping(to: s.crop) else { throw URLError(.cannotDecodeContentData) }
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: f).pngData { c in
            c.cgContext.interpolationQuality = .high
            UIImage(cgImage: part).draw(in: CGRect(x: 0, y: 0, width: 256, height: 256))
        }
    }
}

/// Keeps new pictures under RainViewer's 100 a minute, and off the network while the map is moving.
/// RadarTileLoader does the loading, sharing and caching.
actor RadarTileBudget {
    static let shared = RadarTileBudget()
    private static let perMinute = 90
    private var known: Set<URL> = []                             // loaded or loading, so asking again costs nothing
    private var sent: [Date] = []
    private var isMoving = false
    private var lastMove = 0

    /// `move` counts up at the caller, because two messages sent close together can arrive in either order.
    func setMoving(_ moving: Bool, move: Int) { if move > lastMove { lastMove = move; isMoving = moving } }

    func data(_ url: URL) async throws -> Data {
        if !known.contains(url) {
            var waits = 0
            while isMoving, waits < 50 { waits += 1; try await Task.sleep(for: .milliseconds(100)) }
            while !known.contains(url), isFull() { try await Task.sleep(for: .seconds(1)) }
            if known.insert(url).inserted { sent.append(.now) }
        }
        do { return try await RadarTileLoader.shared.data(url) } catch { known.remove(url); throw error }
    }
    private func isFull() -> Bool {
        let minuteAgo = Date.now.addingTimeInterval(-60)
        sent.removeAll { $0 < minuteAgo }
        return sent.count >= Self.perMinute
    }
}
