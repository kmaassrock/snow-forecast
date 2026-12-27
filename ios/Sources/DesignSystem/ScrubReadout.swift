import SwiftUI

/// The value line above a chart. Its height never changes with its text, so nothing below jumps while scrubbing.
struct ScrubReadout: View {
    let lead: String                                             // "Fri, Dec 26"
    let detail: String                                           // "9\" light · 6\" by 9 am"
    var detailColor: Color = SnowTheme.C.ink
    var onOpen: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let onOpen {
            Button(action: onOpen) { line(chevron: true) }.buttonStyle(.plain).accessibilityHint("Opens day details")
        } else { line(chevron: false) }
    }
    private func line(chevron: Bool) -> some View {
        HStack(spacing: SnowTheme.Space.s) {
            (Text(lead).fontWeight(.semibold).foregroundColor(SnowTheme.C.ink) + Text(lead.isEmpty || detail.isEmpty ? "" : " · ").foregroundColor(SnowTheme.C.ink3) + Text(detail).foregroundColor(detailColor))
                .font(SnowTheme.F.body).monospacedDigit()
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1, reservesSpace: true).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3) }
        }
        .frame(minHeight: SnowTheme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lead). \(detail)".spoken)
    }
}
