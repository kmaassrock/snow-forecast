import SwiftUI
import WidgetKit

@main
struct SnowWidgets: WidgetBundle { var body: some Widget { SnowWidget() } }

/// One mountain's next 7 days (02 §4.15). `kind` matches the old app's widget, so widgets already on a Home Screen keep working.
struct SnowWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SnowWidget", intent: PickResort.self, provider: SnowTimelineProvider()) { entry in
            WidgetSnowView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackdrop() }
                .widgetURL(DeepLink.appURL(resort: entry.snapshot.resortID))
        }
        .configurationDisplayName("Snow forecast")
        .description("New snow coming at one mountain.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
