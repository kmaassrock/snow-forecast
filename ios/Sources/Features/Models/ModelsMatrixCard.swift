import SwiftUI

/// Everything the matrix prints, worked out once per forecast (app.js renderModels).
struct ModelsMatrix {
    struct Column: Identifiable { let day: DayKey, isNight: Bool; var id: String { day + (isNight ? "n" : "d") } }
    struct Day: Identifiable { let id: DayKey }
    struct Cell { let snow: Double, rain: Double }                // inches
    struct Row: Identifiable {
        let model: ModelID?, cells: [Cell?], total: Double, delta: Double?   // nil model = the blend
        var id: String { model?.rawValue ?? "blend" }
        var name: String { model?.name ?? "Blend" }
        var note: String { model?.note ?? "weighted" }
        var isReference: Bool { model?.isReference ?? false }
    }
    let columns: [Column], blended: [Row], reference: [Row], today: DayKey
    var rows: [Row] { blended + reference }
    var days: [Day] {
        columns.reduce(into: []) { out, c in if out.last?.id != c.day { out.append(Day(id: c.day)) } }
    }

    init(_ c: MountainContext, delta: [ModelID: Double]) {
        let blocks = ModelTables.blocks(c)
        func row(_ model: ModelID?, _ cells: [Cell?]) -> Row {
            Row(model: model, cells: cells, total: SnowMath.sum(cells.compactMap { $0?.snow }), delta: model.flatMap { delta[$0] })
        }
        let blend = row(nil, blocks.map { b in Cell(snow: SnowMath.sum(b.hours, \.snow), rain: SnowMath.mmToIn(SnowMath.sum(b.hours, \.rain))) })
        // A model with no data here (left out at this mountain, or outside its map) gets no row.
        let models = ModelID.allCases.compactMap { id -> Row? in
            let cells = blocks.map { b -> Cell? in
                let hours = b.hours.filter { $0.perModel[id] != nil }
                guard hours.count >= 6 else { return nil }
                return Cell(snow: SnowMath.sum(hours) { $0.perModel[id] ?? 0 }, rain: SnowMath.sum(hours) { $0.perRain[id] ?? 0 })
            }
            return cells.contains { $0 != nil } ? row(id, cells) : nil
        }
        columns = blocks.map { Column(day: $0.day, isNight: $0.isNight) }
        blended = [blend] + models.filter { !$0.isReference }
        reference = models.filter(\.isReference)
        today = c.forecast.todayStr
    }
}

struct ModelsMatrixCard: View {
    let matrix: ModelsMatrix
    @State private var stormTotals = false

    var body: some View {
        Card(title: "Precipitation by model", hint: "Calibrated snow, in inches, per 12 hours. Night is 4 PM to 4 AM, day is 4 AM to 4 PM.") {
            FilterChip(title: "Storm totals", isOn: stormTotals) { stormTotals.toggle() }
                .accessibilityHint("Shows running totals in every column")
                .sensoryFeedback(.selection, trigger: stormTotals)
        } content: {
            ModelsMatrixGrid(matrix: matrix, stormTotals: stormTotals)
            if !matrix.reference.isEmpty {
                Text("AI models, for reference, not in the blend").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            }
            FlowLayout(spacing: SnowTheme.Space.m) {
                swatch("p-rain", "Rain"); swatch("p-mix", "Mix"); swatch("p-snow", "Snow"); swatch("p-heavy", "6\"+ snow")
            }
        }
    }
    private func swatch(_ kind: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            ModelsCellFill(kind: kind).frame(width: 16, height: 12).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous)).accessibilityHidden(true)
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2).accessibilityLabel(label.replacingOccurrences(of: "\"+", with: " inches or more of"))
        }
    }
}

/// Two grids with the same row heights: model names stay put on the left, the 12-hour blocks scroll on the right.
struct ModelsMatrixGrid: View {
    let matrix: ModelsMatrix, stormTotals: Bool
    @ScaledMetric(relativeTo: .caption) private var leadScale: CGFloat = 96
    @ScaledMetric(relativeTo: .caption) private var cellWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 40
    @ScaledMetric(relativeTo: .caption) private var headHeight: CGFloat = 40
    @Namespace private var rotor

    private var leadWidth: CGFloat { min(leadScale, 150) }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Model").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                    .frame(width: leadWidth, height: headHeight, alignment: .bottomLeading).padding(.bottom, 4)
                rows { name($0) }
            }
            .frame(width: leadWidth)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header.frame(height: headHeight, alignment: .bottom).padding(.bottom, 4)
                    rows { cells($0) }
                }
            }
            .contentMargins(.trailing, SnowTheme.Space.l, for: .scrollContent)
            .overlay(alignment: .leading) { SnowTheme.C.hairline.frame(width: 1) }
            .padding(.trailing, -SnowTheme.Space.l)              // runs to the card's edge, so a cut-off column says "scroll me"
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Precipitation by model")
        .accessibilityRotor("Models") {
            ForEach(matrix.rows) { AccessibilityRotorEntry(Text($0.name), id: $0.id, in: rotor) }
        }
        .accessibilityRotor("Days") {
            ForEach(matrix.days) { AccessibilityRotorEntry(Text(Format.fullDay($0.id)), id: $0.id, in: rotor) }
        }
    }

    /// The same rows and rules on both sides, so they always line up.
    @ViewBuilder private func rows(@ViewBuilder _ line: @escaping (ModelsMatrix.Row) -> some View) -> some View {
        ForEach(matrix.blended) { row in
            line(row).frame(height: rowHeight)
            if row.model == nil { rule }
        }
        if !matrix.reference.isEmpty {
            rule
            ForEach(matrix.reference) { line($0).frame(height: rowHeight) }
        }
    }
    private var rule: some View { SnowTheme.C.hairline.frame(height: 1).padding(.vertical, 2) }

    private func name(_ row: ModelsMatrix.Row) -> some View {
        HStack(spacing: 6) {
            ModelsDot(model: row.model)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.name).font(.footnote.weight(row.model == nil ? .bold : .medium))
                    .foregroundStyle(row.isReference ? SnowTheme.C.ink2 : SnowTheme.C.ink)
                // "AIFS · reference only" doesn't fit; the caption under the grid says the rest.
                Text(row.isReference ? String(row.note.prefix { $0 != " " }) : row.note).font(.caption2).foregroundStyle(SnowTheme.C.ink3)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.trailing, 4)
        .frame(width: leadWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(row.note)".spoken)
        .accessibilityRotorEntry(id: row.id, in: rotor)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(matrix.days) { d in
                let columns = matrix.columns.filter { $0.day == d.id }
                VStack(alignment: .leading, spacing: 1) {
                    Text(columns.count > 1 ? ModelsText.day(d.id, today: matrix.today) : ModelsText.dayShort(d.id, today: matrix.today))
                        .font(.caption.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).padding(.leading, 4)
                    HStack(spacing: 0) {
                        ForEach(columns) { Text($0.isNight ? "night" : "day").font(.caption2).foregroundStyle(SnowTheme.C.ink3).frame(width: cellWidth) }
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: cellWidth * CGFloat(columns.count), alignment: .leading)
                .overlay(alignment: .leading) { SnowTheme.C.hairline.frame(width: 1) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Format.fullDay(d.id))
                .accessibilityAddTraits(.isHeader)
                .accessibilityRotorEntry(id: d.id, in: rotor)
            }
            Text("Total").frame(width: cellWidth * 1.2)
            Text("vs. yesterday").multilineTextAlignment(.center).lineLimit(2).frame(width: cellWidth * 1.7)
        }
        .font(.caption2).foregroundStyle(SnowTheme.C.ink3)
    }

    private func cells(_ row: ModelsMatrix.Row) -> some View {
        let shown = printed(row)
        return HStack(spacing: 0) {
            ForEach(Array(matrix.columns.enumerated()), id: \.element.id) { i, column in
                cell(row, column, row.cells[i], shown[i])
            }
            Text(Format.inches(row.total)).font(.system(.footnote, design: .rounded, weight: .bold))
                .foregroundStyle(row.isReference ? SnowTheme.C.ink2 : SnowTheme.C.ink)
                .frame(width: cellWidth * 1.2)
                .accessibilityLabel("\(row.name), total, \(Format.spokenInches(row.total)) of snow")
            delta(row).frame(width: cellWidth * 1.7)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }

    /// The number in each cell. Storm totals add up along the row, but every block keeps its own color.
    private func printed(_ row: ModelsMatrix.Row) -> [String] {
        var running = 0.0
        return row.cells.map { cell in
            guard let cell else { return "" }
            running += cell.snow
            let v = stormTotals ? running : cell.snow
            return v >= 0.05 ? WebMath.fixed(v, 1) : cell.rain >= 0.01 ? "0" : ""
        }
    }

    private func cell(_ row: ModelsMatrix.Row, _ column: ModelsMatrix.Column, _ cell: ModelsMatrix.Cell?, _ text: String) -> some View {
        Text(text)
            .font(.system(.caption, design: .rounded, weight: row.model == nil ? .bold : .medium))
            .foregroundStyle(row.isReference ? SnowTheme.C.ink2 : SnowTheme.C.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if let cell {
                    ModelsCellFill(kind: ModelTables.precipClass(snow: cell.snow, rain: cell.rain)).opacity(row.isReference ? 0.55 : 1)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
            }
            .padding(1)
            .frame(width: cellWidth)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(row, column, cell, text))
    }

    @ViewBuilder private func delta(_ row: ModelsMatrix.Row) -> some View {
        if let d = row.delta {
            let text = ModelsText.signedInches(d)
            Text(text).font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(d >= 0.5 ? SnowTheme.C.good : d <= -0.5 ? SnowTheme.C.danger : SnowTheme.C.ink2)
                .accessibilityLabel("\(row.name), \(WebMath.fixed(abs(d), 1)) inches \(d >= 0 ? "more" : "less") than yesterday's run")
        } else {
            Color.clear.accessibilityHidden(true)
        }
    }

    private func spoken(_ row: ModelsMatrix.Row, _ column: ModelsMatrix.Column, _ cell: ModelsMatrix.Cell?, _ text: String) -> String {
        let when = column.isNight ? "night before \(Format.fullDay(column.day))" : "\(Format.fullDay(column.day)), daytime"
        guard let cell else { return "\(row.name), \(when), no data" }
        var parts = [row.name, when]
        parts.append(cell.snow >= 0.05 ? "\(WebMath.fixed(cell.snow, 1)) inches of snow" : "no snow")
        if cell.rain >= 0.01 { parts.append("\(WebMath.fixed(cell.rain, 2)) inches of rain") }
        if stormTotals, !text.isEmpty { parts.append("\(text) inches of snow so far") }
        return parts.joined(separator: ", ")
    }
}

/// p-snow, p-rain, p-heavy, or p-mix as stripes of the first two.
struct ModelsCellFill: View {
    let kind: String
    var body: some View {
        switch kind {
        case "p-rain": SnowTheme.C.cellRain
        case "p-heavy": SnowTheme.C.cellHeavy
        case "p-snow": SnowTheme.C.cellSnow
        case "p-mix": SnowTheme.C.cellSnow.overlay { Hatch(period: 6, solid: 3).fill(SnowTheme.C.cellRain) }.clipped()
        default: Color.clear
        }
    }
}
