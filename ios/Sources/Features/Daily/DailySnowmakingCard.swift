import SwiftUI

/// Wet-bulb cold for the next 10 nights (renderSnowmaking).
struct DailySnowmakingCard: View {
    let context: MountainContext
    @ScaledMetric(relativeTo: .footnote) private var tileWidth: CGFloat = 76

    private struct DailyNight: Identifiable { let eve: DayKey, morning: DayKey, rating: Snowmaking; var id: DayKey { morning } }

    var body: some View {
        let today = context.forecast.todayStr, elevation = context.forecast.elevation
        let nights = context.upcoming.filter { $0.date > today }.prefix(10)
            .compactMap { d in ScoringEngine.snowmaking(d).map { DailyNight(eve: WebMath.addDays(d.date, -1), morning: d.date, rating: $0) } }
        Card(title: "Snowmaking weather", hint: "Next 10 nights, 4 pm–9 am") {
            if nights.isEmpty {
                Text("No humidity data for the nights ahead.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SnowTheme.Space.s) { ForEach(nights) { tile($0, isTonight: $0.eve == today) } }
                }
                SourceNote(text: "Wet-bulb temperature (air temperature and humidity together) from 4 pm to 9 am at \(Format.feet(meters: context.resort.elevations[elevation])), the \(elevation.rawValue) elevation in the header; most snowmaking happens near the base. Hours = wet-bulb 27°F or colder; °F = coldest. Prime: 8+ hours at 20°F or colder · Good: 6+ at 24°F · Marginal: 4+ at 27°F. Resorts decide when to run their guns.")
            }
        }
    }

    private func tile(_ n: DailyNight, isTonight: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous), key = n.rating.key, cold = DailyText.whole(n.rating.coldest)
        return VStack(alignment: .leading, spacing: 2) {
            Text(isTonight ? "Tonight" : Format.weekday(n.eve)).font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
            Text(DailyText.monthDay(n.eve)).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            HStack(spacing: 3) {
                if key == "prime" { Image(systemName: "snowflake").imageScale(.small).foregroundStyle(SnowTheme.C.cold) }
                Text(n.rating.label).foregroundStyle(key == "none" ? SnowTheme.C.ink3 : SnowTheme.C.ink)
            }
            .font(.footnote.weight(key == "prime" ? .bold : .semibold)).padding(.vertical, 2)
            Text("\(n.rating.hours) hr").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
            Text("\(cold)°F").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        .frame(width: tileWidth - 16, alignment: .leading)
        .padding(SnowTheme.Space.s)
        .background(key == "prime" ? SnowTheme.C.cold.opacity(0.16) : key == "good" ? SnowTheme.C.cold.opacity(0.08) : key == "marginal" ? SnowTheme.C.surface2 : .clear, in: shape)
        .overlay { if key == "none" { shape.strokeBorder(SnowTheme.C.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isTonight ? "Tonight" : Format.fullDay(n.eve) + ", night"): \(n.rating.label)")
        .accessibilityValue("\(n.rating.hours) hours with wet-bulb at or below 27 degrees, coldest \(cold) degrees")
    }
}
