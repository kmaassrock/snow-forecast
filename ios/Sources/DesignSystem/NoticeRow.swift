import SwiftUI

/// One sentence with a symbol: best day, storm, road, offline. A button when it leads somewhere.
struct NoticeRow: View {
    enum Tone: Sendable { case neutral, good, warn, danger, accent
        var color: Color { switch self { case .neutral: SnowTheme.C.ink2; case .good: SnowTheme.C.good; case .warn: SnowTheme.C.warn; case .danger: SnowTheme.C.danger; case .accent: SnowTheme.C.accent } }
    }
    let symbol: String
    let text: AttributedString
    var action: (() -> Void)?
    var tone: Tone = .neutral

    var body: some View {
        if let action { Button(action: action) { row }.buttonStyle(.plain) } else { row }
    }
    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
            Image(systemName: symbol).symbolRenderingMode(.hierarchical).foregroundStyle(tone.color).frame(minWidth: 22)
            Text(text).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if action != nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3) }
        }
        .font(SnowTheme.F.body)
        .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, SnowTheme.Space.s)
        .frame(minHeight: SnowTheme.minTarget)
        .background(tone == .neutral ? SnowTheme.C.surface2 : tone.color.opacity(0.12), in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.spoken)
        .accessibilityAddTraits(action == nil ? [] : .isButton)
    }
}
extension NoticeRow {
    init(symbol: String, _ text: String, tone: Tone = .neutral, action: (() -> Void)? = nil) {
        self.init(symbol: symbol, text: AttributedString(text), action: action, tone: tone)
    }
}
