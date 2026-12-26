import SwiftUI

/// Rank, name, sub-line and up to two numbers. Everything after `second` is optional trim for Rankings and Plan a Day.
struct ResortRow: View {
    let rank: Int?
    let name: String
    let detail: String
    let value: String
    var second: String?
    var valueColor: Color = SnowTheme.C.ink
    var isFavorite = false
    var passes: [PassID] = []
    var note: String?                                            // "Opens Jan 3", in `warn`
    var bars: StakeBars?                                         // pass compact: true and a shared maxOverride
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.xs)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                if let rank { Text("\(rank)").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).frame(minWidth: 22, alignment: .trailing) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).lineLimit(big ? nil : 2)
                        if isFavorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(SnowTheme.C.star) }
                    }
                    FlowLayout(spacing: 4) {
                        Text(detail).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                        ForEach(passes, id: \.self) { PassBadge(pass: $0) }
                    }
                    if let note { Text(note).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.warn) }
                }
            }
            if !big { Spacer(minLength: 0) }
            if let bars { bars.frame(width: 84) }
            VStack(alignment: big ? .leading : .trailing, spacing: 0) {
                Text(value).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(valueColor).contentTransition(.numericText())
                if let second { Text(second).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3) }
            }
            .fixedSize()
        }
        .padding(.vertical, SnowTheme.Space.s)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
    private var spoken: String {
        let lead = rank.map { "\($0). \(name)" } ?? name
        let pass = passes.isEmpty ? nil : passes.map { "\($0.label) Pass" }.joined(separator: ", ")
        return [lead, isFavorite ? "Favorite" : nil, value == "–" ? "No forecast" : value, second, detail, note, pass].compactMap { $0?.spoken }.joined(separator: ". ")
    }
}
