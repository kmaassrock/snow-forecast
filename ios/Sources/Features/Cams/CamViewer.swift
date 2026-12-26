import SwiftUI

/// One mountain's cams, or every snow stake, one to a page on black (app.js openCamViewer).
struct CamViewer: View {
    let resortID: String
    let index: Int

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items: [CamsItem] = []
    @State private var at = 0
    @State private var token = 0                                 // goes up once a minute and reloads the pages that are alive
    @State private var loadedAt: [Int: Date] = [:]
    @State private var failed: Set<Int> = []
    @State private var opened = Date.now
    @State private var lastReload = Date.now

    private var isStakes: Bool { resortID == CamsList.stakesID }
    private var current: CamsItem? { items.indices.contains(at) ? items[at] : nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            if items.isEmpty {
                ContentUnavailableView("No cams here", systemImage: "video.slash").foregroundStyle(.white)
            } else {
                TabView(selection: $at) { ForEach(items) { page($0).tag($0.index) } }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                footer
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .onAppear {
            guard items.isEmpty else { return }
            items = CamsList.items(resortID, env.catalog, favorites: env.settings.favorites)
            at = min(max(0, index), max(0, items.count - 1))
        }
        // Pages further than one away are gone, and so is what they knew.
        .onChange(of: at) { _, i in
            loadedAt = loadedAt.filter { abs($0.key - i) <= 1 }
            failed = failed.filter { abs($0 - i) <= 1 }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if Date.now.timeIntervalSince(lastReload) >= 60 { reload() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { reload() }
            }
        }
    }

    private func reload() { lastReload = .now; token += 1 }
    private func step(_ n: Int) {
        let next = min(max(0, at + n), items.count - 1)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { at = next }
    }

    // MARK: Pages

    /// Only the shown cam and its neighbors load, so a swipe lands on a picture.
    @ViewBuilder private func page(_ item: CamsItem) -> some View {
        let i = item.index
        if abs(i - at) <= 1, let url = CamsList.url(item.cam, every: 60, now: opened) {
            ZoomableImageView(url: url, reloadToken: token) { ok in
                if ok { loadedAt[i] = .now; failed.remove(i) } else { failed.insert(i) }
            }
            .overlay {
                if loadedAt[i] == nil {
                    if failed.contains(i) {
                        Text("This cam isn't sending a picture right now.").font(.body).multilineTextAlignment(.center).padding(SnowTheme.Space.xl)
                    } else { ProgressView().tint(.white) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isStakes ? "\(item.resortName) snow stake" : "\(item.cam.name) webcam")
            .accessibilityValue(loadedAt[i] != nil ? "" : failed.contains(i) ? "Isn't sending a picture right now" : "Loading")
            .accessibilityAddTraits(.isImage)
        } else { Color.clear }
    }

    // MARK: Around the picture

    private var header: some View {
        HStack(spacing: SnowTheme.Space.xs) {
            Button { dismiss() } label: { Text("Close").font(.body.weight(.semibold)).frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget).contentShape(Rectangle()) }
            Spacer(minLength: SnowTheme.Space.s)
            if items.count > 1 {
                arrow("chevron.left", "Previous cam", -1).disabled(at == 0)
                Text("\(at + 1) of \(items.count)").font(.subheadline).monospacedDigit().contentTransition(.numericText())
                arrow("chevron.right", "Next cam", 1).disabled(at == items.count - 1)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, SnowTheme.Space.l)
        .contentShape(Rectangle())
        .simultaneousGesture(swipeDown)
    }
    private func arrow(_ symbol: String, _ label: String, _ n: Int) -> some View {
        Button { step(n) } label: { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: SnowTheme.minTarget, height: SnowTheme.minTarget).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }
    /// On the bars only: over the picture a downward drag pans a zoomed cam.
    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { if $0.translation.height > 80, abs($0.translation.width) < $0.translation.height { dismiss() } }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            if let item = current {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isStakes ? item.resortName : item.cam.name).font(.headline)
                    Text(loadedAt[at].map { "Loaded \(Self.clock($0)) · reloads every minute while open" } ?? "Reloads every minute while open")
                        .font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                }
                .accessibilityElement(children: .combine)
                FlowLayout(spacing: SnowTheme.Space.s) {
                    if let url = item.cam.lapse.flatMap({ URL(string: $0) }) { SafariLink(url: url) { capsule(item.cam.lapseLabel ?? "Timelapse", "play.fill") }.id(url) }
                    if let url = item.cam.live.flatMap({ URL(string: $0) }) { SafariLink(url: url) { capsule("Live view", "arrow.up.right") }.id(url) }
                    if isStakes {
                        // Closes this and the list under it: both hang off the router's sheet.
                        Button { env.router.open(resort: item.resortID) } label: { capsule("\(item.resortName) forecast", "snowflake") }.buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.l)
    }
    private func capsule(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, SnowTheme.Space.l).frame(minHeight: SnowTheme.minTarget)
            .background(.white.opacity(0.18), in: Capsule()).contentShape(Capsule())
    }

    private static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f.string(from: d)
    }
}
