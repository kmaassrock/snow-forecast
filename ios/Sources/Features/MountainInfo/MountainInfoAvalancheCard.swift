import SwiftUI

/// Avalanche danger from the center that covers the mountain (app.js loadAvalanche).
struct MountainInfoAvalancheCard: View {
    private enum Phase { case loading, zone(AvalancheZone), uncovered, failed }
    let resort: Resort
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase = Phase.loading
    @State private var attempt = 0

    /// Avalanche Canada isn't in the US zone map, and a border mountain must not borrow the nearest US rating.
    private var isAvalancheCanada: Bool { ["BC", "AB"].contains(resort.state) }

    var body: some View {
        Card(title: "Avalanche danger") {
            if isAvalancheCanada {
                MountainInfoHint("Avalanche Canada covers \(resort.name).")
                MountainInfoLinkRow(title: "Avalanche Canada forecast map", url: URL(string: "https://avalanche.ca/map")!)
                disclaimer
            } else {
                switch phase {
                case .loading: HStack(spacing: SnowTheme.Space.s) { ProgressView(); MountainInfoHint("Loading…") }.frame(minHeight: SnowTheme.minTarget)
                case .uncovered: MountainInfoHint("No avalanche forecast zone found near this resort.")
                case .failed:
                    MountainInfoHint("Avalanche danger is unavailable right now.")
                    Button("Try again") { phase = .loading; attempt += 1 }
                        .font(SnowTheme.F.body.weight(.semibold)).frame(minHeight: SnowTheme.minTarget)
                    MountainInfoLinkRow(title: "avalanche.org", url: URL(string: "https://avalanche.org/")!)
                case .zone(let z): zone(z)
                }
            }
        }
        .task(id: MountainInfoReload(isActive: scenePhase == .active, attempt: attempt)) { await load() }
    }

    private func load() async {
        guard !isAvalancheCanada, scenePhase == .active else { return }
        do {
            let found = try await env.services.avalanche.zone(resort)
            if !Task.isCancelled { phase = found.map(Phase.zone) ?? .uncovered }
        } catch { if !Task.isCancelled { phase = .failed } }         // an old rating is worse than none
    }

    @ViewBuilder private func zone(_ z: AvalancheZone) -> some View {
        let level = (1...5).contains(z.level) ? z.level : nil
        MountainInfoDangerScale(level: level)
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Text(level.map { "\($0) – \(MountainInfoDangerScale.names[$0 - 1])" } ?? (z.offSeason ? "Off season" : "No rating"))
                .font(.headline).monospacedDigit()
                .foregroundStyle(level.map { SnowTheme.C.avalancheInk[$0 - 1] } ?? SnowTheme.C.ink)
                .padding(.horizontal, SnowTheme.Space.m).padding(.vertical, 6)
                .background(level.map { SnowTheme.C.avalanche[$0 - 1] } ?? SnowTheme.C.surface2, in: Capsule())
                .overlay { Capsule().strokeBorder(SnowTheme.C.ink3, lineWidth: 0.5) }      // black on a dark card still has an edge
            VStack(alignment: .leading, spacing: 2) {
                if !z.name.isEmpty { Text(z.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink) }
                if !z.center.isEmpty { Text(z.center).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2) }
            }
        }
        .accessibilityElement(children: .combine)
        if let advice = z.advice {
            Text(advice).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).tint(SnowTheme.C.accent)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { env.router.sheet = .safari($0); return .handled })
        }
        if let link = z.link { MountainInfoLinkRow(title: "Full forecast", url: link) }
        disclaimer
    }
    private var disclaimer: some View { SourceNote(text: "Backcountry and sidecountry only; inbounds terrain is managed by ski patrol.") }
}

/// The North American scale: five numbered steps, today's at full height under a pointer. Its colors are never themed.
struct MountainInfoDangerScale: View {
    static let names = ["Low", "Moderate", "Considerable", "High", "Extreme"]
    let level: Int?

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(1...5, id: \.self) { step in
                let isOn = step == level, shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous)
                VStack(spacing: 3) {
                    if isOn { Image(systemName: "arrowtriangle.down.fill").font(.caption).foregroundStyle(SnowTheme.C.ink) }
                    Text("\(step)").font(.system(.callout, design: .rounded, weight: .bold))
                        .foregroundStyle(isOn ? SnowTheme.C.avalancheInk[step - 1] : SnowTheme.C.ink)
                        .frame(maxWidth: .infinity, minHeight: isOn ? 44 : 28)
                        .background(SnowTheme.C.avalanche[step - 1].opacity(isOn ? 1 : 0.4), in: shape)
                        .overlay { shape.strokeBorder(SnowTheme.C.ink3.opacity(isOn ? 1 : 0.4), lineWidth: 0.5) }
                }
            }
        }
        .frame(minHeight: 62, alignment: .bottom)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Avalanche danger scale")
        .accessibilityValue(level.map { "\($0) of 5, \(Self.names[$0 - 1])" } ?? "No level today")
    }
}
