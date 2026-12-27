import SwiftUI

extension ForecastSection {
    var forecastTitle: String {
        switch self {
        case .summary: "Summary"; case .daily: "Daily"; case .hourly: "Hourly"; case .models: "Models"
        case .history: "History"; case .mountain: "Mountain"; case .about: "About"
        }
    }
}

/// Text only, with an underline that slides. Underlines are for places; capsules are for filters (02 §2.4).
struct ForecastSectionTabs: View {
    @Binding var section: ForecastSection
    var isStuck = false
    @Namespace private var line
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 20) { ForEach(Array(ForecastSection.allCases.enumerated()), id: \.element) { i, s in tab(s, i) } }
                    .padding(.horizontal, SnowTheme.Space.l)
            }
            .scrollIndicators(.hidden)
            .onChange(of: section) { _, s in withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { proxy.scrollTo(s, anchor: .center) } }
            .onAppear { proxy.scrollTo(section, anchor: .center) }
        }
        .background(SnowTheme.C.canvas)
        .overlay(alignment: .bottom) { if isStuck { SnowTheme.C.hairline.frame(height: 0.5) } }
        .sensoryFeedback(.selection, trigger: section)
    }

    private func tab(_ s: ForecastSection, _ i: Int) -> some View {
        let isOn = s == section
        return Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { section = s } } label: {
            Text(s.forecastTitle).font(.subheadline.weight(.semibold)).foregroundStyle(isOn ? SnowTheme.C.ink : SnowTheme.C.ink2)
                .fixedSize()
                .frame(minWidth: SnowTheme.minTarget, minHeight: SnowTheme.minTarget)
                .overlay(alignment: .bottom) {
                    if isOn { Capsule().fill(SnowTheme.C.accent).frame(height: 3).matchedGeometryEffect(id: "underline", in: line) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(s)
        .accessibilityValue("Tab, \(i + 1) of \(ForecastSection.allCases.count)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
