import SwiftUI

/// Where to ski on a chosen day.
struct UpcomingPlanView: View {
    let feed: UpcomingFeed
    @Binding var pickedDay: DayKey?
    @Binding var showsTen: Bool
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let now = Date.now, days = ScoringEngine.planDays(feed, now: now, viewer: .current), today = String(WebMath.nowLocalHour(TimeZone.current.identifier, now: now).prefix(10))
        if let day = pickedDay.flatMap({ days.contains($0) ? $0 : nil }) ?? ScoringEngine.planDefaultDay(days, now: now, viewer: .current) {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                dayTiles(days, day, today)
                ranking(day, today)
            }
        } else {
            ContentUnavailableView("No days to plan yet", systemImage: "calendar", description: Text("The saved forecast doesn't reach today. Pull down to refresh."))
        }
    }

    // MARK: Days

    private func dayTiles(_ days: [DayKey], _ picked: DayKey, _ today: DayKey) -> some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { d in
                let isOn = d == picked
                Button { withAnimation(.snappy(duration: 0.2)) { pickedDay = d } } label: {
                    VStack(spacing: 2) {
                        Text(d == today ? "Today" : d == WebMath.addDays(today, 1) ? "Tmw" : Format.weekday(d)).font(.caption.weight(.medium))
                        Text(verbatim: "\(Int(d.suffix(2)) ?? 0)").font(SnowTheme.F.rowNumber).monospacedDigit()
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(isOn ? SnowTheme.C.onAccent : SnowTheme.C.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(isOn ? SnowTheme.C.accent : SnowTheme.C.surface, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
                    .overlay { if !isOn { RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous).strokeBorder(SnowTheme.C.hairline, lineWidth: 1) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Format.fullDay(d)).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.selection, trigger: picked)
    }

    // MARK: Ranking

    private func ranking(_ day: DayKey, _ today: DayKey) -> some View {
        let drive = env.settings.drive
        let rows = ScoringEngine.planRows(on: day, feed: feed, catalog: env.catalog, seasons: env.overview.seasons, pass: env.router.passFilter, drive: drive)
        let isDry = rows.first.map { $0.by9 + $0.day < 1 } ?? false, shown = Array(rows.prefix(showsTen ? 10 : 5).enumerated())
        return Card(title: "Where to ski \(UpcomingText.onDay(day, today: today))") {
            if isDry {
                Text("Little or no new snow forecast that day, so the \(drive == nil ? "deepest bases" : "closest mountains") come first.")
                    .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            }
            if rows.isEmpty {
                Text("No open mountains match this pass.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            } else {
                VStack(spacing: 0) {
                    ForEach(shown, id: \.element.resort.id) { i, row in
                        if i > 0 { Divider().overlay(SnowTheme.C.hairline) }
                        UpcomingPlanRow(rank: i + 1, row: row, day: day)
                    }
                }
            }
            if rows.count > 5 {
                Button(showsTen ? "Show top 5" : "Show top 10") { withAnimation(.snappy(duration: 0.25)) { showsTen.toggle() } }
                    .font(SnowTheme.F.body.weight(.semibold)).tint(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget)
            }
            VStack(alignment: .leading, spacing: 0) {
                SourceNote(text: "How it's ranked: snow by 9 am plus half the daytime snow\(drive == nil ? "" : "; every hour of driving past 2 hours counts as 2\" less"). Likely wind holds count against a mountain.")
                if drive == nil {
                    Button("Set your location to count drive time", systemImage: "location") { env.router.sheet = .location }
                        .font(SnowTheme.F.label.weight(.semibold)).tint(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget)
                }
            }
        }
    }
}

private struct UpcomingPlanRow: View {
    let rank: Int, row: PlanRow, day: DayKey
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let r = row.resort, passes = env.catalog.passes(for: r.id), isFavorite = env.settings.isFavorite(r.id), big = typeSize.isAccessibilitySize
        let season = ScoringEngine.season(r.id, today: day, env.overview.seasons)?.short ?? ""
        let note = season.hasPrefix("Opens") || season.hasPrefix("Opening TBA") ? season : nil
        let detail = [r.state, row.driveSeconds.map(Format.drive)].compactMap { $0 }.joined(separator: " · ")
        let daytime = (row.day >= 0.05 ? "+" : "") + Format.inches(row.day)
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.xs)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        Button { env.router.open(resort: r.id) } label: {
            layout {
                HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                    Text("\(rank)").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).frame(minWidth: 18, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(r.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).multilineTextAlignment(.leading)
                            if isFavorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(SnowTheme.C.star) }
                        }
                        FlowLayout(spacing: 4) {
                            Text(detail).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                            ForEach(passes, id: \.self) { PassBadge(pass: $0) }
                        }
                        if let note { Text(note).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.warn) }
                        if let wind = row.wind { InfoChip(kind: .holds(likely: wind.likely), tip: "\(wind.label): model gusts to \(Int(WebMath.round(wind.gust))) mph during lift hours") }
                    }
                }
                if !big { Spacer(minLength: 0) }
                HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.m) {
                    number(Format.inches(row.by9), "by 9 am", SnowTheme.C.amountText(row.by9))
                    number(daytime, "daytime", SnowTheme.C.ink2)
                }
                .fixedSize()
            }
            .padding(.vertical, SnowTheme.Space.s)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(passes, isFavorite, detail, note))
        .accessibilityHint("Opens the forecast").accessibilityAddTraits(.isButton)
        .accessibilityAction { env.router.open(resort: r.id) }
    }
    private func number(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(color)
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
        }
    }
    private func spoken(_ passes: [PassID], _ isFavorite: Bool, _ detail: String, _ note: String?) -> String {
        let parts: [String?] = [
            "\(rank). \(row.resort.name)", isFavorite ? "Favorite" : nil, "\(Format.spokenInches(row.by9)) by 9 am", "\(Format.spokenInches(row.day)) more while lifts are open",
            row.wind?.label, detail.spoken, note?.spoken, passes.isEmpty ? nil : passes.map { "\($0.label) Pass" }.joined(separator: ", ")]
        return parts.compactMap { $0 }.joined(separator: ". ")
    }
}
