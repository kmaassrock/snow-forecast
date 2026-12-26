import SwiftUI

/// Every mountain's snow stake, favorites first (app.js openStakes).
struct SnowStakesSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var opened: CamsItem?

    var body: some View {
        let stakes = CamsList.stakes(env.catalog, favorites: env.settings.favorites)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SnowTheme.Space.xl) {
                    if !stakes.favorites.isEmpty { group("Favorites", stakes.favorites) }
                    if !stakes.others.isEmpty { group(stakes.favorites.isEmpty ? "All mountains" : "Other mountains", stakes.others) }
                    SourceNote(text: "Pictures come straight from each mountain's camera and are never saved. A camera that isn't sending a picture is left out.")
                }
                .padding(SnowTheme.Space.l)
            }
            .background(SnowTheme.C.canvas)
            .navigationTitle("Snow stakes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // Over this sheet, not through the router, so closing a stake comes back to the list where it was.
        .fullScreenCover(item: $opened) { CamViewer(resortID: CamsList.stakesID, index: $0.index).environment(env) }
    }

    private func group(_ title: String, _ items: [CamsItem]) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            HStack(spacing: SnowTheme.Space.s) {
                Text(title).font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink)
                Text("\(items.count)").font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            CamsGrid(items: items, showsResort: true) { opened = $0 }
        }
    }
}
