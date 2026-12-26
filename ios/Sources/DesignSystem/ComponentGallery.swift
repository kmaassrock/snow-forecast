#if DEBUG
import Charts
import SwiftUI

/// Every component with made-up values, in light, dark and AX5: launch with -gallery.
struct ComponentGallery: View {
    @State private var dark = false
    @State private var huge = false
    @State private var day: DayKey? = "2026-12-26"
    @State private var hour: Int?
    @State private var elevation = Elevation.mid
    @State private var toast: String?
    @State private var toasts = 0
    @State private var showsHelp = false

    private static let today = "2026-12-23"
    private static let bars: [StakeBars.Bar] = zip([2.0, 0, 5, 7, 9.4, 14, 3, 0.4, 0, 1, 6.2, 2], 0...).map { v, i in
        StakeBars.Bar(date: WebMath.addDays("2026-12-21", i), inches: v, fell: i == 2 ? 2 : 0, type: ["t-wet", "t-med", "t-light", "t-dry"][i % 4],
                      flakes: v >= 6 ? 3 : v >= 2 ? 1 : 0, measured: i < 2, flags: i == 5 ? ["wind"] : i == 6 ? ["mix"] : [])
    }
    private static let storm = Storm(start: "2026-12-25", end: "2026-12-27", today: today,
                                     hits: ["wolf-creek", "purgatory", "vail", "breckenridge", "keystone", "telluride"].enumerated().map { Storm.Hit(id: $1, total: 18 - Double($0) * 2, start: "2026-12-25", end: "2026-12-27") })
    private static let chips: [InfoChip.Kind] = [.holds(likely: true), .holds(likely: false), .rain("Rain below 9,500′"), .mix("Mix"), .gusts("Gusts 45+"), .trend(up: true, amount: "40%"),
        .trend(up: false, amount: "30%"), .agreement(agree: 6, total: 7), .agreement(agree: 4, total: 7), .agreement(agree: 1, total: 7), .bluebird, .sunny, .flatLight, .busy, .packed]

    var body: some View {
        ScrollView {
            VStack(spacing: SnowTheme.Space.m) {
                MountainHeroBackground(elevation: elevation).frame(height: 220)
                    .overlay { Picker("Elevation", selection: $elevation) { ForEach(Elevation.allCases, id: \.self) { Text($0.rawValue.capitalized) } }.pickerStyle(.segmented).padding() }
                VStack(spacing: SnowTheme.Space.m) {
                    HStack { Toggle("Dark", isOn: $dark); Toggle("AX5", isOn: $huge) }
                    Card(title: "Stake bars", hint: "Tap or slide") { Button("Radar") {} } content: {
                        let b = Self.bars.first { $0.date == day }
                        ScrubReadout(lead: b.map { Format.dayAndDate($0.date) } ?? "", detail: b.map { Format.inches($0.inches) } ?? "") {}
                        StakeBars(bars: Self.bars, today: Self.today, selection: $day, animatesIn: true)
                        StakeBars(bars: Self.bars, today: Self.today, height: 32, compact: true).frame(width: 84)
                    }
                    Card(title: "Chips") { InfoChipRow(items: Self.chips.map { InfoChip.Item(kind: $0, tip: "Touch and hold text") }) }
                    Card(title: "Tiles") {
                        StatGrid { StatTile(value: "4\"", label: "Last 24 hours", source: "Wolf Creek report, 6:10 AM"); StatTile(value: "Fri", label: "Best day", valueColor: SnowTheme.C.good); StatTile(value: "~41\"", label: "Snow depth") }
                        HStack { Flakes(count: 1); Flakes(count: 2); Flakes(count: 3); ForEach(PassID.allCases, id: \.self) { PassBadge(pass: $0) } }
                        FlowLayout { FilterChip(title: "Reset", symbol: "xmark") {}; FilterChip(title: "Ikon", isOn: true) {}; FilterMenu(title: "Colorado") { Text("Utah") } }
                    }
                    Card(title: "Chart scrub", hint: hour.map { "Hour \($0)" } ?? "Nothing picked") {
                        Chart(0..<24, id: \.self) { LineMark(x: .value("Hour", $0), y: .value("Inches", sin(Double($0) / 4) + 1)) }
                            .chartXScale(domain: 0...23).chartYScale(domain: 0...2).frame(height: 120).chartScrub($hour)
                    }
                    Card(title: "Rows") {
                        ResortRow(rank: 1, name: "Palisades Tahoe Olympic Valley", detail: "CA · 8,200′ · 1h 42m", value: "16\"", second: "9\" last 48h", valueColor: SnowTheme.C.powder, isFavorite: true, passes: [.ikon],
                                  note: "Opens Jan 3", bars: StakeBars(bars: Array(Self.bars.suffix(7)), today: Self.today, height: 32, compact: true))
                        NoticeRow(symbol: "star.fill", "Best day to ski: Fri Dec 26", tone: .good) {}
                        NoticeRow(symbol: "wifi.slash", "Saved forecast from Sun 4:10 PM, you're offline")
                        StormBanner(storm: Self.storm) {}
                        SourceNote(text: "Measured at Wolf Creek Summit.", explainsEstimates: true, link: ("Resort report", URL(string: "https://wolfcreekski.com")!))
                    }
                    StormNotice(storm: Self.storm) { _ in }
                    DisclosureCard(title: "Loads when opened", hint: "onFirstExpand runs once", onFirstExpand: { toasts += 1; toast = "First open" }) { Text("Content") }
                    Button("Widget help") { showsHelp = true }.buttonStyle(.bordered)
                }
                .padding(.horizontal, SnowTheme.Space.l)
            }
        }
        .background(SnowTheme.C.canvas)
        .dynamicTypeSize(huge ? .accessibility5 : .large)
        .snowToast($toast, serial: toasts, actions: [ToastAction(title: "Undo") {}])
        .sheet(isPresented: $showsHelp) { WidgetHelpSheet() }
        .preferredColorScheme(dark ? .dark : .light)
        .tint(SnowTheme.C.accent)
    }
}
#endif
