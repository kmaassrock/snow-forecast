import SwiftUI

/// Powder quality: one flake is okay, two good, three excellent. Neutral ink; the count carries it.
struct Flakes: View {
    let count: Int
    var body: some View {
        if count > 0 {
            HStack(spacing: 1) { ForEach(0..<min(3, count), id: \.self) { _ in Image(systemName: "snowflake") } }
                .font(.caption.weight(.semibold)).imageScale(.small)
                .foregroundStyle(SnowTheme.C.ink)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(["Okay", "Good", "Excellent"][min(3, count) - 1] + " powder")
        }
    }
}
