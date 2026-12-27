import SwiftUI

/// Up to two storms among the mountains that pass the filters.
struct UpcomingStormsView: View {
    let storms: [Storm]
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        if storms.isEmpty {
            ContentUnavailableView("No big storms", systemImage: "cloud.snow",
                                   description: Text("No storm of 6\"+ shows up in the next week for these filters.").accessibilityLabel("No storm of 6 inches or more shows up in the next week for these filters."))
        } else {
            VStack(spacing: SnowTheme.Space.m) { ForEach(storms, id: \.start) { s in StormNotice(storm: s) { env.router.open(resort: $0) } } }
        }
    }
}
