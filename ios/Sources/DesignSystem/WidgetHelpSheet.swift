import SwiftUI

/// How to add the Home Screen widget (02 §4.2 footer row).
struct WidgetHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let steps: [LocalizedStringKey] = [
        "Touch and hold an empty spot on your Home Screen until the icons jiggle.",
        "Tap **Edit** in the top corner, then **Add Widget**. On iOS 17, tap the **+** instead.",
        "Search for **\(AppConfig.info("CFBundleDisplayName") ?? "Snow Forecast")** and choose Small or Medium.",
        "Tap **Add Widget**, then **Done**.",
        "To pick a mountain, touch and hold the widget and tap **Edit Widget**.",
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SnowTheme.Space.l) {
                    Text("See the next 7 days of snow at one mountain without opening the app.").font(.body).foregroundStyle(SnowTheme.C.ink2)
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.m) {
                            Text("\(i + 1)").font(SnowTheme.F.rowNumber).foregroundStyle(SnowTheme.C.accent).frame(minWidth: 24)
                            Text(step).font(.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    SourceNote(text: "The widget updates about every 3 hours. Tap it to open that mountain's forecast.")
                }
                .padding(SnowTheme.Space.l)
            }
            .background(SnowTheme.C.canvas)
            .navigationTitle("Add the widget").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
