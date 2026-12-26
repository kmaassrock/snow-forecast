import SwiftUI

enum AlertsSettings { static let anchor = "settings" }           // where More > Settings & privacy lands

struct AlertsChannelsSection: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        Section {
            AlertsLinkRow(title: "Public channels (ntfy)", symbol: "dot.radiowaves.left.and.right") { env.router.push(.ntfyChannels) }
        } footer: { Text("Evening powder alerts and a Thursday weekend outlook that anyone can follow, through the free ntfy app.") }
    }
}

struct AlertsAppearanceSection: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var settings = env.settings
        Section {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .id(AlertsSettings.anchor)                           // on the row: a List scrolls to rows, not to whole sections
            .sensoryFeedback(.selection, trigger: settings.appearance)
        } header: { AlertsHeader("Appearance") }
    }
}

struct AlertsAboutSection: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        Section {
            AlertsLinkRow(title: "Forecast scoreboard", symbol: "target") { env.router.push(.scoreboard(region: nil)) }
            AlertsLinkRow(title: "Home Screen widget", symbol: "square.grid.2x2", chevron: false) { env.router.sheet = .widgetHelp }
            SafariLink(url: AppConfig.siteURL.appendingPathComponent("privacy.html")) { AlertsRowLabel(title: "Privacy policy", symbol: "hand.raised", trailing: "arrow.up.right") }
            DisclosureGroup { AlertsCredits() } label: { Label("Data credits", systemImage: "text.quote").foregroundStyle(SnowTheme.C.ink) }
            LabeledContent { Text(verbatim: Self.version).monospacedDigit() } label: { Label("Version", systemImage: "info.circle").foregroundStyle(SnowTheme.C.ink) }
        } header: { AlertsHeader("About") }
    }
    /// "1.0.0 (12)"
    private static var version: String { "\(AppConfig.info("CFBundleShortVersionString") ?? "–") (\(AppConfig.info("CFBundleVersion") ?? "–"))" }
}

/// A row that goes somewhere inside the app.
private struct AlertsLinkRow: View {
    let title: String, symbol: String
    var chevron = true
    let action: () -> Void
    var body: some View {
        Button(action: action) { AlertsRowLabel(title: title, symbol: symbol, trailing: chevron ? "chevron.right" : nil) }.buttonStyle(.borderless)
    }
}

private struct AlertsRowLabel: View {
    let title: String, symbol: String, trailing: String?
    var body: some View {
        HStack {
            Label { Text(title).foregroundStyle(SnowTheme.C.ink) } icon: { Image(systemName: symbol).foregroundStyle(SnowTheme.C.accent) }
                .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing { Image(systemName: trailing).imageScale(.small).fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink3).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
    }
}

/// Everyone whose data the app draws, with the uses the app makes of it.
private struct AlertsCredits: View {
    private struct Credit: Identifiable { let name: String, use: String, url: String; var id: String { name } }
    private static let all = [
        Credit(name: "Open-Meteo", use: "Weather model forecasts, CC BY 4.0", url: "https://open-meteo.com/"),
        Credit(name: "USDA NRCS", use: "SNOTEL snow stations", url: "https://www.nrcs.usda.gov/"),
        Credit(name: "California DWR", use: "California snow sensors (CDEC)", url: "https://cdec.water.ca.gov/"),
        Credit(name: "Environment Canada", use: "Canadian weather stations", url: "https://weather.gc.ca/"),
        Credit(name: "Province of British Columbia", use: "British Columbia snow stations", url: "https://www2.gov.bc.ca/gov/content/environment/air-land-water/water/water-science-data/water-data-tools/snow-survey-data"),
        Credit(name: "NOAA Regional Climate Centers", use: "Daily snow readings (ACIS)", url: "https://www.rcc-acis.org/"),
        Credit(name: "National Weather Service", use: "Forecaster notes and weather alerts", url: "https://www.weather.gov/"),
        Credit(name: "Avalanche.org", use: "Avalanche danger", url: "https://avalanche.org/"),
        Credit(name: "RainViewer", use: "Radar", url: "https://www.rainviewer.com/"),
        Credit(name: "OpenStreetMap contributors", use: "Drive times and place names, ODbL", url: "https://www.openstreetmap.org/copyright"),
        Credit(name: "OpenSkiMap", use: "Ski runs and lifts", url: "https://openskimap.org/"),
        Credit(name: "Skimap.org", use: "Trail map archive", url: "https://skimap.org/"),
    ]
    var body: some View {
        ForEach(Self.all) { c in
            SafariLink(url: URL(string: c.url)!) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.accent)
                    Text(c.use).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
        }
        Text("Forecasts are computer model numbers, not a human forecaster's call.").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
    }
}
