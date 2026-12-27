import SwiftUI

extension Storm {
    var span: String { Format.daySpan(start, end) }
    /// "starting today", "starting tomorrow", "starting in 2 days" (stormsHTML).
    var startsIn: String {
        let days = Int((WebMath.date(start).timeIntervalSince(WebMath.date(today)) / 86_400).rounded())
        return days <= 0 ? "starting today" : days == 1 ? "starting tomorrow" : "starting in \(days) days"
    }
}

/// One storm: when, the five snowiest mountains, and the rest on request.
struct StormNotice: View {
    let storm: Storm
    let onOpen: (String) -> Void
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                Image(systemName: "cloud.snow.fill").symbolRenderingMode(.hierarchical).foregroundStyle(SnowTheme.C.ink2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(storm.span).font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink)
                    Text(storm.startsIn).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Storm forecast, \(storm.span), \(storm.startsIn)")
            .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(storm.hits.prefix(showsAll ? storm.hits.count : 5).enumerated()), id: \.element.id) { i, hit in
                    if i > 0 { Divider().overlay(SnowTheme.C.hairline) }
                    row(i + 1, hit)
                }
            }
            if storm.hits.count > 5 {
                Button(showsAll ? "Hide list" : "See all \(storm.hits.count) mountains") { withAnimation(.snappy(duration: 0.25)) { showsAll.toggle() } }
                    .font(SnowTheme.F.body.weight(.semibold)).tint(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget)
            }
            Text("Forecast snow over the storm's three snowiest days, most first.").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.l)
        .cardSurface()
    }

    private func row(_ rank: Int, _ hit: Storm.Hit) -> some View {
        let resort = BundledDataLoader.catalog.byID[hit.id], name = resort?.name ?? hit.id
        let span = Format.daySpan(hit.start, hit.end)            // only when it differs from the storm's
        let detail = [resort?.state, span == storm.span ? nil : span].compactMap { $0 }.joined(separator: " · ")
        return Button { onOpen(hit.id) } label: {
            HStack(spacing: SnowTheme.Space.s) {
                Text("\(rank)").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).frame(minWidth: 18, alignment: .trailing)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(SnowTheme.F.body.weight(.medium)).foregroundStyle(SnowTheme.C.ink)
                    Text(detail).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                }
                Spacer(minLength: SnowTheme.Space.s)
                Text(Format.inches(hit.total)).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(SnowTheme.C.amountText(hit.total))
            }
            .padding(.vertical, 4).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank). \(name). \(Format.spokenInches(hit.total)). \(detail)")
        .accessibilityAddTraits(.isButton)
    }
}

/// The biggest storm in one tappable line, above Rankings.
struct StormBanner: View {
    let storm: Storm
    let onTap: () -> Void
    var body: some View {
        let top = storm.hits.first.map { "\(BundledDataLoader.catalog.byID[$0.id]?.name ?? $0.id) \(Format.inches($0.total))" }
        NoticeRow(symbol: "cloud.snow.fill", ["Storm \(storm.span)", top].compactMap { $0 }.joined(separator: " · "), action: onTap)
    }
}
