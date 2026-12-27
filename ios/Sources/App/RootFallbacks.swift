import SwiftUI
import UIKit

// Two destinations the contract names without an entry view in 03 §2.5. Both work as they are;
// if F1 or F7 build their own, change the one line in RootView that names each.

/// `.alertDetail`: every active weather alert for the open mountain (nws.js nwsAlertsHtml).
struct RootAlertDetail: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let resort = env.mountain.resort, alerts = env.extras.alerts
        NavigationStack {
            ScrollView {
                VStack(spacing: SnowTheme.Space.m) {
                    if alerts.isEmpty { ContentUnavailableView("No active alerts", systemImage: "checkmark.circle") }
                    ForEach(alerts) { alert($0, resort) }
                }
                .padding(SnowTheme.Space.l)
            }
            .background(SnowTheme.C.canvas)
            .navigationTitle("Weather alerts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func alert(_ a: WeatherAlert, _ r: Resort) -> some View {
        let color = SnowTheme.C.alert(a.kind), todo = Self.paragraphs(a.instruction)
        return VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Label(a.event, systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(color.ink).accessibilityAddTraits(.isHeader)
            Text(Self.when(a, r)).font(.subheadline.weight(.semibold))
            if !a.headline.isEmpty { Text(a.headline).font(.subheadline) }
            ForEach(Array(Self.paragraphs(a.description).enumerated()), id: \.offset) { Text($0.element).font(.subheadline) }
            if !todo.isEmpty {
                Text("What to do").font(.subheadline.weight(.bold))
                ForEach(Array(todo.enumerated()), id: \.offset) { Text($0.element).font(.subheadline) }
            }
            SourceNote(text: "From the National Weather Service\(a.sender.isEmpty ? "" : " (\(a.sender.replacingOccurrences(of: "NWS ", with: "")) office)").",
                       link: Self.link(a, r).map { ("Full alert at weather.gov", $0) })
        }
        .foregroundStyle(SnowTheme.C.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SnowTheme.Space.l)
        .background(color.fill, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous))
    }

    /// nwsAlertParas: hard line breaks undone, "* WHAT...Heavy snow." as "What: Heavy snow."
    static func paragraphs(_ text: String) -> [AttributedString] {
        text.replacingOccurrences(of: "\r", with: "").split(separator: /\n\s*\n/)
            .map { $0.replacing(/\s*\n\s*/) { _ in " " }.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.wholeMatch(of: /\.\.\..*\.\.\./) == nil }
            .map { p in
                guard let m = p.wholeMatch(of: /\*\s*([A-Z][A-Z \/]*?)\.\.\.\s*(.*)/) else { return AttributedString(p.replacing(/^\*\s*/) { _ in "" }) }
                var key = AttributedString(m.1.prefix(1) + m.1.dropFirst().lowercased() + ": ")
                key.inlinePresentationIntent = .stronglyEmphasized
                return key + AttributedString(String(m.2))
            }
    }
    /// nwsAlertWhen: "until Sat 5 AM", "Sat 5 AM to Sun 11 AM", "from 9 PM today", in the mountain's zone.
    static func when(_ a: WeatherAlert, _ r: Resort, now: Date = .now) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = r.timeZone
        func time(_ d: Date) -> String {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = r.timeZone
            f.dateFormat = calendar.component(.minute, from: d) == 0 ? "h a" : "h:mm a"
            let clock = f.string(from: d)
            if calendar.isDate(d, inSameDayAs: now) { return clock + " today" }
            f.dateFormat = d.timeIntervalSince(now) > 6 * 86_400 ? "MMM d" : "EEE"
            return f.string(from: d) + " " + clock
        }
        if let start = a.onset, start > now { return a.ends.map { "\(time(start)) to \(time($0))" } ?? "from \(time(start))" }
        return a.ends.map { "until \(time($0))" } ?? "in effect now"
    }
    /// The alert's own page, or the forecast page for the spot, which lists its alerts.
    static func link(_ a: WeatherAlert, _ r: Resort) -> URL? {
        if let u = URL(string: a.web), let host = u.host()?.lowercased(), host == "weather.gov" || host.hasSuffix(".weather.gov"), u.path().count > 1,
           var c = URLComponents(url: u, resolvingAgainstBaseURL: true) { c.scheme = "https"; return c.url }
        return URL(string: "https://forecast.weather.gov/MapClick.php?lat=\(WebMath.fixed(r.lat, 4))&lon=\(WebMath.fixed(r.lon, 4))")
    }
}

/// `.ntfyChannels`: the public alert channels (app.js renderAlerts, 02 §4.13).
struct RootNtfyChannels: View {
    @Environment(AppEnvironment.self) private var env
    @State private var query = ""

    private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    var body: some View {
        let c = env.catalog, regions = c.weekendRegions.filter { needle.isEmpty || "\(regionName($0)) weekend".lowercased().contains(needle) }
        let favorites = c.resorts.filter { env.settings.isFavorite($0.id) && matches($0) }
        let groups = c.states.map { s in (s, c.resorts.filter { $0.state == s.code && !env.settings.isFavorite($0.id) && matches($0) }) }.filter { !$0.1.isEmpty }
        List {
            if needle.isEmpty { howItWorks }
            if !regions.isEmpty {
                Section {
                    ForEach(regions, id: \.self) { id in
                        let topic = "\(c.alertTopicPrefix)-weekend-\(id)"
                        row(regionName(id), regionNote(id)) { channel("Open", topic, "weekend outlook for \(regionName(id))") }
                    }
                } header: { Text("Thursday weekend outlook") } footer: {
                    Text("Arrives Thursday evening, or Friday morning if the job runs late: the 5 mountains with the best Saturday and Sunday. On a quiet weekend it names the best bet and its base depth.")
                }
            }
            if !favorites.isEmpty { Section("Your favorites") { ForEach(favorites) { mountain($0) } } }
            ForEach(groups, id: \.0.id) { state, resorts in Section(state.name) { ForEach(resorts) { mountain($0) } } }
            if regions.isEmpty, favorites.isEmpty, groups.isEmpty { ContentUnavailableView("No mountains match", systemImage: "magnifyingglass") }
        }
        .searchable(text: $query, prompt: "Find a mountain")
        .navigationTitle("Public channels").navigationBarTitleDisplayMode(.inline)
    }

    private var howItWorks: some View {
        Section {
            Text("1. Get the free ntfy app. No account needed.")
            SafariLink(url: URL(string: "https://apps.apple.com/us/app/ntfy/id1625396347")!) { Label("ntfy on the App Store", systemImage: "arrow.down.app") }
            Text("2. Pick a mountain and one size: 4\"+ alerts on any day forecast to get 4 inches or more, 8\"+ and 12\"+ only on bigger days.")
                .accessibilityLabel("2. Pick a mountain and one size: 4, 8 or 12 inches or more in a day.")
            Text("3. Tap the size to open the channel, then subscribe. Or copy its name, tap + in the ntfy app and paste it.")
        } header: { Text("How it works") } footer: {
            Text("Alerts go out once an evening, from 5 PM Mountain time, and look at the next 3 ski days. Channels are public, so share them with friends.")
        }
        .font(.subheadline)
    }
    private func mountain(_ r: Resort) -> some View {
        row(r.name, r.region) {
            ForEach(env.catalog.alertTiers, id: \.self) { t in channel("\(t)\"+", "\(env.catalog.alertTopicPrefix)-\(r.id)-\(t)in", "\(t) inches or more at \(r.name)") }
        }
    }
    private func row(_ name: String, _ detail: String, @ViewBuilder channels: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
            Text(detail).font(.caption).foregroundStyle(SnowTheme.C.ink3)
            FlowLayout(spacing: SnowTheme.Space.m) { channels() }
        }
    }
    /// Tap opens the channel; the menu beside it copies the name.
    private func channel(_ title: String, _ topic: String, _ spoken: String) -> some View {
        HStack(spacing: 0) {
            SafariLink(url: URL(string: "https://ntfy.sh/\(topic)")!) {
                Text(title).font(.subheadline.weight(.semibold)).monospacedDigit().padding(.horizontal, SnowTheme.Space.s)
                    .frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
            .accessibilityLabel("Open channel, \(spoken)")
            Menu {
                Button("Copy channel name", systemImage: "doc.on.doc") { UIPasteboard.general.string = topic; env.router.toast = "Copied" }
                Text(topic)
            } label: { Image(systemName: "ellipsis").frame(width: 32, height: SnowTheme.minTarget).contentShape(Rectangle()) }
                .accessibilityLabel("Channel name, \(spoken)")
        }
        .background(SnowTheme.C.surface2, in: Capsule())
    }

    private func matches(_ r: Resort) -> Bool {
        needle.isEmpty || "\(r.name) \(r.region) \(regionName(r.state))".lowercased().contains(needle)
    }
    private func regionName(_ id: String) -> String { id == "all" ? "All regions" : env.catalog.states.first { $0.code == id.uppercased() }?.name ?? id.uppercased() }
    /// A region with 5 mountains or fewer names them.
    private func regionNote(_ id: String) -> String {
        if id == "all" { return "Top 5 anywhere" }
        let names = env.catalog.resorts.filter { $0.state == id.uppercased() }.map(\.name)
        return names.count > 5 ? "Top 5 in the region" : names.joined(separator: ", ")
    }
}
