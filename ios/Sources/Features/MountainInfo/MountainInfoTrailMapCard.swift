import SwiftUI

/// The resort's own maps from skimap.org, or OpenSkiMap's live one (app.js showTrailMap).
struct MountainInfoTrailMapCard: View {
    let resort: Resort
    @Environment(AppEnvironment.self) private var env
    @State private var feed: TrailMapsFeed?
    @State private var asked = false
    @State private var index = 0
    @State private var attempt = 0
    @State private var didFail = false
    @State private var isViewing = false

    private var maps: [TrailMapsFeed.Map] { (feed?.resorts[resort.id]?.maps ?? []).filter { URL(string: $0.img) != nil && $0.w > 0 && $0.h > 0 } }

    var body: some View {
        @Bindable var settings = env.settings
        let maps = maps
        Card(title: "Trail map") {
            if maps.isEmpty, !asked {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            } else {
                if !maps.isEmpty {
                    Picker("Map type", selection: $settings.liveTrailMap) { Text("Resort map").tag(false); Text("Interactive").tag(true) }
                        .pickerStyle(.segmented)
                        .sensoryFeedback(.selection, trigger: settings.liveTrailMap)
                }
                if maps.isEmpty || settings.liveTrailMap { interactive } else { published(maps, min(index, maps.count - 1)) }
            }
            if let site = resort.website.flatMap(URL.init(string:)) { MountainInfoLinkRow(title: "\(resort.name) website", url: site) }
        }
        .task {
            if let saved = await env.services.feeds.current(.trailMaps) { feed = saved.value }
            if let fresh = await env.services.feeds.load(.trailMaps, policy: .ifStale) { feed = fresh.value }
            if !Task.isCancelled { asked = true }
        }
        .fullScreenCover(isPresented: $isViewing) { MountainInfoTrailMapViewer(name: resort.name, maps: maps, index: $index) }
    }

    // MARK: Resort map

    @ViewBuilder private func published(_ maps: [TrailMapsFeed.Map], _ i: Int) -> some View {
        let map = maps[i]
        Button { index = i; isViewing = true } label: {
            AsyncImage(url: URL(string: map.img)) { stage in
                switch stage {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Label("Couldn't load the map", systemImage: "photo").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).onAppear { didFail = true }
                default: ProgressView()
                }
            }
            .id("\(map.id)-\(attempt)")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(map.w / map.h, contentMode: .fit)
            .background(SnowTheme.C.surface2)
            .clipShape(RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(.black.opacity(0.6), in: Circle()).padding(SnowTheme.Space.s)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.name(resort.name, maps, i))
        .accessibilityHint("Opens full screen, where you can zoom")
        .onChange(of: isViewing) { _, open in if !open, didFail { didFail = false; attempt += 1 } }     // another try for a picture that failed
        if maps.count > 1 { rail(maps, i) }
        SourceNote(text: "\(resort.name)'s \(String(map.year)) trail map\(maps.count > 1 ? "s: \(maps.count) areas, tap a picture to switch" : "").\(map.artist.map { $0.isEmpty ? "" : " Art by \($0)." } ?? "")",
                   link: URL(string: "https://skimap.org/skiareas/view/\(map.area)").map { ("From skimap.org", $0) })
    }
    private func rail(_ maps: [TrailMapsFeed.Map], _ i: Int) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: SnowTheme.Space.s) {
                ForEach(Array(maps.enumerated()), id: \.element.id) { n, map in
                    let shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous)
                    Button { index = n } label: {
                        AsyncImage(url: URL(string: map.img)) { $0.resizable().scaledToFill() } placeholder: { SnowTheme.C.surface2 }
                            .frame(width: max(44, 56 * map.w / map.h), height: 56).clipShape(shape)
                            .overlay { shape.strokeBorder(n == i ? SnowTheme.C.accent : SnowTheme.C.hairline, lineWidth: n == i ? 3 : 0.5) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Map \(n + 1) of \(maps.count)")
                    .accessibilityAddTraits(n == i ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: index)
    }
    static func name(_ resort: String, _ maps: [TrailMapsFeed.Map], _ i: Int) -> String {
        "\(resort) trail map\(maps.count > 1 ? " \(i + 1) of \(maps.count)" : ""), \(maps[i].year)"
    }

    // MARK: Interactive

    /// A drawing, not a live map: a web map inside a scroll view would trap the finger.
    @ViewBuilder private var interactive: some View {
        VStack(spacing: SnowTheme.Space.m) {
            MountainInfoRunsDrawing().frame(height: 120).accessibilityHidden(true)
            Button { env.router.sheet = .openSkiMap(resort) } label: {
                Label("Open interactive map", systemImage: "map.fill").font(SnowTheme.F.body.weight(.semibold))
                    .padding(.horizontal, SnowTheme.Space.l).frame(minHeight: SnowTheme.minTarget)
                    .foregroundStyle(SnowTheme.C.onAccent).background(SnowTheme.C.accent, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity).padding(SnowTheme.Space.l)
        .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
        SourceNote(text: "OpenSkiMap draws runs and lifts from OpenStreetMap: green easy, blue intermediate, black advanced.")
    }
}

/// Three runs and a lift down one peak, in the trail colors.
private struct MountainInfoRunsDrawing: View {
    var body: some View {
        Canvas { g, size in
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size.width / 2 + (x - 0.5) * size.height * 2, y: y * size.height) }
            let peak = Path { $0.addLines([p(0, 1), p(0.3, 0.42), p(0.36, 0.5), p(0.52, 0.06), p(0.68, 0.46), p(0.75, 0.38), p(1, 1)]); $0.closeSubpath() }
            g.fill(peak, with: .color(SnowTheme.C.surface))
            g.stroke(peak, with: .color(SnowTheme.C.hairline), lineWidth: 1)
            func run(_ from: CGPoint, _ to: CGPoint, _ a: CGPoint, _ b: CGPoint, _ color: Color) {
                g.stroke(Path { $0.move(to: from); $0.addCurve(to: to, control1: a, control2: b) }, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            run(p(0.52, 0.14), p(0.24, 0.94), p(0.38, 0.4), p(0.44, 0.7), SnowTheme.C.terrainBeginner)
            run(p(0.52, 0.14), p(0.46, 0.94), p(0.6, 0.4), p(0.4, 0.6), SnowTheme.C.terrainIntermediate)
            run(p(0.52, 0.14), p(0.7, 0.94), p(0.56, 0.5), p(0.72, 0.5), SnowTheme.C.terrainAdvanced)
            g.stroke(Path { $0.move(to: p(0.52, 0.14)); $0.addLine(to: p(0.86, 0.94)) }, with: .color(SnowTheme.C.ink3), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }
}

/// Full screen: pinch or double-tap to zoom, swipe between areas.
private struct MountainInfoTrailMapViewer: View {
    let name: String, maps: [TrailMapsFeed.Map]
    @Binding var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(maps.enumerated()), id: \.element.id) { i, map in
                    MountainInfoTrailMapPage(map: map, label: MountainInfoTrailMapCard.name(name, maps, i)).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: maps.count > 1 ? .always : .never))
            .background(.black)
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if maps.indices.contains(index), let url = URL(string: "https://skimap.org/skimaps/view/\(maps[index].id)") {
                        SafariLink(url: url) { Text("Open original") }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct MountainInfoTrailMapPage: View {
    private enum Phase { case loading, ready, failed }
    let map: TrailMapsFeed.Map, label: String
    @State private var phase = Phase.loading
    @State private var attempt = 0

    var body: some View {
        if let url = URL(string: map.img) {
            ZoomableImageView(url: url, reloadToken: attempt) { phase = $0 ? .ready : .failed }
                .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isImage)
                .overlay {
                    switch phase {
                    case .loading: ProgressView()
                    case .ready: EmptyView()
                    case .failed:
                        ContentUnavailableView { Label("Can't load the map", systemImage: "map") } description: { Text("Check your connection and try again.") } actions: {
                            Button("Try again") { phase = .loading; attempt += 1 }.buttonStyle(.bordered)
                        }
                    }
                }
        }
    }
}
