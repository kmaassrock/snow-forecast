import SwiftUI

/// The day chips (02 §3.3): hazards first, always in this order. Everything that isn't a hazard or a change is neutral ink.
struct InfoChip: View {
    enum Kind: Hashable, Sendable {
        case holds(likely: Bool)
        case rain(String)                                        // "Rain below 9,500′", "Rain to the summit"
        case mix(String)                                         // "Mix", "Snow to rain", "Rain to snow"
        case gusts(String)                                       // "Gusts 45+", only without a hold
        case trend(up: Bool, amount: String)                     // "40%", "2.1×", "new"
        case agreement(agree: Int, total: Int)
        case bluebird, sunny, flatLight
        case busy, packed
    }
    struct Item: Hashable, Identifiable, Sendable { let kind: Kind; var tip: String?; var id: Kind { kind } }

    let kind: Kind
    /// The web's tooltip sentence, shown on touch and hold.
    var tip: String?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let tip { chip.contextMenu { Text(tip) } } else { chip }
    }

    private var chip: some View {
        let s = style, shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous)
        return HStack(spacing: 3) {
            if let symbol = s.symbol { Image(systemName: symbol).imageScale(.small) }
            Text(s.text).lineLimit(1)
        }
        .font(.caption.weight(s.heavy ? .bold : .semibold)).monospacedDigit()
        .foregroundStyle(s.ink)
        .padding(.horizontal, 6).padding(.vertical, 2).frame(minHeight: 22)
        .background(s.fill, in: shape)
        .overlay { if let line = s.line { shape.strokeBorder(line, style: StrokeStyle(lineWidth: 1, dash: s.dashed ? [3, 2] : [])) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint(tip?.spoken ?? "")
    }

    private struct Style { var symbol: String?, text: String, ink: Color, fill: Color, line: Color?, dashed = false, heavy = false }
    private var style: Style {
        let c = SnowTheme.C.self, strong = contrast == .increased, hairline = strong ? c.ink3 : c.hairline
        func tint(_ symbol: String, _ text: String, _ color: Color, line: Bool = false) -> Style {
            Style(symbol: symbol, text: text, ink: color, fill: strong ? c.surface : color.opacity(0.14), line: line || strong ? color : nil)
        }
        switch kind {
        case .holds(true): return tint("wind", "Holds likely", c.danger, line: true)
        case .holds(false): return tint("wind", "Holds possible", c.warn)
        case .rain(let text): return tint("drop.fill", text, c.rain)
        case .mix(let text): return tint("cloud.sleet.fill", text, c.rain)
        case .gusts(let text): return Style(symbol: "wind", text: text, ink: c.ink2, fill: c.surface2, line: hairline)
        case .trend(true, let amount): return tint("arrow.up.right", amount, c.good)
        case .trend(false, let amount): return tint("arrow.down.right", amount, c.danger)
        case .agreement(let agree, let total):
            let share = Double(agree) / Double(max(1, total)), text = "\(agree)/\(total) models"
            if share <= 0.34 { return Style(symbol: nil, text: text, ink: c.ink2, fill: .clear, line: c.ink3, dashed: true) }
            return share < 0.67 ? Style(symbol: nil, text: text, ink: c.ink2, fill: c.surface2, line: hairline) : Style(symbol: nil, text: text, ink: c.ink, fill: c.surface2, line: c.ink2)
        case .bluebird: return Style(symbol: "sun.max.fill", text: "Bluebird", ink: c.ink, fill: c.surface2, line: c.ink)
        case .sunny: return Style(symbol: "sun.max.fill", text: "Sunny", ink: c.ink2, fill: c.surface2, line: hairline)
        case .flatLight: return Style(symbol: "cloud.fog.fill", text: "Flat light", ink: c.ink2, fill: c.surface2, line: hairline)
        case .busy: return Style(symbol: "person.2.fill", text: "Busy", ink: c.ink2, fill: c.surface2, line: hairline)
        case .packed: return Style(symbol: "person.3.fill", text: "Packed", ink: c.ink, fill: c.surface2, line: c.ink, heavy: true)
        }
    }

    private var spoken: String {
        switch kind {
        case .holds(let likely): "Wind holds \(likely ? "likely" : "possible")"
        case .trend(_, "new"): "New in the forecast"
        case .trend(let up, let amount): amount.hasSuffix("×") ? "Forecast \(amount.dropLast()) times bigger" : "Forecast \(up ? "up" : "down") \(amount.dropLast()) percent"
        case .agreement(let agree, let total): "\(agree) of \(total) models agree"
        case .gusts: "Gusts to 45 miles per hour or more"
        case .busy: "Likely busy"
        case .packed: "Likely packed"
        default: style.text.spoken
        }
    }
}

extension InfoChip {
    /// Every chip a forecast day earns, in fixed order.
    static func items(for d: DayForecast, _ c: MountainContext, trend feed: ForecastTrendFeed? = nil) -> [Item] {
        var out: [Item] = []
        let hold = ScoringEngine.windHold(liftGust: d.liftGust ?? d.gust), flags = ScoringEngine.flags(d)
        func mph(_ v: Double) -> String { "\(Int(WebMath.round(v))) mph" }
        if let hold { out.append(Item(kind: .holds(likely: hold.likely), tip: "\(hold.label): gusts to \(mph(hold.gust)) during lift hours")) }
        if let line = ScoringEngine.rainLine(d, c.resort) {
            let level = d.snowLevel.map { Format.feet(meters: WebMath.round($0 / 100) * 100 / 3.28084) }
            out.append(Item(kind: .rain(line.text), tip: level.map { "Snow level about \($0); the base is \(Format.feet(meters: c.resort.elevations.base))" }))
        }
        if let mix = flags.first(where: { $0.key == "mix" }) {
            out.append(Item(kind: .mix(mix.kind == "mix" ? "Mix" : mix.label), tip: mix.say.prefix(1).uppercased() + mix.say.dropFirst() + " at this elevation"))
        }
        if hold == nil, let gust = flags.first(where: { $0.key == "gust" }) {
            out.append(Item(kind: .gusts(gust.label), tip: "Gusts to \(mph(d.gust)) at some point in the day (\(mph(d.liftGust ?? d.gust)) during lift hours)"))
        }
        // Rising trends only matter on days with real snow; tiny far-out amounts swing wildly.
        if let t = ScoringEngine.trend(d, c.resort, feed), t.pct <= 0 || d.snow >= 1 {
            let amount = t.isNew ? "new" : t.pct >= 1 ? WebMath.fixed(t.pct + 1, 1).replacingOccurrences(of: ".0", with: "") + "×" : "\(Int(WebMath.round(abs(t.pct) * 100)))%"
            out.append(Item(kind: .trend(up: t.pct > 0, amount: amount), tip: "Forecast for this day " + ScoringEngine.trendText(t)))
        }
        if let a = ScoringEngine.agreement(d) {
            out.append(Item(kind: .agreement(agree: a.agree, total: a.total), tip: "\(a.agree) of \(a.total) models show at least \(Format.inches(max(1, 0.4 * (d.rawSnow ?? d.snow)))) this day"))
        }
        if let sky = ScoringEngine.sky(d, in: c.forecast.days) {
            out.append(Item(kind: sky.key == "bluebird" ? .bluebird : sky.key == "flat" ? .flatLight : .sunny, tip: "\(sky.label): \(Int(WebMath.round(d.cloud)))% cloud in lift hours, \(sky.why)"))
        }
        let crowd = ScoringEngine.crowd(d, c.resort)
        if crowd.level > 0 { out.append(Item(kind: crowd.level == 1 ? .busy : .packed, tip: "Crowds (estimate): \(crowd.label.lowercased()) · \(crowd.why)")) }
        return out
    }
}

/// Chips that wrap onto as many lines as they need.
struct InfoChipRow: View {
    let items: [InfoChip.Item]
    var body: some View {
        if !items.isEmpty { FlowLayout { ForEach(items) { InfoChip(kind: $0.kind, tip: $0.tip) } } }
    }
}

/// Leading-aligned wrapping rows, 6pt apart.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    private func arrange(_ width: CGFloat, _ views: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for v in views {
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height); widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, arrange(bounds.width, subviews).frames) { v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size)) }
    }
}
