import Foundation

enum RadarTiles {                                                // finished; RadarTileOverlay in Features/Upcoming/Map uses it
    static let deepestZoom = 7
    /// The zoom 7 parent of a deeper tile, and which part of its 256 px image to enlarge.
    static func source(z: Int, x: Int, y: Int) -> (z: Int, x: Int, y: Int, crop: CGRect) {
        let d = max(0, z - deepestZoom), side = 256.0 / Double(1 << d), mask = (1 << d) - 1
        return (z - d, x >> d, y >> d, CGRect(x: Double(x & mask) * side, y: Double(y & mask) * side, width: side, height: side))
    }
    /// Every third frame, always ending on the newest: 13 give 5.
    static func pick<T>(_ frames: [T]) -> [T] { frames.enumerated().filter { ($0.offset - (frames.count - 1)) % 3 == 0 }.map(\.element) }
}
