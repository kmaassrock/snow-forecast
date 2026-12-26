import CoreLocation
import SwiftUI
import UIKit

/// Every mountain by straight-line distance, or by name without a location (ios/App/NearbyView.swift, 02 §4.12).
/// The location is used here and nowhere else: this screen makes no request that contains it.
struct NearbyScreen: View {
    private struct Item: Identifiable { let resort: Resort, miles: Double?; var id: String { resort.id } }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    @State private var location = NearbyLocationHelper()
    @State private var query = ""
    @State private var asked = false

    var body: some View {
        let snow = NearbySnow(env.overview.upcoming, env.catalog), items = items
        List {
            if query.isEmpty { permission }
            Section {
                ForEach(items) { item in Button { env.router.open(resort: item.id) } label: { row(item, snow) }.buttonStyle(.plain) }
            } footer: { if !items.isEmpty { Text(note) } }
            .listRowBackground(SnowTheme.C.surface)
        }
        .scrollContentBackground(.hidden).background(SnowTheme.C.canvas)
        .overlay { if items.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle(location.here == nil ? "Mountains" : "Nearby")
        .searchable(text: $query, prompt: "Find a mountain")
        .autocorrectionDisabled()
        .refreshable {
            async let place: Void = location.locate()
            await env.overview.refresh(.force)
            await place
        }
        .task {
            location.start()
            if env.overview.upcoming == nil { await env.overview.refresh(.ifStale) }
            asked = true
        }
        .task(id: location.isAllowed) { await location.locate() }     // also when it's switched on in Settings
    }

    // MARK: Permission

    @ViewBuilder private var permission: some View {
        switch location.status {
        case .notDetermined:
            Section {
                Button { Task { await location.ask() } } label: {
                    Label("Sort by distance from me", systemImage: "location.fill").font(.headline).foregroundStyle(SnowTheme.C.accent)
                        .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, alignment: .leading).contentShape(Rectangle())
                }
            } footer: { Text("Sorting happens on your iPhone. This list doesn't send your location anywhere.") }
            .listRowBackground(SnowTheme.C.surface)
        case .denied, .restricted:
            Section {
                Text("Location is off, so mountains are sorted by name.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                if location.status == .denied {                  // a restriction isn't this person's to change
                    Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                        .frame(minHeight: SnowTheme.minTarget)
                }
            }
            .listRowBackground(SnowTheme.C.surface)
        default:
            if location.failed, location.here == nil {
                Section {
                    Text("Your iPhone couldn't find where it is, so mountains are sorted by name.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                    Button("Try again") { Task { await location.locate() } }.frame(minHeight: SnowTheme.minTarget)
                }
                .listRowBackground(SnowTheme.C.surface)
            }
        }
    }

    // MARK: Rows

    private var items: [Item] {
        let words = ResortSearch.normalize(query).split(separator: " ").map(String.init), here = location.here?.coordinate
        let found = env.catalog.resorts.filter { words.isEmpty || ResortSearch.score($0, words: words, catalog: env.catalog) > 0 }
            .map { r in Item(resort: r, miles: here.map { SnowMath.distanceKm($0.latitude, $0.longitude, r.lat, r.lon) / 1.609344 }) }
        return found.sorted { a, b in
            if let x = a.miles, let y = b.miles, x != y { return x < y }
            return ResortSearch.byName(a.resort.name, b.resort.name)
        }
    }
    private func row(_ item: Item, _ snow: NearbySnow) -> some View {
        let week = snow.next7(item.id), tomorrow = snow.tomorrow(item.id)
        let detail = [item.resort.region, item.miles.map { "\(WebMath.grouped(WebMath.round($0))) mi" }, tomorrow.flatMap { $0 >= 0.5 ? "\(Format.inches($0)) tomorrow" : nil },
                      env.settings.drive?.times[item.id].map { "\(Format.drive($0)) drive" }].compactMap { $0 }.joined(separator: " · ")
        return ResortRow(rank: nil, name: item.resort.name, detail: detail, value: Format.inches(week), second: "next 7 days", valueColor: SnowTheme.C.amountText(week ?? 0))
    }
    private var note: String {
        if let made = ISOTime.date(env.overview.upcoming?.generated) {
            return "Snow forecasts from \(Format.age(made, now: .now))." + (location.here == nil ? "" : " Miles are in a straight line.")
        }
        return asked ? "Snow forecasts aren't available right now. Pull down to try again." : "Loading snow forecasts…"
    }
}

/// Holds the location on the phone. The Core Location manager isn't made until the screen appears.
@MainActor @Observable final class NearbyLocationHelper {
    private(set) var here: CLLocation?
    private(set) var failed = false
    private var service: LocationService?

    var status: CLAuthorizationStatus? { service?.status }
    var isAllowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    func start() { if service == nil { service = LocationService() } }
    func ask() async { await find() }                            // LocationService shows iOS's question first
    func locate() async {
        if isAllowed { await find() } else if status != nil { here = nil }
    }
    private func find() async {
        guard let service else { return }
        do { here = try await service.current(); failed = false } catch { failed = true }     // a failed retry keeps the last place
    }
}

/// Snow numbers for the lists here and in the picker. A forecast that doesn't cover today at the mountain counts as none.
struct NearbySnow {
    private var numbers: [String: (week: Double, tomorrow: Double?)] = [:]

    init(_ feed: UpcomingFeed?, _ catalog: Catalog, now: Date = .now) {
        guard let feed else { return }
        var todays: [String: DayKey] = [:]                       // one clock per time zone, not one per mountain
        for r in catalog.resorts {
            guard let e = feed.resorts[r.id], let days = e.days else { continue }
            let today = todays[r.tz] ?? String(WebMath.nowLocalHour(r.tz, now: now).prefix(10))
            todays[r.tz] = today
            guard days.contains(where: { $0.date == today }) else { continue }
            // The published total starts on the day it was made. After midnight, add up the days that are left.
            let left = SnowMath.sum(days.filter { $0.date >= today }.prefix(7).map(\.snow)), next = WebMath.addDays(today, 1)
            numbers[r.id] = ((e.todayStr ?? today) == today ? e.next7 ?? left : left, days.first { $0.date == next }?.snow)
        }
    }
    func next7(_ id: String) -> Double? { numbers[id]?.week }
    func tomorrow(_ id: String) -> Double? { numbers[id]?.tomorrow }
}
