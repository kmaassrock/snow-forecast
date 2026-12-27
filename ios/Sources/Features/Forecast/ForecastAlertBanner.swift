import SwiftUI

/// The most serious weather alert, above all seven sections; tap for every alert (nws.js, 02 §2.4).
struct ForecastAlertBanner: View {
    let alerts: [WeatherAlert]
    let resort: Resort
    let onTap: () -> Void

    var body: some View {
        if let worst = alerts.map(\.kind.rawValue).max(), let a = alerts.first(where: { $0.kind.rawValue == worst }) {
            let color = SnowTheme.C.alert(a.kind), others = alerts.filter { $0.id != a.id }.map(\.event), when = RootAlertDetail.when(a, resort)
            let more = others.isEmpty ? nil : "+ \(others.count) more alert\(others.count == 1 ? "" : "s"): \(others.joined(separator: ", "))"
            Button(action: onTap) {
                HStack(spacing: SnowTheme.Space.m) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        (Text(a.event).fontWeight(.bold).foregroundColor(color.ink) + Text(" · \(when)").foregroundColor(SnowTheme.C.ink)).font(SnowTheme.F.body)
                        if let more { Text(more).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2).lineLimit(2) }
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(color.ink)
                }
                .padding(.leading, SnowTheme.Space.l).padding(.trailing, SnowTheme.Space.m).padding(.vertical, SnowTheme.Space.s)
                .frame(minHeight: 48)
                .background(color.fill)
                .overlay(alignment: .leading) { color.ink.frame(width: 4) }
                .clipShape(RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(["Weather alert. \(a.event), \(when)", more.map { String($0.dropFirst(2)) }].compactMap { $0 }.joined(separator: ". "))
            .accessibilityHint("Shows every alert")
            .accessibilityAddTraits(.isButton)
        }
    }
}
