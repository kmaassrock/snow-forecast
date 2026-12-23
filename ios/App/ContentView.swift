import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var router: Router

    var body: some View {
        TabView(selection: $router.tab) {
            ForecastTab()
                .tag(0)
                .tabItem { Label("Forecast", systemImage: "snowflake") }
            NearbyView()
                .tag(1)
                .tabItem { Label("Nearby", systemImage: "location") }
            TrackView()
                .tag(3)
                .tabItem { Label("Track", systemImage: "figure.snowboarding") }
            AlertsView()
                .tag(2)
                .tabItem { Label("Alerts", systemImage: "bell") }
        }
    }
}
