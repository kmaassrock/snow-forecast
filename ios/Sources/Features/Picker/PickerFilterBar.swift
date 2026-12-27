import SwiftUI

enum PickerRegion: Hashable { case all, favorites, state(String) }

enum PickerSort: String, CaseIterable {
    case name, snow, drive
    var label: String { switch self { case .name: "A–Z"; case .snow: "Most snow"; case .drive: "Closest" } }
    var symbol: String { switch self { case .name: "textformat"; case .snow: "snowflake"; case .drive: "car.fill" } }
}

/// States on one line, passes and the sort menu on the next. Both scroll sideways; the bar itself never moves.
struct PickerFilterBar: View {
    @Binding var region: PickerRegion
    @Binding var pass: PassID?
    @Binding var sort: PickerSort
    let states: [(state: StateName, count: Int)], total: Int, sorts: [PickerSort]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                line {
                    FilterChip(title: "All \(total)", isOn: region == .all) { region = .all }.id(PickerRegion.all)
                        .accessibilityLabel("All, \(total) mountains")
                    FilterChip(title: "Favorites", symbol: "star.fill", isOn: region == .favorites) { region = .favorites }.id(PickerRegion.favorites)
                    ForEach(states, id: \.state.code) { s, count in
                        FilterChip(title: "\(s.name) \(count)", isOn: region == .state(s.code)) { region = .state(s.code) }.id(PickerRegion.state(s.code))
                            .accessibilityLabel("\(s.name), \(count) mountain\(count == 1 ? "" : "s")")
                    }
                }
                .onChange(of: region) { _, now in withAnimation(.snappy(duration: 0.2)) { scroll.scrollTo(now) } }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("State")
            line {
                FilterChip(title: "Any pass", isOn: pass == nil) { pass = nil }
                ForEach(PassID.allCases, id: \.self) { p in FilterChip(title: p.label, isOn: pass == p) { pass = p }.accessibilityLabel("\(p.label) Pass") }
                if sorts.count > 1 {
                    Divider().frame(height: 20)
                    FilterMenu(title: sort.label, symbol: "arrow.up.arrow.down", isOn: sort != .name) {
                        Picker("Sort", selection: $sort) { ForEach(sorts, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) } }.pickerStyle(.inline)
                    }
                    .accessibilityLabel("Sort by \(sort.label)")
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Pass and sort")
        }
        .background(SnowTheme.C.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(SnowTheme.C.hairline).frame(height: 0.5) }
        .sensoryFeedback(.selection, trigger: region)
        .sensoryFeedback(.selection, trigger: pass)
        .sensoryFeedback(.selection, trigger: sort)
    }
    private func line(@ViewBuilder _ chips: () -> some View) -> some View {
        ScrollView(.horizontal) { HStack(spacing: SnowTheme.Space.s) { chips() }.padding(.horizontal, SnowTheme.Space.l) }.scrollIndicators(.hidden)
    }
}
