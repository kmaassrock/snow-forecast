import SwiftUI
import WidgetKit

/// Always the Dark hero, in Light mode too, so the colors are written out instead of following the phone.
struct WidgetBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                LinearGradient(stops: [.init(color: Color(hex: 0x050A14), location: 0), .init(color: Color(hex: 0x0B1B34), location: 0.55), .init(color: Color(hex: 0x173F66), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                RidgeShape(seed: 0, layer: .mid).fill(Color(hex: 0x94A3B8, opacity: 0.2)).frame(height: geo.size.height * 0.4)
            }
        }
    }
}

struct WidgetSnowView: View {
    let entry: WidgetSnowEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if entry.snapshot.next7 == nil && entry.snapshot.bars.isEmpty {
                WidgetNoForecast(name: entry.snapshot.name)
            } else if family == .systemMedium {
                WidgetMedium(entry: entry)
            } else {
                WidgetSmall(snapshot: entry.snapshot)
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(SnowTheme.C.heroInk)
        .environment(\.colorScheme, .dark)                       // the Dark snow colors, for the bars
        .dynamicTypeSize(...DynamicTypeSize.xLarge)              // a widget can't grow or scroll
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.spoken)
    }
}

/// Long names take two smaller lines: cut short, the two Palisades Tahoe mountains would read the same.
private struct WidgetName: View {
    let name: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(name).font(.headline).lineLimit(1)
            Text(name).font(.footnote.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WidgetNoForecast: View {
    let name: String
    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            WidgetName(name: name)
            Spacer(minLength: 0)
            Image(systemName: "snowflake").font(.title2).foregroundStyle(SnowTheme.C.heroInk2)
            Text("No forecast yet").font(.caption).foregroundStyle(SnowTheme.C.heroInk2)
        }
    }
}

private struct WidgetSmall: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetName(name: snapshot.name)
            Spacer(minLength: 0)
            WidgetTotal(snapshot: snapshot)
            Spacer(minLength: 0)
            WidgetTomorrow(inches: snapshot.tomorrow)
            if let last24 = snapshot.last24 {
                Text(verbatim: "Last 24 h \(Format.inches(last24))").font(.caption).monospacedDigit().lineLimit(1).foregroundStyle(SnowTheme.C.heroInk2)
            }
        }
    }
}

private struct WidgetMedium: View {
    let entry: WidgetSnowEntry
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: SnowTheme.Space.m) {
                VStack(alignment: .leading, spacing: 0) {
                    WidgetName(name: entry.snapshot.name)
                    Spacer(minLength: 0)
                    WidgetTotal(snapshot: entry.snapshot)
                    Spacer(minLength: 0)
                    WidgetTomorrow(inches: entry.snapshot.tomorrow)
                    if let updated = entry.updated {
                        Text(verbatim: updated).font(.caption2).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(SnowTheme.C.heroInk2)
                    }
                }
                .frame(width: geo.size.width / 3, alignment: .leading)
                StakeBars(bars: entry.snapshot.bars.map(\.widgetBar), today: "", height: max(40, geo.size.height - 22), labelStyle: .weekdays)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
    }
}

/// The number, and what it counts. Violet when any of the seven days is a powder day.
private struct WidgetTotal: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: Format.inches(snapshot.next7))
                .font(.system(size: 44, weight: .heavy, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(snapshot.anyPowder ? SnowTheme.C.heroPowder : SnowTheme.C.heroInk)
                .padding(.vertical, -6)                          // the font's own line spacing
                .widgetAccentable()
            Text("next 7 days").font(.caption).lineLimit(1).foregroundStyle(SnowTheme.C.heroInk2)
        }
    }
}

private struct WidgetTomorrow: View {
    let inches: Double?
    var body: some View {
        Text(verbatim: "Tomorrow \(Format.inches(inches))").font(.caption.weight(SnowTheme.isPowder(inches ?? 0) ? .heavy : .semibold))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

private extension UpcomingDay {
    /// Tomorrow on, so nothing has fallen yet.
    var widgetBar: StakeBars.Bar { StakeBars.Bar(date: date, inches: snow, fell: 0, type: q, flakes: 0, measured: false) }
}

private extension WidgetSnowEntry {
    /// Only once the data is over 6 hours old.
    var updated: String? {
        snapshot.dataAge.flatMap { $0 > 6 * 3600 ? "Updated " + Format.age(date.addingTimeInterval(-$0), now: date) : nil }
    }
    /// "Wolf Creek. 16 inches in the next 7 days. 6 inches tomorrow. 4 inches in the last 24 hours."
    var spoken: String {
        if isPlaceholder { return "Snow forecast, loading" }
        var parts = [snapshot.name]
        guard snapshot.next7 != nil || !snapshot.bars.isEmpty else { return parts[0] + ". No forecast yet." }
        if let next7 = snapshot.next7 { parts.append("\(Format.spokenInches(next7)) in the next 7 days") }
        if let tomorrow = snapshot.tomorrow { parts.append("\(Format.spokenInches(tomorrow)) tomorrow") }
        if let last24 = snapshot.last24 { parts.append("\(Format.spokenInches(last24)) in the last 24 hours") }
        if let best = snapshot.bars.max(by: { $0.snow < $1.snow }), best.date != snapshot.bars.first?.date, SnowTheme.isPowder(best.snow) {
            parts.append("Biggest day \(Format.fullDay(best.date)), \(Format.spokenInches(best.snow))")
        }
        if let updated { parts.append(updated.replacingOccurrences(of: " hr ", with: " hours ")) }
        return parts.joined(separator: ". ") + "."
    }
}
