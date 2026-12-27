import SwiftUI

/// A collapsed card. Its content isn't built until opened, and `onFirstExpand` runs once, so nothing loads for a card nobody opens.
struct DisclosureCard<Content: View>: View {
    let title: String
    var hint: String?
    var onFirstExpand: (() -> Void)?
    @ViewBuilder var content: () -> Content
    @State private var isExpanded = false
    @State private var hasExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if !hasExpanded { hasExpanded = true; onFirstExpand?() }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: SnowTheme.Space.s) {
                    CardHeader(title: title, hint: hint)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(SnowTheme.Space.l).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, hint].compactMap { $0?.spoken }.joined(separator: ". "))
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityAddTraits([.isButton, .isHeader])
            if isExpanded {
                content().frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], SnowTheme.Space.l)
                    .transition(.opacity)
            }
        }
        .clipped()
        .cardSurface()
    }
}
