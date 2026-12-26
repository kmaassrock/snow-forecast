import SwiftUI

/// This hour of the blend, and the station's thermometer when it is fresh (app.js renderRightNow).
struct SummaryRightNowCard: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 48

    var body: some View {
        let now = c.nowKey
        Card(title: "Right now") {
            if let h = c.forecast.days.lazy.flatMap(\.hours).first(where: { $0.time == now && !$0.isEmpty }) {
                VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                    HStack(spacing: SnowTheme.Space.m) {
                        Image(systemName: symbol(h)).symbolRenderingMode(.hierarchical).font(.system(size: min(symbolSize, 72))).foregroundStyle(SnowTheme.C.ink2)
                        Text("\(whole(h.tempF))°").font(SnowTheme.F.bigNumber).monospacedDigit().foregroundStyle(SnowTheme.C.ink).contentTransition(.numericText())
                        VStack(alignment: .leading, spacing: 0) {
                            Text(sky(h)).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                            Text("Feels like \(whole(h.feelsF))°").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink2)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(whole(h.tempF)) degrees, \(sky(h).lowercased()), feels like \(whole(h.feelsF))")
                    VStack(spacing: 0) { ForEach(rows(h), id: \.0) { row($0.0, $0.1) } }
                    SourceNote(text: "Model blend at \(Format.feet(meters: c.resort.elevations[c.forecast.elevation])) for \(Format.hour(now)).")
                }
            } else {
                Text("No forecast for this hour.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            }
        }
    }

    private func whole(_ v: Double) -> Int { Int(WebMath.round(v)) }
    private func sky(_ h: HourForecast) -> String {
        h.snow >= 0.05 ? "Snowing" : h.rain >= 0.1 ? "Rain" : h.cloud < 20 ? "Clear" : h.cloud < 45 ? "Mostly sunny" : h.cloud < 75 ? "Partly cloudy" : "Cloudy"
    }
    /// The web's icon(), with the hour's snow and rain counted six times over.
    private func symbol(_ h: HourForecast) -> String {
        let snow = h.snow * 6, rain = SnowMath.mmToIn(h.rain) * 6
        return snow >= 0.5 ? "cloud.snow.fill" : rain >= 0.05 ? "cloud.rain.fill" : snow >= 0.1 ? "cloud.snow.fill"
            : h.cloud < 20 ? "sun.max.fill" : h.cloud < 75 ? "cloud.sun.fill" : "cloud.fill"
    }
    private func rows(_ h: HourForecast) -> [(String, String)] {
        var out = [("Wind", "\(Format.compass(h.dir)) \(whole(h.wind)) mph, gusts \(whole(h.gust))"), ("Humidity", "\(whole(h.rh))%")]
        if let freeze = h.freezeFt, freeze != 0 { out.append(("Snow level", ScoringEngine.levelLabel(freeze - SnowMath.snowBelowFreezeFt))) }
        if let pop = h.pop { out.append(("Precip chance", "\(pop)% this hour")) }
        if let s = env.extras.station, let f = s.tempF { out.append(("Measured", "\(whole(f))°F at \(s.station.name)")) }
        return out
    }
    private func row(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(SnowTheme.C.hairline)
            ViewThatFits(in: .horizontal) {
                HStack { Text(label).foregroundStyle(SnowTheme.C.ink2); Spacer(minLength: SnowTheme.Space.m); Text(value).foregroundStyle(SnowTheme.C.ink).lineLimit(1) }
                VStack(alignment: .leading, spacing: 0) { Text(label).foregroundStyle(SnowTheme.C.ink2); Text(value).foregroundStyle(SnowTheme.C.ink) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(SnowTheme.F.body).monospacedDigit().padding(.vertical, 7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value.spoken)
    }
}
