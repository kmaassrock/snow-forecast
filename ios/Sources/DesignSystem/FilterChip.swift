import SwiftUI

/// A 32pt capsule inside a 44pt tap area. Filled with `accent` while its filter is on.
private struct FilterCapsule: View {
    let title: String, symbol: String?, isOn: Bool, trailing: String?
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(title).lineLimit(1)
            if let trailing { Image(systemName: trailing).font(.caption2.weight(.bold)) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(isOn ? SnowTheme.C.onAccent : SnowTheme.C.ink)
        .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, 5).frame(minHeight: 32)
        .background(isOn ? SnowTheme.C.accent : SnowTheme.C.surface, in: Capsule())
        .overlay { if !isOn { Capsule().strokeBorder(contrast == .increased ? SnowTheme.C.ink3 : SnowTheme.C.hairline, lineWidth: 1) } }
        .frame(minHeight: SnowTheme.minTarget)
        .contentShape(Rectangle())
    }
}

struct FilterChip: View {
    let title: String
    var symbol: String?
    var isOn = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { FilterCapsule(title: title, symbol: symbol, isOn: isOn, trailing: nil) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A chip that opens a menu; `title` is the current choice.
struct FilterMenu<Content: View>: View {
    let title: String
    var symbol: String?
    var isOn = false
    var trailing = "chevron.down"
    @ViewBuilder var content: () -> Content
    var body: some View {
        Menu(content: content) { FilterCapsule(title: title, symbol: symbol, isOn: isOn, trailing: trailing) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
