import SwiftUI

/// The glacial header (02 §2.4): gradient, two ridgelines, a snowcap, a snowfield in the canvas color, and the elevation marker.
/// Dark in both appearances, so text on it is always `heroInk`. Decorative: hidden from VoiceOver.
struct MountainHeroBackground: View {
    var elevation: Elevation? = .mid                             // nil leaves the marker out, for the share picture
    var seed = 0
    var ridgeHeight: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            SnowTheme.heroGradient
            ZStack {
                ForEach([RidgeLayer.far, .cap, .mid], id: \.self) { RidgeShape(seed: seed, layer: $0).fill($0.color) }
                if let elevation {
                    RidgeMarker(x: Self.markerX(elevation)).animation(reduceMotion ? nil : .snappy(duration: 0.35), value: elevation)
                }
                RidgeShape(seed: seed, layer: .near).fill(RidgeLayer.near.color)
            }
            .frame(height: ridgeHeight)
        }
        .accessibilityHidden(true)
    }
    static func markerX(_ e: Elevation) -> CGFloat { switch e { case .base: 0.24; case .mid: 0.60; case .summit: 0.74 } }
}

/// Animates along x and looks y up at every step, so the dot walks the ridge instead of cutting across it.
private struct RidgeMarker: View, Animatable {
    var x: CGFloat
    var animatableData: CGFloat { get { x } set { x = newValue } }
    var body: some View {
        GeometryReader { geo in
            Circle().fill(.white).frame(width: 7, height: 7)
                .padding(2).background(SnowTheme.C.heroMid, in: Circle())
                .position(x: x * geo.size.width, y: RidgeShape.midY(at: x) * geo.size.height)
        }
    }
}
