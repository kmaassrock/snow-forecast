import SwiftUI

/// Presents its own sheet, so it works inside sheets, where AppRouter can't.
struct SafariLink<Label: View>: View {
    let url: URL
    @ViewBuilder var label: () -> Label
    @State private var isOpen = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { if url.isWeb { isOpen = true } else { openURL(url) } } label: { label() }
            .buttonStyle(.borderless)                            // only the label is tappable, even in a List row
            .sheet(isPresented: $isOpen) { SafariSheet(url: url) }
            .accessibilityRemoveTraits(.isButton).accessibilityAddTraits(.isLink)
    }
}
