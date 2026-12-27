import SwiftUI

extension Elevation {
    var forecastTitle: String { switch self { case .base: "Base"; case .mid: "Mid"; case .summit: "Summit" } }
}

/// Base, Mid or Summit with its feet, on the hero's glass. Changing it reloads the forecast.
struct ForecastElevationControl: View {
    let elevations: Elevations
    let selected: Elevation
    let select: (Elevation) -> Void
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        HStack(spacing: 0) { ForEach(Elevation.allCases, id: \.self) { part($0) } }
            .padding(3)
            .frame(minHeight: 48)
            .background(solid ? SnowTheme.C.heroMid : Color(hex: 0x050A14, opacity: 0.34), in: Capsule())
            .overlay { Capsule().strokeBorder(SnowTheme.C.heroGlassLine, lineWidth: 1).allowsHitTesting(false) }
            .sensoryFeedback(.selection, trigger: selected)
            .accessibilityElement(children: .contain).accessibilityLabel("Elevation")
    }

    private func part(_ e: Elevation) -> some View {
        let isOn = e == selected, feet = Format.feet(meters: elevations[e])
        return Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { select(e) } } label: {
            VStack(spacing: 0) {
                Text(e.forecastTitle).font(.subheadline.weight(.semibold))
                Text(feet).font(.caption.weight(.medium)).monospacedDigit().opacity(isOn ? 0.8 : 0.9)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(isOn ? Color(hex: 0x0B2140) : SnowTheme.C.heroInk)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background { if isOn { Capsule().fill(.white).matchedGeometryEffect(id: "pill", in: pill) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(e.forecastTitle), \(feet.spoken)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
