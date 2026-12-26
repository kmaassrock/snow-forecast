import SwiftUI

/// Two or three mountains side by side (app.js renderCompare), always at mid-mountain.
struct CompareScreen: View {
    private struct Slot: Identifiable { let id: Int }            // an index into settings.compare; one past the end adds

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var store = FavoritesForecastStore()
    @State private var picking: Slot?

    private var resorts: [Resort] { env.settings.compare.compactMap { env.catalog.byID[$0] } }

    var body: some View {
        let info = resorts.map { CompareInfo($0, store.context($0, .mid), entry: env.overview.entry($0.id), drive: env.settings.drive?.times[$0.id], passes: env.catalog.passes(for: $0.id), now: store.now) }
        let stacked = typeSize.isAccessibilitySize
        ScrollView {
            LazyVStack(spacing: SnowTheme.Space.m, pinnedViews: stacked ? [] : .sectionHeaders) {
                Section {
                    VStack(spacing: SnowTheme.Space.m) {
                        if info.count < 3 { Button("Add a third", systemImage: "plus") { picking = Slot(id: info.count) }.buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: SnowTheme.minTarget) }
                        verdict(info)
                        Card(title: "Side by side", hint: "Mid-mountain forecast") {
                            CompareTable(info: info)
                            if env.settings.drive == nil {
                                Button("Set your location to see drive times", systemImage: "location") { env.router.sheet = .location }
                                    .font(SnowTheme.F.body.weight(.semibold)).frame(minHeight: SnowTheme.minTarget)
                            }
                            SourceNote(text: "Snow still to come, not counting what already fell. Season, depth and the last 48 hours come from resort reports and snow stations.", explainsEstimates: true)
                        }
                        if info.contains(where: \.isLoaded) {
                            Card(title: "Snow by day", hint: "One scale for every mountain") { CompareBars(info: info) }
                            Card(title: "Day by day", hint: "Highlighted = most snow that day") { CompareDayGrid(info: info) }
                            FavoritesLegend()
                        }
                    }
                    .padding(.horizontal, SnowTheme.Space.l)
                } header: {
                    CompareSlots(resorts: resorts) { picking = Slot(id: $0) } onRemove: { env.settings.compare.remove(at: $0) }
                }
            }
            .padding(.bottom, SnowTheme.Space.l)
        }
        .background(SnowTheme.C.canvas)
        .navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
        .refreshable {
            async let feed: Void = env.overview.refresh(.force)
            async let forecasts: Void = store.refresh(resorts, .mid, from: env.services.forecasts)
            _ = await (feed, forecasts)
        }
        .task { await env.overview.refresh(.ifStale) }
        .task(id: env.settings.compare) { await store.keepFresh(resorts, .mid, from: env.services.forecasts) }
        .sheet(item: $picking) { slot in
            let others = env.settings.compare.enumerated().filter { $0.offset != slot.id }.map(\.element)
            MountainPickerSheet(title: "Compare mountain", exclude: Set(others)) { pick($0, into: slot.id) }
                .tint(SnowTheme.C.accent).preferredColorScheme(env.settings.appearance.colorScheme)
        }
    }

    // MARK: Mountains

    private func pick(_ r: Resort, into slot: Int) {
        var ids = env.settings.compare
        guard !ids.enumerated().contains(where: { $0.offset != slot && $0.element == r.id }) else { return }
        if slot < ids.count { ids[slot] = r.id } else if ids.count < 3 { ids.append(r.id) }
        env.settings.compare = ids
        picking = nil
    }

    // MARK: Verdict

    @ViewBuilder private func verdict(_ info: [CompareInfo]) -> some View {
        if info.count > 1, info.allSatisfy(\.isLoaded) {
            let v = CompareVerdict(info)
            NoticeRow(symbol: v.hasWinner ? "trophy.fill" : "equal.circle.fill", text: v.text, tone: v.hasWinner ? .good : .neutral)
        } else {
            let failed = info.filter { !$0.isLoaded && store.hasFailed($0.resort, .mid) }.map(\.resort.name)
            if failed.isEmpty { NoticeRow(symbol: "clock", "Loading forecasts…") } else {
                NoticeRow(symbol: "wifi.exclamationmark", "Couldn't load the forecast for \(failed.joined(separator: " and ")). Pull down to try again.", tone: .danger)
            }
        }
    }
}

/// The slots are the column headers too, so they line up with the columns inside the cards and stay up while scrolling.
struct CompareSlots: View {
    let resorts: [Resort]
    let onChange: (Int) -> Void, onRemove: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        layout { ForEach(Array(resorts.enumerated()), id: \.element.id) { i, r in slot(i, r) } }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SnowTheme.Space.xxl).padding(.vertical, SnowTheme.Space.m)
            .background(SnowTheme.C.canvas)
    }
    private func slot(_ i: Int, _ r: Resort) -> some View {
        let shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous)
        return Button { onChange(i) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).multilineTextAlignment(.leading)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3).minimumScaleFactor(0.75)
                HStack(spacing: 4) { Text(r.state); Image(systemName: "chevron.down").imageScale(.small) }.font(.caption).foregroundStyle(SnowTheme.C.ink2)
            }
            .padding(SnowTheme.Space.s)
            .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, maxHeight: .infinity, alignment: .topLeading)
            .background(SnowTheme.C.surface, in: shape)
            .overlay { shape.strokeBorder(SnowTheme.C.hairline, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mountain \(i + 1), \(r.name). Change")
        .overlay(alignment: .topTrailing) {
            if resorts.count > 2 {
                Button { onRemove(i) } label: {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(SnowTheme.C.surface, SnowTheme.C.ink2)
                        .frame(width: SnowTheme.minTarget, height: SnowTheme.minTarget).contentShape(Circle())
                }
                .buttonStyle(.plain).offset(x: 16, y: -16)       // centered near the corner, clear of the name
                .accessibilityLabel("Remove \(r.name)")
            }
        }
    }
}
