import SwiftUI

/// One day: date, sky, total, type, temperature and wind, then the day in a sentence and its chips (02 §4.3).
struct DailyRowView: View {
    let day: DayForecast
    let context: MountainContext
    let trend: ForecastTrendFeed?
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var dayWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .subheadline) private var symbolWidth: CGFloat = 30
    @ScaledMetric(relativeTo: .title3) private var totalWidth: CGFloat = 58

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                if typeSize >= .xxxLarge { stacked } else { columns }
                Text(ScoringEngine.daySummary(day, context)).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2).multilineTextAlignment(.leading)
                InfoChipRow(items: InfoChip.items(for: day, context, trend: trend))
            }
            .padding(.vertical, SnowTheme.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DailySpoken.row(day, context, trend))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens day details")
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: SnowTheme.Space.s) {
            date.frame(width: dayWidth, alignment: .leading)
            symbol.frame(width: symbolWidth)
            DailyTotal(day: day, context: context, barWidth: totalWidth - 10).frame(width: totalWidth, alignment: .leading)
            type.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) { temperature; wind }
            chevron
        }
    }
    /// Large type: day and total, then conditions.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            HStack(alignment: .top, spacing: SnowTheme.Space.m) {
                date
                Spacer(minLength: 0)
                DailyTotal(day: day, context: context, barWidth: totalWidth - 10)
                chevron
            }
            FlowLayout(spacing: SnowTheme.Space.m) { symbol; type; temperature; wind }
        }
    }

    private var date: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(DailyText.short(day.date, today: context.forecast.todayStr))
                .font(.subheadline.weight(DailyText.isWeekend(day.date) ? .bold : .medium)).foregroundStyle(SnowTheme.C.ink)
            Text(DailyText.monthDay(day.date)).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }
    private var symbol: some View {
        Image(systemName: DailyText.symbol(day).name).symbolRenderingMode(.hierarchical).font(.title3).foregroundStyle(SnowTheme.C.ink2)
    }
    @ViewBuilder private var type: some View {
        if let slr = day.slr, day.snow >= 0.5, let name = SnowTheme.snowTypeName(SnowMath.snowType(slr).rawValue) {
            Text(name.label).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2).lineLimit(2).minimumScaleFactor(0.8).padding(.top, 2)
        } else if day.rainIn >= 0.05 {
            Text("Rain").font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.rain).padding(.top, 2)
        } else {
            Color.clear.frame(height: 1)
        }
    }
    private var temperature: some View {
        HStack(spacing: 6) {
            Text("\(DailyText.whole(day.hi))°").fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink)
            Text("\(DailyText.whole(day.lo))°").foregroundStyle(SnowTheme.C.ink3)
        }
        .font(SnowTheme.F.body).monospacedDigit().fixedSize()
    }
    private var wind: some View {
        Text(DailyText.wind(day.dir, day.wind) + " mph").font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).fixedSize()
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3).padding(.top, 4)
    }
}

/// The snow number. Today shows what is still coming, with what fell under it; once it is all down, the fallen amount stands alone, muted.
struct DailyTotal: View {
    let day: DayForecast
    let context: MountainContext
    let barWidth: CGFloat

    var body: some View {
        let split = ScoringEngine.todaySplit(day, context)
        VStack(alignment: .leading, spacing: 3) {
            if let split, split.ahead >= 0.5 {
                number("+" + Format.inches(split.ahead), split.ahead)
                small(Format.inches(split.fell) + " fell")
            } else if let split {
                Text(Format.inches(split.fell)).font(SnowTheme.F.rowNumber).foregroundStyle(SnowTheme.C.ink3)
                small("already fell")
            } else {
                number(Format.inches(day.snow), day.snow)
            }
            if day.snow >= 0.5 { DailySplitBar(before: day.overnight, during: day.lifts, height: 3).frame(width: barWidth) }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
    @ViewBuilder private func number(_ text: String, _ inches: Double) -> some View {
        if WebMath.round(inches) >= SnowTheme.Stake.deep {
            Text(text).font(SnowTheme.F.rowNumber).foregroundStyle(SnowTheme.C.onPowderDeep)
                .padding(.horizontal, 7).background(SnowTheme.C.powderDeep, in: Capsule())
        } else {
            Text(text).font(SnowTheme.F.rowNumber).foregroundStyle(SnowTheme.C.amountText(inches))
        }
    }
    private func small(_ text: String) -> some View { Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2) }
}

/// Before lifts open, then while open, as shares of the day.
struct DailySplitBar: View {
    let before: Double, during: Double, height: CGFloat
    var body: some View {
        GeometryReader { geo in
            let total = max(before + during, 0.001), both = before >= 0.05 && during >= 0.05, room = geo.size.width - (both ? 1.5 : 0)
            HStack(spacing: both ? 1.5 : 0) {
                if before >= 0.05 { SnowTheme.C.beforeLifts.frame(width: max(2, both ? room * before / total : room)) }
                if during >= 0.05 { SnowTheme.C.whileOpen }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// What VoiceOver says for a whole day (02 §6).
enum DailySpoken {
    static func amount(_ d: DayForecast, _ c: MountainContext) -> String {
        if let s = ScoringEngine.todaySplit(d, c) {
            return Format.spokenInches(s.fell) + " already fell, " + (s.ahead >= 0.5 ? Format.spokenInches(s.ahead) + " more to come" : "little or no more to come")
        }
        guard d.snow >= 0.05 else { return d.rainIn >= 0.05 ? "Rain, no snow" : "No snow" }
        let type = d.snow >= 0.5 ? d.slr.flatMap { SnowTheme.snowTypeName(SnowMath.snowType($0).rawValue)?.spoken } : nil
        return Format.spokenInches(d.snow) + (type.map { ", \($0)" } ?? "")
    }
    static func row(_ d: DayForecast, _ c: MountainContext, _ feed: ForecastTrendFeed?) -> String {
        var parts = [DailyText.spokenDay(d.date, today: c.forecast.todayStr), amount(d, c)]
        if d.snow >= 0.5 { parts.append("\(Format.spokenInches(d.overnight)) before lifts open, \(Format.spokenInches(d.lifts)) while open") }
        parts.append("Sky: \(DailyText.symbol(d).spoken)")
        let hold = ScoringEngine.windHold(liftGust: d.liftGust ?? d.gust)
        if let hold { parts.append("Wind holds \(hold.likely ? "likely" : "possible")") }
        if let line = ScoringEngine.rainLine(d, c.resort) { parts.append(line.text.spoken) }
        for flag in ScoringEngine.flags(d) where flag.key == "mix" || (flag.key == "gust" && hold == nil) { parts.append(flag.say.spoken) }
        if let t = ScoringEngine.trend(d, c.resort, feed), t.pct <= 0 || d.snow >= 1 { parts.append("Forecast " + spokenTrend(t)) }
        if let a = ScoringEngine.agreement(d) { parts.append("\(a.agree) of \(a.total) models agree") }
        if let sky = ScoringEngine.sky(d, in: c.forecast.days) { parts.append(sky.label) }
        let crowd = ScoringEngine.crowd(d, c.resort)
        if crowd.level > 0 { parts.append("Likely \(crowd.label.lowercased())") }
        parts.append("High \(DailyText.whole(d.hi)), low \(DailyText.whole(d.lo)), \(DailyText.spokenWind(d.dir, d.wind))")
        return parts.joined(separator: ". ")
    }
    /// "up 40 percent since Tuesday"
    static func spokenTrend(_ t: DayTrend) -> String {
        let full = Format.fullDay(t.olderMade).prefix { $0 != "," }
        return ScoringEngine.trendText(t).replacingOccurrences(of: "%", with: " percent").replacingOccurrences(of: "×", with: " times")
            .replacingOccurrences(of: Format.weekday(t.olderMade), with: full)
    }
}
