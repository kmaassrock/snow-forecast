import SwiftUI

/// A number, its label, and where it came from. `surface2` is the only edge a tile gets.
struct StatTile: View {
    let value: String
    let label: String
    var source: String?
    var valueColor: Color = SnowTheme.C.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            Text(value).font(SnowTheme.F.tileNumber).monospacedDigit().foregroundStyle(valueColor)
                .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
            if let source { Text(source).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(SnowTheme.Space.m)
        .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.spoken)
        .accessibilityValue([value == "–" ? "no data" : value, source].compactMap { $0?.spoken }.joined(separator: ", "))
    }
}

/// Two columns of tiles, one at accessibility sizes. Tiles in a row share the tallest height; an odd last tile takes the full width.
struct StatGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View { EqualGrid(columns: typeSize.isAccessibilitySize ? 1 : 2, spacing: SnowTheme.Space.s) { content() } }
}

private struct EqualGrid: Layout {
    let columns: Int, spacing: CGFloat

    private func rows(_ width: CGFloat, _ views: Subviews) -> [(items: [LayoutSubview], cell: CGFloat, height: CGFloat)] {
        stride(from: 0, to: views.count, by: columns).map { i in
            let items = Array(views[i..<min(i + columns, views.count)])
            let cell = max(0, (width - spacing * CGFloat(items.count - 1)) / CGFloat(items.count))
            return (items, cell, items.map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0)
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let r = rows(width, subviews)
        return CGSize(width: width, height: r.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, r.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            for (i, v) in row.items.enumerated() {
                v.place(at: CGPoint(x: bounds.minX + CGFloat(i) * (row.cell + spacing), y: y), proposal: ProposedViewSize(width: row.cell, height: row.height))
            }
            y += row.height + spacing
        }
    }
}
