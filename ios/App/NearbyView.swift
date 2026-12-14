import CoreLocation
import SwiftUI

/// Mountains sorted by distance, with the next 7 days and tomorrow's snow. Without
/// location, they're sorted by name.
struct NearbyView: View {
    @EnvironmentObject private var router: Router
    @StateObject private var location = LocationModel()
    @State private var resorts: [Resort] = DataStore.bundledResorts
    @State private var upcoming: Upcoming? = DataStore.cachedUpcoming()
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if location.status == .notDetermined {
                    Section {
                        Button {
                            location.request()
                        } label: {
                            Label("Sort by distance from me", systemImage: "location.fill")
                        }
                    } footer: {
                        Text("Your location stays on your phone.")
                    }
                } else if location.status == .denied || location.status == .restricted {
                    Section {
                        Text("Location is off, so mountains are sorted by name. You can turn it on in Settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(sorted) { item in
                        Button { router.openResort(item.resort.id) } label: { row(item) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(location.here == nil ? "Mountains" : "Nearby")
            .searchable(text: $search, prompt: "Find a mountain")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private struct Item: Identifiable {
        let resort: Resort
        let miles: Double?
        var id: String { resort.id }
    }

    private var sorted: [Item] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let items = resorts
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.region.lowercased().contains(q) }
            .map { r in
                Item(resort: r, miles: location.here.map {
                    $0.distance(from: CLLocation(latitude: r.lat, longitude: r.lon)) / 1609.344
                })
            }
        if location.here != nil { return items.sorted { ($0.miles ?? 0) < ($1.miles ?? 0) } }
        return items.sorted { $0.resort.name < $1.resort.name }
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        let f = upcoming?.resorts[item.resort.id]
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.resort.name).font(.body.weight(.semibold))
                Text(subtitle(item)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.inches(f?.next7)).font(.title3.weight(.bold))
                    .foregroundStyle((f?.next7 ?? 0) >= 6 ? Color.purple : Color.primary)
                Text("next 7 days").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ item: Item) -> String {
        var parts = [item.resort.region]
        if let m = item.miles { parts.append("\(Int(m.rounded())) mi") }
        if let t = upcoming?.resorts[item.resort.id]?.tomorrow, t.snow >= 0.5 {
            parts.append("\(Format.inches(t.snow)) tomorrow")
        }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        async let list = DataStore.resorts()
        async let up = DataStore.upcoming()
        let (l, u) = await (list, up)
        if !l.isEmpty { resorts = l }
        if let u { upcoming = u }
    }
}

@MainActor
final class LocationModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var status: CLAuthorizationStatus
    @Published var here: CLLocation?
    private let manager = CLLocationManager()

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if status == .authorizedWhenInUse || status == .authorizedAlways { manager.requestLocation() }
    }

    func request() { manager.requestWhenInUseAuthorization() }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            self.status = s
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.manager.requestLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.here = last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
