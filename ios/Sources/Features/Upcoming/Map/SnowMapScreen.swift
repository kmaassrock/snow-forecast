import MapKit
import SwiftUI

/// Every mountain as a dot, sized and colored by snow, with live radar underneath. It follows the list's filters.
struct SnowMapScreen: View {
    let entries: [UpcomingListEntry]
    let hasNext24: Bool
    let filterKey: String                                        // a new filter moves the map to what's left
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player = RadarPlayer()
    @State private var selectedID: String?
    @State private var center: CLLocationCoordinate2D?
    @State private var isPanelOpen = false
    @State private var showsList = false
    @State private var topHeight: CGFloat = 0
    @State private var bottomHeight: CGFloat = 0

    private var window: StormWindow { env.settings.stormWindow == .next24 && !hasNext24 ? .next3 : env.settings.stormWindow }
    /// The radar runs only while the map can be seen.
    private var isLive: Bool {
        env.settings.radarOn && scenePhase == .active && env.router.tab == .upcoming && env.router.upcomingMode == .map && (env.router.paths[.upcoming] ?? []).isEmpty
    }

    var body: some View {
        let window = window, items = SnowMapItem.make(entries, window), routed = env.router.mapFocusResortID.flatMap { env.catalog.byID[$0] }
        SnowMapCanvas(player: player, items: items, selectedID: selectedID, fit: fit,
                      focus: routed.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } ?? center,
                      you: env.settings.drive.map { SIMD2($0.lat, $0.lon) },
                      insets: UIEdgeInsets(top: topHeight, left: 8, bottom: bottomHeight, right: 8),
                      onSelect: select, onFocused: focused)
            .overlay(alignment: .top) {
                windowPicker.padding(SnowTheme.Space.s)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: SnowTheme.Space.s) {
                    if let picked = entries.first(where: { $0.id == selectedID }) {
                        SnowMapDetailCard(entry: picked, window: window, hasNext24: hasNext24) { select(nil) }
                            .id(picked.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else {
                        SnowMapPanel(items: items, window: window, isOpen: $isPanelOpen, showsList: $showsList) { item in
                            center = item.coordinate
                            select(item.id)
                        }
                    }
                    RadarBar(player: player)
                }
                .padding(SnowTheme.Space.s)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
            }
            .clipped()
            .sheet(isPresented: $showsList) {
                SnowMapListSheet(items: items, window: window)
                    .tint(SnowTheme.C.accent).preferredColorScheme(env.settings.appearance.colorScheme)
            }
            .task(id: isLive) { if isLive { await player.keepFresh(from: env.services.radar, reduceMotion: reduceMotion) } }
            .task(id: RadarLoop(isOn: isLive && player.isPlaying, newest: player.frames.last)) { if isLive, player.isPlaying { await player.animate() } }
            .onChange(of: env.settings.radarOn) { _, isOn in if !isOn { player.turnOff() } }
    }
    private struct RadarLoop: Equatable { let isOn: Bool, newest: RadarFrame? }

    private var windowPicker: some View {
        let shown = StormWindow.allCases.filter { $0 != .next24 || hasNext24 }
        return Picker("Snow window", selection: Binding { window } set: { env.settings.stormWindow = $0 }) {
            ForEach(shown, id: \.self) { Text(UpcomingText.title($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .background(SnowTheme.C.surface.opacity(0.94), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.selection, trigger: window)
    }

    private func select(_ id: String?) { withAnimation(.snappy(duration: 0.25)) { selectedID = id } }
    private func focused() {
        if env.router.mapFocusResortID != nil {                  // Summary's Radar button: centered here, radar on
            env.router.mapFocusResortID = nil
            env.settings.radarOn = true
        }
        center = nil
    }

    /// The West, the East and Alaska are far apart, so the map opens on the one with the chosen mountain.
    private var fit: SnowMapFit {
        let home = Self.area(env.mountain.resort.state), near = entries.filter { Self.area($0.resort.state) == home }
        return SnowMapFit(key: filterKey, points: (near.isEmpty ? entries : near).map { SIMD2($0.resort.lat, $0.resort.lon) })
    }
    private static func area(_ state: String) -> Int { state == "AK" ? 0 : ["QC", "VT", "NH", "ME", "NY", "WV"].contains(state) ? 1 : 2 }
}

extension SnowMapItem {
    /// Snowiest first. The top 25 with an inch or more get labels, as far as they fit.
    static func make(_ entries: [UpcomingListEntry], _ window: StormWindow) -> [SnowMapItem] {
        let ranked = entries.map { (at: $0, inches: $0.entry.flatMap { UpcomingAnalyzer.amount($0, window) }) }
            .sorted { a, b in
                let x = a.inches ?? -1, y = b.inches ?? -1
                return x != y ? x > y : ResortSearch.byName(a.at.resort.name, b.at.resort.name)
            }
        return ranked.enumerated().map { i, row in
            let r = row.at.resort, text = UpcomingText.amount(row.at.entry, window)
            return SnowMapItem(id: r.id, name: r.name, state: r.state, lat: r.lat, lon: r.lon, value: row.inches, text: text,
                               spoken: "\(r.name), \(r.state). " + (row.inches == nil ? "No snow amount" : "\(text.spoken), \(UpcomingText.long(window))"),
                               order: i, isLabeled: i < 25 && (row.inches ?? 0) >= 0.95)
        }
    }
}

/// The only view that follows the radar frame by frame, so nothing else redraws twice a second.
private struct SnowMapCanvas: View {
    let player: RadarPlayer
    let items: [SnowMapItem], selectedID: String?, fit: SnowMapFit, focus: CLLocationCoordinate2D?, you: SIMD2<Double>?, insets: UIEdgeInsets
    let onSelect: (String?) -> Void, onFocused: () -> Void
    var body: some View {
        SnowMapView(items: items, selectedID: selectedID, fit: fit, focus: focus, you: you, radar: SnowMapRadar(frames: player.frames, index: player.index),
                    insets: insets, onSelect: onSelect, onFocused: onFocused, onRadarTile: { [player] in player.need($0) })
    }
}

// MARK: - Radar bar

private struct RadarBar: View {
    let player: RadarPlayer
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        let isOn = settings.radarOn, canPlay = isOn && player.frames.count > 1
        VStack(spacing: 0) {
            HStack(spacing: SnowTheme.Space.s) {
                Toggle("Radar", isOn: $settings.radarOn).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).fixedSize()
                    .accessibilityHint("Past 2 hours of rain and snow")
                if canPlay {
                    Button { player.togglePlaying() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.body)
                            .frame(width: SnowTheme.minTarget, height: SnowTheme.minTarget).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(SnowTheme.C.accent)
                    .accessibilityLabel(player.isPlaying ? "Pause radar" : "Play radar")
                }
                Spacer(minLength: 0)
                Text(status).font(canPlay ? SnowTheme.F.body.weight(.semibold) : SnowTheme.F.label).monospacedDigit()
                    .foregroundStyle(canPlay ? SnowTheme.C.ink : SnowTheme.C.ink2)
                    .multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(minHeight: SnowTheme.minTarget)
            if isOn {
                HStack(spacing: SnowTheme.Space.m) {
                    if canPlay {
                        Slider(value: Binding { Double(player.index) } set: { player.scrub(to: Int($0.rounded())) }, in: 0...Double(player.frames.count - 1), step: 1)
                            .frame(minHeight: SnowTheme.minTarget)
                            .accessibilityLabel("Radar time").accessibilityValue(player.timeText.spoken)
                    } else { Spacer(minLength: 0) }
                    if let site = URL(string: "https://www.rainviewer.com/") {
                        SafariLink(url: site) {
                            Text("Radar: RainViewer").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.accent).fixedSize()
                                .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, SnowTheme.Space.xs)
        .cardSurface()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    private var status: String {
        guard env.settings.radarOn else { return "Past 2 hours of rain and snow" }
        return switch player.phase { case .failed: "Radar unavailable right now"; case .ready: player.timeText; case .off, .loading: "Loading radar…" }
    }
}

// MARK: - Legend and the snowiest five

private struct SnowMapPanel: View {
    let items: [SnowMapItem], window: StormWindow
    @Binding var isOpen: Bool
    @Binding var showsList: Bool
    let onPick: (SnowMapItem) -> Void
    private static let scale: [(inches: Double, label: String)] = [(0.5, "Under 1\""), (2, "1–3\""), (4.5, "3–6\""), (9, "6–12\""), (15, "12\"+")]

    var body: some View {
        let top = Array(items.filter { ($0.value ?? 0) >= 0.95 }.prefix(5))
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Button { withAnimation(.easeInOut(duration: 0.25)) { isOpen.toggle() } } label: {
                HStack(spacing: SnowTheme.Space.s) {
                    Text(headline(top)).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(headline(top).spoken)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed").accessibilityHint("Map key and the snowiest mountains")
            if isOpen {
                ScrollView { details(top) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, SnowTheme.Space.m)
        .padding(.bottom, isOpen ? SnowTheme.Space.s : 0)
        .cardSurface()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    private func headline(_ top: [SnowMapItem]) -> String {
        if isOpen { return "Most snow, \(UpcomingText.long(window))" }
        return top.first.map { "Most snow: \($0.name) \($0.text)" } ?? "Map key"
    }

    private func details(_ top: [SnowMapItem]) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            if top.isEmpty {
                let verb = window == .past24 ? "got" : "gets"
                Text("No mountain shown \(verb) 1\" or more in the \(UpcomingText.long(window)).").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                    .accessibilityLabel("No mountain shown \(verb) 1 inch or more in the \(UpcomingText.long(window)).")
            }
            VStack(spacing: 0) {
                ForEach(top) { item in
                    Button { onPick(item) } label: { SnowMapItemRow(item: item) }.buttonStyle(.plain).accessibilityHint("Shows it on the map")
                }
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Self.scale, id: \.label) { step in
                    let r = UpcomingAnalyzer.dotRadius(step.inches)
                    VStack(spacing: 4) {
                        Circle().fill(SnowTheme.C.amount(step.inches)).frame(width: 2 * r, height: 2 * r)
                        Text(step.label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Map key. Bigger dots mean more snow: under 1 inch, 1 to 3, 3 to 6, 6 to 12, and 12 inches or more.")
            Text("Bigger dot, more snow. A hollow dot has no number." + (window == .past24 ? " ~ is the models' estimate, where there's no station." : ""))
                .font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            Button("Show as list", systemImage: "list.number") { showsList = true }
                .font(SnowTheme.F.body.weight(.semibold)).tint(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SnowMapItemRow: View {
    let item: SnowMapItem
    var body: some View {
        HStack(spacing: SnowTheme.Space.s) {
            Text("\(item.order + 1)").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).frame(minWidth: 22, alignment: .trailing)
            Text(item.name).font(SnowTheme.F.body.weight(.medium)).foregroundStyle(SnowTheme.C.ink)
            Text(item.state).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            Spacer(minLength: SnowTheme.Space.s)
            Text(item.text).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(SnowTheme.C.amountText(item.value ?? 0))
        }
        .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.order + 1). \(item.spoken)")
        .accessibilityAddTraits(.isButton)
    }
}

/// The map in words, for VoiceOver and anyone who would rather read.
private struct SnowMapListSheet: View {
    let items: [SnowMapItem], window: StormWindow
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(items) { item in
                Button { dismiss(); env.router.open(resort: item.id) } label: { SnowMapItemRow(item: item) }
                    .buttonStyle(.plain).listRowBackground(SnowTheme.C.surface).accessibilityHint("Opens the forecast")
            }
            .scrollContentBackground(.hidden).background(SnowTheme.C.canvas)
            .overlay { if items.isEmpty { ContentUnavailableView("No mountains match", systemImage: "line.3.horizontal.decrease.circle") } }
            .navigationTitle("Snow, \(UpcomingText.long(window))").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - The tapped mountain

private struct SnowMapDetailCard: View {
    let entry: UpcomingListEntry, window: StormWindow, hasNext24: Bool
    let onClose: () -> Void
    @Environment(AppEnvironment.self) private var env
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        let r = entry.resort, e = entry.entry, state = env.catalog.states.first { $0.code == r.state }?.name ?? r.state
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Capsule().fill(SnowTheme.C.hairline).frame(width: 36, height: 4).frame(maxWidth: .infinity).accessibilityHidden(true)
            HStack(alignment: .top, spacing: SnowTheme.Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.name).font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink)
                    Text([state, entry.driveSeconds.map { Format.drive($0) + " drive" }].compactMap { $0 }.joined(separator: " · "))
                        .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title2).symbolRenderingMode(.hierarchical).foregroundStyle(SnowTheme.C.ink3)
                        .frame(width: SnowTheme.minTarget, height: SnowTheme.minTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
                .padding(.top, -10).padding(.trailing, -10)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                let text = UpcomingText.amount(e, window)
                Text(text).font(SnowTheme.F.bigNumber).monospacedDigit().foregroundStyle(SnowTheme.C.amountText(e.flatMap { UpcomingAnalyzer.amount($0, window) } ?? 0))
                Text(UpcomingText.long(window)).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                Spacer(minLength: SnowTheme.Space.s)
                Button("Open forecast") { env.router.open(resort: r.id) }
                    .buttonStyle(.borderedProminent).foregroundStyle(SnowTheme.C.onAccent).frame(minHeight: SnowTheme.minTarget)
            }
            .accessibilityElement(children: .contain)
            HStack(spacing: SnowTheme.Space.xs) {
                ForEach(StormWindow.allCases.filter { $0 != .next24 || hasNext24 }, id: \.self) { w in
                    let text = UpcomingText.amount(e, w)
                    VStack(spacing: 2) {
                        Text(UpcomingText.title(w)).font(SnowTheme.F.caption).foregroundStyle(w == window ? SnowTheme.C.ink : SnowTheme.C.ink3).lineLimit(1).minimumScaleFactor(0.7)
                        Text(text).font(.system(.subheadline, design: .rounded, weight: w == window ? .bold : .medium)).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous))
                    .overlay { if w == window { RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous).strokeBorder(SnowTheme.C.ink3, lineWidth: 1) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(UpcomingText.long(w)): \(text == "–" ? "no number" : text.spoken)")
                }
            }
        }
        .padding(SnowTheme.Space.m)
        .cardSurface()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .offset(y: max(0, pull))
        .gesture(DragGesture(minimumDistance: 8).updating($pull) { v, y, _ in y = v.translation.height }
            .onEnded { if $0.translation.height > 50 || $0.predictedEndTranslation.height > 120 { onClose() } })
        .accessibilityAction(.escape, onClose)
    }
}
