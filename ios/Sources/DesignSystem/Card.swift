import SwiftUI

/// Every card: title left, one control right, hint under the title. An empty title leaves the header out. Never nest cards.
struct Card<Content: View>: View {
    let title: String
    var hint: String?
    var accessory: AnyView? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            if !title.isEmpty || hint != nil || accessory != nil { CardHeader(title: title, hint: hint, accessory: accessory) }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.l)
        .cardSurface()
    }
}
extension Card {
    init(title: String, hint: String? = nil, @ViewBuilder accessory: () -> some View, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, hint: hint, accessory: AnyView(accessory()), content: content)
    }
}

struct CardHeader: View {
    let title: String
    var hint: String?
    var accessory: AnyView?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                if !title.isEmpty { Text(title).font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader) }
                if let hint { Text(hint).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).accessibilityLabel(hint.spoken) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: 0) }
            accessory
        }
    }
}

/// Light: hairline and a soft shadow. Dark: one-pixel hairline, no shadow. Increase Contrast darkens the line.
private struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous), dark = scheme == .dark
        content
            .background {
                shape.fill(SnowTheme.C.surface)
                    .shadow(color: dark ? .clear : Color(hex: 0x0A1A2F, opacity: 0.05), radius: 8, y: 2)
            }
            .overlay { shape.strokeBorder(contrast == .increased ? SnowTheme.C.ink3 : SnowTheme.C.hairline, lineWidth: dark ? 1 / max(1, displayScale) : 0.5).allowsHitTesting(false) }
    }
}
extension View {
    func cardSurface() -> some View { modifier(CardSurface()) }
}
