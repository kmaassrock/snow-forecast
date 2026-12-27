import SwiftUI
import WidgetKit

/// Daily snow against the 6" and 12" stake marks (02 §3.2). Plain data in, so app, widget and share card draw the same bars.
/// `inches` is the whole ski day; `fell` is the part of it already on the ground.
struct StakeBars: View {
    struct Bar: Hashable, Identifiable, Sendable {
        let date: DayKey, inches: Double, fell: Double, type: String?, flakes: Int, measured: Bool
        var flags: [String] = []                                 // "rain", "mix", "wind"
        var id: DayKey { date }
    }
    enum LabelStyle: Sendable { case full, weekdays }            // weekdays: two letters, for the widget

    let bars: [Bar]
    let today: DayKey
    var height: CGFloat = 112
    var selection: Binding<DayKey?>?
    var showLabels: Bool = true
    var showStakeMarks: Bool = true
    var compact: Bool = false
    var maxOverride: Double? = nil                               // shared scale for lists and Compare; nil = 02 §3.2 rule 1
    var labelStyle: LabelStyle = .full
    /// Turn off where a horizontal drag must scroll the strip; taps still select.
    var scrubs: Bool = true
    /// Grow from the baseline on first appearance. Off by default: the widget and ImageRenderer never call onAppear.
    var animatesIn: Bool = false
    /// Above 0, every size and font is fixed at this multiple, for the share picture. 0 follows Dynamic Type.
    var fixedScale: CGFloat = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false
    @State private var width: CGFloat = 0

    var body: some View {
        if compact {
            plot.accessibilityElement(children: .ignore).accessibilityLabel(overview)
        } else {
            VStack(spacing: 4 * unit) {
                plot
                if showLabels { labels.accessibilityHidden(true) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .modifier(Picking(active: selection != nil, scrubs: scrubs, width: $width) { pick(x: $0) })
            .sensoryFeedback(.selection, trigger: selection?.wrappedValue)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Daily snow")
            .accessibilityChartDescriptor(self)
        }
    }

    // MARK: Scale

    /// Top of the scale in inches: always at least the 6" mark. Pass `maxOverride` to share one scale across several strips.
    static func domain(for bars: [Bar], maxOverride: Double? = nil) -> Double {
        max(SnowTheme.Stake.minDomain, maxOverride ?? 1.12 * (bars.map(\.inches).max() ?? 0))
    }
    private var domain: Double { Self.domain(for: bars, maxOverride: maxOverride) }

    /// One run of a bar between two cuts, bottom first. Cuts fall at 6", 12" and wherever the fallen part ends.
    struct Piece: Hashable { let lo: Double, hi: Double, band: Int, hatched: Bool }
    static func pieces(_ b: Bar) -> [Piece] {
        guard b.inches >= 0.05 else { return [] }
        let marks = [SnowTheme.Stake.powder, SnowTheme.Stake.deep], fell = b.measured ? b.inches : min(b.fell, b.inches)
        let cuts = ([0, b.inches, fell] + marks).filter { $0 >= 0 && $0 <= b.inches }.sorted()
        return zip(cuts, cuts.dropFirst()).filter { $1 - $0 > 0.001 }.map { lo, hi in
            Piece(lo: lo, hi: hi, band: marks.filter { lo >= $0 }.count, hatched: hi <= fell)
        }
    }

    // MARK: Metrics

    private var unit: CGFloat { fixedScale > 0 ? fixedScale : 1 }
    private var gutter: CGFloat { !compact && showStakeMarks ? 20 * unit : 0 }
    private var hasPast: Bool { bars.contains(where: \.measured) && bars.contains { !$0.measured } }
    /// Points for the whole domain: as tall as fits once every bar has room for the text above it.
    /// On a shared scale the room is fixed, so the same inches are the same height in every strip.
    private func scaleHeight(_ height: CGFloat, slot: CGFloat) -> CGFloat {
        guard !compact else { return height }
        let line = 14 * unit * (fixedScale > 0 ? 1 : min(typeGrowth, 1.6)), room = height - line - 2 * unit
        guard maxOverride == nil else { return max(height / 2, room) }
        let fits = bars.filter { $0.inches >= 0.05 }.map { b in
            let lines = split(b).map { ($0.ahead >= 0.5 ? 1 : 0) + (isNarrow(slot) ? 2 : 1) } ?? 1
            return (height - line * CGFloat(lines) - 2 * unit) * domain / b.inches
        }
        return max(height / 2, min(room, fits.min() ?? room))
    }
    /// Too narrow for "2" fell" on one line without touching the next bar.
    private func isNarrow(_ slot: CGFloat) -> Bool { slot < 38 * unit }
    @ScaledMetric(relativeTo: .caption2) private var typeGrowth: CGFloat = 1
    private func font(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        fixedScale > 0 ? .system(size: size * fixedScale, weight: weight, design: .rounded) : .system(.caption2, design: .rounded, weight: weight)
    }

    // MARK: Drawing

    private var plot: some View {
        GeometryReader { geo in
            let slot = max(0, geo.size.width - gutter) / CGFloat(max(1, bars.count)), full = scaleHeight(geo.size.height, slot: slot)
            ZStack(alignment: .bottomLeading) {
                if showStakeMarks { stakeMarks(full: full, size: geo.size) }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(bars) { b in column(b, slot: slot, full: full, height: geo.size.height) }
                }
                .padding(.leading, gutter)
                if hasPast, !compact, let i = bars.lastIndex(where: \.measured) { nowLine(x: gutter + slot * CGFloat(i + 1), height: geo.size.height) }
                Rectangle().fill(SnowTheme.C.ink3.opacity(0.5)).frame(height: 1 * min(unit, 2)).padding(.leading, gutter).accessibilityHidden(true)
            }
        }
        .frame(height: height)
        .onAppear { if animatesIn { withAnimation(.easeOut(duration: 0.35)) { grown = true } } }
    }

    private func stakeMarks(full: CGFloat, size: CGSize) -> some View {
        ForEach([SnowTheme.Stake.powder, SnowTheme.Stake.deep].filter { $0 <= domain }, id: \.self) { mark in
            let y = size.height - full * mark / domain
            Path { p in p.move(to: CGPoint(x: gutter, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
                .stroke(SnowTheme.C.ink3.opacity(0.6), style: StrokeStyle(lineWidth: 0.5 * unit, dash: [3 * unit, 3 * unit]))
            if !compact {
                Text(verbatim: "\(Int(mark))\"").font(font(11, .medium)).foregroundStyle(SnowTheme.C.ink3).fixedSize()
                    .position(x: gutter / 2 - 1, y: y)
            }
        }
        .accessibilityHidden(true)
    }

    private func nowLine(x: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(SnowTheme.C.ink3).frame(width: 1 * unit, height: height).position(x: x, y: height / 2)
            Text(verbatim: "Now").font(font(11, .semibold)).foregroundStyle(SnowTheme.C.ink3).fixedSize().position(x: x - 15 * unit, y: 6 * unit)
        }
        .accessibilityHidden(true)
    }

    private func column(_ b: Bar, slot: CGFloat, full: CGFloat, height: CGFloat) -> some View {
        let w = min(slot * (compact ? 0.72 : 0.68), 28 * unit), tall = barHeight(b.inches, full)
        return ZStack(alignment: .bottom) {
            if selection?.wrappedValue == b.date {
                RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous).fill(SnowTheme.C.hairline.opacity(0.65))
            }
            bar(b, width: w, full: full)
                .scaleEffect(y: animatesIn && !grown && !reduceMotion ? 0.001 : 1, anchor: .bottom)
            if !compact {
                value(b, narrow: isNarrow(slot))
                    .lineLimit(2).minimumScaleFactor(0.68)
                    .frame(width: max(1, slot - 1 * unit))
                    .offset(y: -tall - 2 * unit)
            }
        }
        .frame(width: slot, height: height, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(b))
        .accessibilityAddTraits(selection == nil ? [] : selection?.wrappedValue == b.date ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection?.wrappedValue = b.date }
    }

    private func barHeight(_ inches: Double, _ full: CGFloat) -> CGFloat {
        inches < 0.05 ? 0 : max(min(4 * unit, full), full * min(inches, domain) / domain)
    }

    private func bar(_ b: Bar, width: CGFloat, full: CGFloat) -> some View {
        let pieces = Self.pieces(b), tall = barHeight(b.inches, full), radius = min(3 * unit, width / 2)
        func y(_ v: Double) -> CGFloat { b.inches > 0 ? tall * v / b.inches : 0 }
        return ZStack(alignment: .bottom) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { i, p in
                // Half the 1.5pt gap comes off each side of a stake mark; the surface shows through it.
                let gap = 0.75 * min(unit, 2)
                let isTop = i == pieces.count - 1
                let from = y(p.lo) + (isMark(p.lo) ? gap : 0), to = max(from + 1, y(p.hi) - (isMark(p.hi) && !isTop ? gap : 0))
                let shape = UnevenRoundedRectangle(topLeadingRadius: isTop ? radius : 0, topTrailingRadius: isTop ? radius : 0, style: .continuous)
                shape.fill(color(b, p.band))
                    .overlay { if outlined(b, p.band) { shape.strokeBorder(SnowTheme.C.typeLight, lineWidth: 1 * unit) } }
                    .mask { if p.hatched { Hatch(period: 5 * unit, solid: 3 * unit) } else { Rectangle() } }
                    .frame(width: width, height: to - from)
                    .widgetAccentable(p.band > 0)
                    .offset(y: -from)
            }
        }
    }
    private func isMark(_ v: Double) -> Bool { v == SnowTheme.Stake.powder || v == SnowTheme.Stake.deep }
    private func color(_ b: Bar, _ band: Int) -> Color {
        b.measured ? SnowTheme.C.measured : band == 0 ? SnowTheme.C.snowType(b.type) : band == 1 ? SnowTheme.C.powder : SnowTheme.C.powderDeep
    }
    /// Dry snow is only 2.1:1 on white, so it gets an edge in Light.
    private func outlined(_ b: Bar, _ band: Int) -> Bool { band == 0 && !b.measured && b.type == "t-dry" && colorScheme == .light }

    /// Today's fallen and coming parts, once half an inch is down (app.js todaySplit).
    private func split(_ b: Bar) -> (fell: Double, ahead: Double)? { !b.measured && b.fell >= 0.5 ? (b.fell, max(0, b.inches - b.fell)) : nil }

    @ViewBuilder private func value(_ b: Bar, narrow: Bool) -> some View {
        if let s = split(b) {
            VStack(spacing: 0) {
                if s.ahead >= 0.5 { valueText("+" + Format.inches(s.ahead), s.ahead) }
                Text(verbatim: Format.inches(s.fell) + (narrow ? "\n" : " ") + "fell").font(font(11, .medium)).foregroundStyle(SnowTheme.C.ink2).multilineTextAlignment(.center)
            }
        } else if b.inches >= 0.95 {
            valueText(Format.inches(b.inches), b.measured ? 0 : b.inches)
        }
    }
    private func valueText(_ text: String, _ inches: Double) -> some View {
        Text(verbatim: text).font(font(11, SnowTheme.isPowder(inches) ? .heavy : .semibold)).monospacedDigit()
            .foregroundStyle(SnowTheme.C.amountText(inches)).widgetAccentable(SnowTheme.isPowder(inches))
    }

    // MARK: Labels

    private var labels: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(bars) { b in
                VStack(spacing: 2 * unit) {
                    let weekend = [0, 6].contains(WebMath.weekday(b.date)), isToday = b.date == today
                    Text(verbatim: String(Format.weekday(b.date).prefix(weekend || labelStyle == .weekdays ? 2 : 1)))
                        .font(font(11, weekend ? .bold : .medium)).foregroundStyle(weekend ? SnowTheme.C.ink : SnowTheme.C.ink2)
                    if labelStyle == .full {
                        Text(verbatim: String(Int(b.date.suffix(2)) ?? 0)).font(font(11, isToday ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(isToday ? SnowTheme.C.onAccent : SnowTheme.C.ink3)
                            .padding(.horizontal, isToday ? 3 * unit : 0)
                            .background { if isToday { Capsule().fill(SnowTheme.C.accent) } }
                        if withoutColor, let name = SnowTheme.snowTypeName(b.type), b.inches >= 0.05, !b.measured {
                            Text(verbatim: name.initial).font(font(11, .bold)).foregroundStyle(SnowTheme.C.ink2)
                        }
                        marks(Array(repeating: "snowflake", count: min(3, max(0, b.flakes))), SnowTheme.C.ink)
                        marks(b.flags.compactMap(Self.symbol), SnowTheme.C.ink2)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.leading, gutter)
    }
    @ViewBuilder private func marks(_ symbols: [String], _ color: Color) -> some View {
        if !symbols.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Image(systemName: s).resizable().scaledToFit().frame(maxWidth: 8 * unit).frame(height: 8 * unit)
                }
            }
            .padding(.horizontal, 2 * unit)                      // keeps neighboring days' marks apart
            .foregroundStyle(color)
        }
    }
    static func symbol(_ flag: String) -> String? {
        switch flag { case "rain": "drop.fill"; case "mix": "cloud.sleet.fill"; case "wind": "wind"; default: nil }
    }

    // MARK: Picking

    private func pick(x: CGFloat) {
        guard let selection, !bars.isEmpty, width > gutter else { return }
        let i = Int((x - gutter) / ((width - gutter) / CGFloat(bars.count)))
        let day = bars[min(bars.count - 1, max(0, i))].date
        if selection.wrappedValue != day { selection.wrappedValue = day }
    }

    // MARK: Spoken text

    private func spoken(_ b: Bar) -> String {
        var parts = [(b.date == today ? "Today, " : "") + Format.fullDay(b.date)]
        if b.measured {
            parts.append(Format.spokenInches(b.inches) + " measured")
        } else if let s = split(b) {
            parts.append(Format.spokenInches(s.fell) + " already fell")
            parts.append(s.ahead >= 0.5 ? Format.spokenInches(s.ahead) + " more to come" : "little or no more to come")
        } else {
            parts.append(b.inches < 0.05 ? "no snow" : Format.spokenInches(b.inches))
        }
        if b.inches >= 0.05, !b.measured {
            if let t = SnowTheme.snowTypeName(b.type) { parts.append(t.spoken) }
            if b.flakes > 0 { parts.append(["okay", "good", "excellent"][min(3, b.flakes) - 1] + " powder") }
        }
        parts += b.flags.compactMap { ["rain": "rain", "mix": "rain and snow mix", "wind": "strong wind"][$0] }
        return parts.joined(separator: ". ")
    }
    private var overview: String {
        let ahead = bars.filter { !$0.measured }
        guard let best = ahead.max(by: { $0.inches < $1.inches }) else { return "No daily snow" }
        guard best.inches >= 0.05 else { return "No snow in the next \(ahead.count) days" }
        return "Most snow \(Format.fullDay(best.date)), \(Format.spokenInches(best.inches))"
    }
}

extension StakeBars: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        AXChartDescriptor(
            title: "Daily snow", summary: overview,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: bars.map { Format.fullDay($0.date) }),
            yAxis: AXNumericDataAxisDescriptor(title: "Inches of snow", range: 0...domain, gridlinePositions: [6, 12].filter { $0 <= domain }) { Format.spokenInches($0) },
            additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: "Snow", isContinuous: false, dataPoints: bars.map { AXDataPoint(x: Format.fullDay($0.date), y: $0.inches) })])
    }
}

/// Selection gestures plus the width they need. Does nothing without a selection, so the widget and share picture stay plain drawings.
private struct Picking: ViewModifier {
    let active: Bool, scrubs: Bool
    @Binding var width: CGFloat
    let pick: (CGFloat) -> Void
    func body(content: Content) -> some View {
        if active {
            content.contentShape(Rectangle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .modifier(HorizontalScrub(drags: scrubs, onX: pick))
        } else { content }
    }
}

/// Tap or slide sideways to scrub. A drag that starts mostly vertical is left to the surrounding ScrollView for good.
struct HorizontalScrub: ViewModifier {
    var drags = true
    let onX: (CGFloat) -> Void
    @GestureState private var isHorizontal: Bool?                // resets itself, even when the ScrollView cancels the drag
    private static func horizontal(_ v: DragGesture.Value) -> Bool { abs(v.translation.width) > abs(v.translation.height) }
    func body(content: Content) -> some View {
        content
            .gesture(SpatialTapGesture().onEnded { onX($0.location.x) })
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .updating($isHorizontal) { v, lock, _ in if lock == nil { lock = Self.horizontal(v) } }
                    .onChanged { v in if isHorizontal ?? Self.horizontal(v) { onX(v.location.x) } },
                including: drags ? .all : .subviews)
    }
}

/// 45° stripes used as a mask: `solid` points kept out of every `period`, so the background shows through the rest.
struct Hatch: Shape {
    var period: CGFloat = 5, solid: CGFloat = 3
    func path(in r: CGRect) -> Path {
        Path { p in
            let step = period * 2.squareRoot(), band = solid * 2.squareRoot()
            var x = r.minX - r.height
            while x < r.maxX {
                p.addLines([CGPoint(x: x, y: r.maxY), CGPoint(x: x + r.height, y: r.minY), CGPoint(x: x + r.height + band, y: r.minY), CGPoint(x: x + band, y: r.maxY)])
                p.closeSubpath()
                x += step
            }
        }
    }
}

// MARK: - Ridge

enum RidgeLayer: CaseIterable, Sendable {                        // back to front
    case far, cap, mid, near
    var color: Color {
        switch self { case .far: SnowTheme.C.ridgeFar; case .cap: SnowTheme.C.ridgeCap; case .mid: SnowTheme.C.ridgeMid; case .near: SnowTheme.C.ridgeNear }
    }
}

/// One layer of the ridgeline (02 §2.4), filling its rect: hero, share card, widget.
/// Seed 0 is the drawn skyline; another seed nudges the far peaks only, so markers on the mid ridge always line up.
struct RidgeShape: Shape {
    let seed: Int
    var layer: RidgeLayer = .mid

    static let far: [(x: CGFloat, y: CGFloat)] = [(0,0.50),(0.06,0.37),(0.15,0.18),(0.26,0.43),(0.32,0.55),(0.44,0.36),(0.58,0.57),(0.66,0.34),
                                 (0.74,0.13),(0.86,0.40),(0.92,0.51),(1,0.38)]
    static let mid: [(x: CGFloat, y: CGFloat)] = [(0,0.47),(0.04,0.40),(0.17,0.58),(0.24,0.68),(0.39,0.57),(0.56,0.69),(0.67,0.50),(0.70,0.42),
                                 (0.77,0.56),(0.89,0.80),(1,0.61)]
    static let near: [(x: CGFloat, y: CGFloat)] = [(0,0.92),(0.22,0.87),(0.44,0.87),(0.56,0.85),(0.78,0.74),(1,0.80)]

    /// Height of the mid ridge at a normalized x, also normalized (0 = top), for the elevation marker.
    static func midY(at normalizedX: CGFloat) -> CGFloat {
        let x = min(1, max(0, normalizedX))
        guard let i = mid.firstIndex(where: { $0.x >= x }), i > 0 else { return mid[0].y }
        let a = mid[i - 1], b = mid[i]
        return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
    }

    func path(in rect: CGRect) -> Path {
        func at(_ p: (x: CGFloat, y: CGFloat)) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height) }
        func ground(_ points: [CGPoint]) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.maxY)); points.forEach { p.addLine(to: $0) }
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.closeSubpath()
            }
        }
        switch layer {
        case .far: return ground(skyline.map(at))
        case .mid: return ground(Self.mid.map(at))
        case .cap:                                               // the far ridge above a ragged snow line
            let line = Path { p in
                p.move(to: at((0, 0))); p.addLine(to: at((1, 0)))
                for i in stride(from: 40, through: 0, by: -1) { p.addLine(to: at((CGFloat(i) / 40, i % 2 == 0 ? 0.28 : 0.32))) }
                p.closeSubpath()
            }
            return ground(skyline.map(at)).intersection(line)
        case .near:                                              // Catmull-Rom through the points
            let q = Self.near.map(at)
            return Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.maxY)); p.addLine(to: q[0])
                for i in 0..<(q.count - 1) {
                    let a = q[max(0, i - 1)], b = q[i], c = q[i + 1], d = q[min(q.count - 1, i + 2)]
                    p.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                               control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
                }
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.closeSubpath()
            }
        }
    }

    private var skyline: [(x: CGFloat, y: CGFloat)] {
        guard seed != 0 else { return Self.far }
        return Self.far.enumerated().map { i, p in
            let n = UInt64(bitPattern: Int64(seed)) &* 6_364_136_223_846_793_005 &+ UInt64(i) &* 1_442_695_040_888_963_407
            return (p.x, p.y + (CGFloat((n >> 33) % 100) / 100 - 0.5) * 0.08)
        }
    }
}
