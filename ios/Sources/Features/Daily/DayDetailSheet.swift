import SwiftUI

/// Everything about one ski day (01 §2.11, 02 §4.3). Moves between days in place, so the sheet never closes.
struct DayDetailSheet: View {
    let day: DayKey
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var moved: DayKey?                            // set by the arrows; until then, the day it opened with

    var body: some View {
        let c = env.mountain.context(), shown = moved ?? day, days = c.map { Array($0.upcoming.prefix(15)) } ?? []
        let index = days.firstIndex { $0.date == shown }
        NavigationStack {
            ScrollView {
                if let c, let index {
                    DailyDetailContent(day: days[index], leadDays: index, context: c, trend: env.extras.trend, rangePending: env.mountain.rangePending)
                        .padding(SnowTheme.Space.l)
                } else if c == nil {
                    ProgressView("Loading forecast…").frame(maxWidth: .infinity).padding(.top, 80)
                } else {
                    ContentUnavailableView("Not in this forecast", systemImage: "calendar", description: Text("\(Format.dayAndDate(shown)) is outside the next 15 days."))
                        .padding(.top, 40)
                }
            }
            .background(SnowTheme.C.canvas)
            .navigationTitle(Format.dayAndDate(shown)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    arrow("Previous day", "chevron.left", to: index.flatMap { $0 > 0 ? days[$0 - 1].date : nil })
                    arrow("Next day", "chevron.right", to: index.flatMap { $0 + 1 < days.count ? days[$0 + 1].date : nil })
                }
                ToolbarItem(placement: .principal) {
                    Text(Format.dayAndDate(shown)).font(.headline).foregroundStyle(SnowTheme.C.ink)
                        .padding(.horizontal, SnowTheme.Space.m).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 20).onEnded { swiped($0.translation, days, index) })
                        .accessibilityLabel(Format.fullDay(shown)).accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sensoryFeedback(.selection, trigger: moved)
    }

    private func arrow(_ title: String, _ symbol: String, to next: DayKey?) -> some View {
        Button { moved = next ?? moved } label: { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .disabled(next == nil)
            .accessibilityValue(next.map { Format.fullDay($0) } ?? "")
    }
    private func swiped(_ t: CGSize, _ days: [DayForecast], _ index: Int?) {
        guard let index, abs(t.width) > 40, abs(t.width) > abs(t.height) else { return }
        let next = index + (t.width < 0 ? 1 : -1)
        if days.indices.contains(next) { moved = days[next].date }
    }
}

private struct DailyDetailContent: View {
    let day: DayForecast
    let leadDays: Int
    let context: MountainContext
    let trend: ForecastTrendFeed?
    let rangePending: Bool

    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            overview
            Card(title: "When it falls") { DailyWhenItFalls(day: day, context: context) }
            certainty
            conditions
            if !day.hours.isEmpty {
                Card(title: "Hour by hour", hint: "Tap or slide sideways for exact values") {
                    HourlyMultiPanelChart(hours: day.hours, context: context, stickyInset: 0).id(day.date)
                }
                DisclosureCard(title: "Hourly table") { HourlyTableView(hours: day.hours, today: context.forecast.todayStr, skiDay: day.date) }
            }
        }
    }

    // MARK: Overview

    private var overview: some View {
        Card(title: "") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.m) {
                    total
                    VStack(alignment: .leading, spacing: 2) {
                        if let type { Text(type.text).font(.subheadline.weight(.semibold)).foregroundStyle(type.isRain ? SnowTheme.C.rain : SnowTheme.C.ink2) }
                        if let quality = ScoringEngine.powderQuality(day) {
                            HStack(spacing: SnowTheme.Space.xs) { Flakes(count: quality.flakes); Text("\(quality.label) powder").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2) }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: DailyText.symbol(day).name).symbolRenderingMode(.hierarchical).font(.title).foregroundStyle(SnowTheme.C.ink2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(DailySpoken.amount(day, context) + (ScoringEngine.powderQuality(day).map { ". \($0.label) powder" } ?? ""))
                Text(ScoringEngine.daySummary(day, context)).font(.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(ScoringEngine.daySummary(day, context).spoken)
                InfoChipRow(items: InfoChip.items(for: day, context, trend: trend))
            }
        }
    }
    private var type: (text: String, isRain: Bool)? {
        if let slr = day.slr, day.snow >= 0.5 { return (SnowMath.snowType(slr).label, false) }
        return day.rainIn >= 0.05 ? ("Rain", true) : nil
    }
    private var total: some View {
        let split = ScoringEngine.todaySplit(day, context), done = split.map { $0.ahead < 0.5 } ?? false, inches = done ? split?.fell ?? 0 : split?.ahead ?? day.snow
        return VStack(alignment: .leading, spacing: 0) {
            Text((split != nil && !done ? "+" : "") + Format.inches(inches)).font(SnowTheme.F.bigNumber).monospacedDigit().contentTransition(.numericText())
                .foregroundStyle(done ? SnowTheme.C.ink3 : SnowTheme.C.amountText(inches))
            if let split { Text(done ? "already fell" : "\(Format.inches(split.fell)) fell").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2) }
        }
        .fixedSize()
    }

    // MARK: Certainty

    private var certainty: some View {
        let trendLine = ScoringEngine.trend(day, context.resort, trend), agreement = ScoringEngine.agreement(day)
        let models = ModelID.allCases.compactMap { m in day.perModel[m].map { (model: m, inches: $0) } }
        return Card(title: "Certainty") {
            DailyFacts {
                if let r = day.range, !day.past {
                    DailyFact("Could be", Format.range(r), note: ForecastEngine.confidence(day, leadDays: leadDays).map { "\($0.lowercased()) confidence" })
                } else if rangePending {
                    DailyFact("Could be", "Likely range loading…")
                } else if !context.forecast.hasEnsemble {
                    DailyFact("Could be", "Range unavailable")
                }
                if let pop = day.pop { DailyFact("Chance of precip", "\(pop)%") }
                if let trendLine {
                    let text = ScoringEngine.trendText(trendLine)
                    DailyFact("Forecast trend", text.prefix(1).uppercased() + text.dropFirst(), spoken: DailySpoken.spokenTrend(trendLine))
                }
                if let agreement { DailyFact("Models showing snow", "\(agreement.agree) of \(agreement.total)") }
                if let factor = day.leadFactor, factor < 0.97 {
                    DailyFact("Before over-forecast correction", Format.inches(day.rawSnow), note: "shown \(DailyText.whole((1 - factor) * 100))% lower")
                }
                if !models.isEmpty {
                    VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                        Text("Each model's total").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                        FlowLayout(spacing: SnowTheme.Space.m) {
                            ForEach(models, id: \.model) { m, inches in
                                HStack(spacing: 5) {
                                    Circle().fill(SnowTheme.C.model(m)).frame(width: 7, height: 7)
                                    Text(m.name + (m.isReference ? " (ref)" : "")).foregroundStyle(SnowTheme.C.ink2)
                                    Text(Format.inches(inches)).fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink)
                                }
                                .font(SnowTheme.F.body).monospacedDigit().lineLimit(1)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(m.name)\(m.isReference ? ", reference only" : ""), \(Format.spokenInches(inches))")
                            }
                        }
                        if models.contains(where: { $0.model.isReference }) { SourceNote(text: "(ref) models are shown for comparison and are not part of our number.") }
                    }
                }
            }
        }
    }

    // MARK: Conditions

    private var conditions: some View {
        let gust = day.liftGust ?? day.gust, hold = ScoringEngine.windHold(liftGust: gust), crowd = ScoringEngine.crowd(day, context.resort)
        let sky = ScoringEngine.sky(day, in: context.forecast.days), line = ScoringEngine.rainLine(day, context.resort)
        func w(_ x: Double) -> Int { DailyText.whole(x) }
        return Card(title: "Conditions") {
            DailyFacts {
                DailyFact("Wind (lift hours)", "\(DailyText.wind(day.dir, day.wind)) mph, gusts \(w(gust))", spoken: "\(DailyText.spokenWind(day.dir, day.wind)), gusts \(w(gust))")
                if let hold { DailyFact("Wind holds", hold.label, note: "model gusts, a risk not a closure", symbol: "wind", tint: hold.likely ? SnowTheme.C.danger : SnowTheme.C.warn) }
                DailyFact("High / low", "\(w(day.hi))° / \(w(day.lo))°F", spoken: "high \(w(day.hi)), low \(w(day.lo)) degrees")
                DailyFact("Feels like", "\(w(day.feelsLo))° to \(w(day.feelsHi))°F")
                DailyFact("Humidity (lift hours)", "\(w(day.rh))%")
                DailyFact("Cloud cover (lift hours)", "\(w(day.cloud))%" + (sky.map { " · \($0.label)" } ?? ""), note: sky?.why)
                DailyFact("Crowds", crowd.label, note: "\(crowd.why); an estimate from the calendar and new snow", symbol: ["person.fill", "person.2.fill", "person.3.fill"][min(2, max(0, crowd.level))])
                if let level = day.snowLevel {
                    DailyFact("Snow level", "~" + ScoringEngine.levelLabel(level),
                              note: line.map { $0.toTop ? "rain even at the summit" : "rain below that (base \(Format.feet(meters: context.resort.elevations.base)))" })
                }
                DailyFact("Snow water", WebMath.fixed(SnowMath.mmToIn(day.swe), 2) + "\"")
                if day.rainIn >= 0.05 { DailyFact("Rain", WebMath.fixed(day.rainIn, 2) + "\"") }
            }
        }
    }
}

/// Before and during lift hours, then the powder at first chair, midday and afternoon.
private struct DailyWhenItFalls: View {
    let day: DayForecast
    let context: MountainContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let split = ScoringEngine.todaySplit(day, context), times = ScoringEngine.powderTimes(day)
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            if day.snow >= 0.05 { DailySplitBar(before: day.overnight, during: day.lifts, height: 10) }
            FlowLayout(spacing: SnowTheme.Space.l) {
                part(day.overnight, "before lifts open", SnowTheme.C.beforeLifts)
                part(day.lifts, "while lifts open", SnowTheme.C.whileOpen)
            }
            if let split {
                DailyFacts {
                    DailyFact("Already fell", Format.inches(split.fell), note: "since 4 pm yesterday, by the forecast")
                    DailyFact("Still to come", split.ahead >= 0.5 ? "\(Format.inches(split.ahead)) by 4 pm" : "Little or none")
                }
            }
            if times.contains(where: { $0.rating != nil }) || ScoringEngine.powderQuality(day) != nil {
                DailyHairline()
                VStack(spacing: SnowTheme.Space.m) { ForEach(times, id: \.key) { period($0) } }
            }
        }
    }
    private func part(_ inches: Double, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(Format.inches(inches)).font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
            Text(label).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
        }
        .monospacedDigit().accessibilityElement(children: .ignore).accessibilityLabel("\(Format.spokenInches(inches)) \(label)")
    }
    private func period(_ p: PowderPeriod) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s))
        let why = p.wet > 1 ? "rain on the snow" : p.wet == 1 ? "some rain or mix" : p.rating != nil && p.gust >= 30 ? "gusts to \(DailyText.whole(p.gust)) mph" : nil
        let detail = ["\(Format.inches(p.fresh)) since \(p.since)", why].compactMap { $0 }.joined(separator: " · "), name = p.rating?.label ?? "No fresh powder"
        return layout {
            (Text(p.label).fontWeight(.semibold).foregroundColor(SnowTheme.C.ink) + Text(" \(p.at)").foregroundColor(SnowTheme.C.ink3)).font(SnowTheme.F.body)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                HStack(spacing: SnowTheme.Space.xs) {
                    if let rating = p.rating { Flakes(count: rating.flakes) }
                    Text(name).font(.subheadline.weight(p.rating == nil ? .regular : .semibold)).foregroundStyle(p.rating == nil ? SnowTheme.C.ink3 : SnowTheme.C.ink)
                }
                Text(detail).font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(p.label), \(p.at)").accessibilityValue("\(name). \(detail.spoken)")
    }
}

/// Label and value rows.
private struct DailyFacts<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View { VStack(alignment: .leading, spacing: SnowTheme.Space.m) { content() }.frame(maxWidth: .infinity, alignment: .leading) }
}

private struct DailyFact: View {
    let label: String, value: String, note: String?, spoken: String?, symbol: String?, tint: Color
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 116

    init(_ label: String, _ value: String, note: String? = nil, spoken: String? = nil, symbol: String? = nil, tint: Color = SnowTheme.C.ink) {
        self.label = label; self.value = value; self.note = note; self.spoken = spoken; self.symbol = symbol; self.tint = tint
    }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: SnowTheme.Space.m))
        layout {
            Text(label).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).frame(width: stacked ? nil : labelWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let symbol { Image(systemName: symbol).imageScale(.small) }
                    Text(value)
                }
                .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
                if let note { Text(note).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue([spoken ?? value.replacingOccurrences(of: "°F", with: " degrees").replacingOccurrences(of: "°", with: " degrees").spoken, note?.spoken].compactMap { $0 }.joined(separator: ", "))
    }
}
