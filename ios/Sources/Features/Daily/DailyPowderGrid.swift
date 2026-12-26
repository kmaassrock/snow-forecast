import SwiftUI

/// First chair, midday and afternoon for each day. Past days come first, dimmed; the grid opens at today.
struct DailyPowderGrid: View {
    let context: MountainContext
    let open: (DayKey) -> Void
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 36
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 38
    @ScaledMetric(relativeTo: .caption) private var headHeight: CGFloat = 42
    private static let periods = [("First chair", "9 am"), ("Midday", "noon"), ("Afternoon", "3 pm")]

    var body: some View {
        let today = context.forecast.todayStr, days = Array(context.forecast.days.prefix((context.todayIndex ?? 0) + 15))
        Card(title: "Powder rating", hint: "Fresh snow by time of day. Tap a day for details.") {
            HStack(alignment: .top, spacing: SnowTheme.Space.s) {
                labels
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) { ForEach(days) { column($0, today: today).id($0.date) } }
                    }
                    .onAppear { scroller.scrollTo(today, anchor: .leading) }
                    .onChange(of: today) { _, day in scroller.scrollTo(day, anchor: .leading) }
                }
                .id("\(context.resort.id) \(context.forecast.elevation.rawValue)")      // another mountain or elevation starts at today again
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            SourceNote(text: "Fresh, untracked snow at each time: everything since 4 pm by first chair; by midday and afternoon earlier snow counts for less because it gets skied off. Drier snow rates higher; wind and rain rate lower."
                       + (days.contains { $0.date < today } ? " Dimmed days are past: model estimates, not measured." : ""))
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(width: 1, height: headHeight)
            ForEach(Self.periods, id: \.0) { name, at in
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                    Text(at).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                }
                .lineLimit(1).minimumScaleFactor(0.8).frame(height: rowHeight)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)                               // every column says its own period names
    }

    @ViewBuilder private func column(_ d: DayForecast, today: DayKey) -> some View {
        let past = d.date < today, times = ScoringEngine.powderTimes(d)
        let cells = VStack(spacing: 0) {
            head(d.date, isToday: d.date == today).frame(height: headHeight)
            ForEach(times, id: \.key) { t in
                ZStack {
                    if let rating = t.rating { Flakes(count: rating.flakes) } else { Circle().strokeBorder(SnowTheme.C.ink3.opacity(0.6), lineWidth: 1).frame(width: 6, height: 6) }
                }
                .frame(width: columnWidth, height: rowHeight)
                .overlay(alignment: .top) { DailyHairline() }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DailyText.spokenDay(d.date, today: today) + (past ? ", past day, model estimate" : ""))
        .accessibilityValue(times.map { "\($0.label) \($0.rating?.label.lowercased() ?? "none")" }.joined(separator: ", "))
        if past { cells.opacity(0.5) } else {
            Button { open(d.date) } label: { cells }.buttonStyle(.plain).accessibilityHint("Opens day details")
        }
    }

    private func head(_ day: DayKey, isToday: Bool) -> some View {
        let weekend = DailyText.isWeekend(day)
        return VStack(spacing: 2) {
            Text(String(Format.weekday(day).prefix(weekend ? 2 : 1))).fontWeight(weekend ? .bold : .medium)
                .foregroundStyle(weekend ? SnowTheme.C.ink : SnowTheme.C.ink2)
            Text("\(Int(day.suffix(2)) ?? 0)").monospacedDigit().fontWeight(isToday ? .bold : .regular)
                .foregroundStyle(isToday ? SnowTheme.C.onAccent : SnowTheme.C.ink3)
                .padding(.horizontal, isToday ? 5 : 0)
                .background { if isToday { Capsule().fill(SnowTheme.C.accent) } }
        }
        .font(SnowTheme.F.caption)
        .frame(width: columnWidth)
    }
}
