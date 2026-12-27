import SwiftUI

/// Method text (index.html) and this mountain's calibration (app.js renderCalibration).
struct ModelsMethodCard: View {
    let resort: Resort, calibration: CalibrationFeed?

    private static let points: [(lead: String, text: String)] = [
        ("Models:", "HRRR (3 km, 0–48 h), NBM (2.5 km, ~11 days), ECMWF IFS (9 km, ~15 days), GFS, Canadian GEM, DWD ICON and UK Met Office. Each hour is a weighted average of the models that reach that far out. ECMWF's and NOAA's AI models (AIFS, AIGFS) are shown for reference only; AIGFS is hidden at Whistler."),
        ("Calibration:", "each model's archived forecasts were checked against what the nearest snow station measured over the last three winters. Each model gets a correction for how much it typically under- or over-forecasts there, and a weight based on how well it tracked real storms. Resorts without a station borrow the nearest calibrated resort's numbers."),
        ("Snow ratio:", "snow water is turned into inches of snow using a temperature-based ratio (after the Kuchera method, capped at 18:1), reduced for strong winds."),
        ("Over-forecast correction:", "forecasts of snowy days tend to promise more than falls, so each day is reduced by a factor for how far ahead it is (−10 to −16% from backtests), and from day 5 the forecast leans toward the ensemble median. A daily job scores every forecast against the snow stations and updates the factors (see Forecast check)."),
        ("Range:", "82 ensemble runs (GFS + ECMWF ensembles) give the 10th–90th percentile spread, scaled to the blend."),
        ("History:", "station snow depth from NRCS SNOTEL (US), California's state snow sensors (CDEC, for California mountains with no SNOTEL station) or Environment Canada (Whistler). New snow is estimated from depth gains, which runs a little low because fresh snow settles."),
    ]

    var body: some View {
        DisclosureCard(title: "How this forecast is built", hint: "Method, and how each model is tuned here") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.l) {
                ModelsBullets(points: Self.points)
                if let calibration { tuning(calibration.resorts[resort.id]) }
                credits
            }
        }
    }

    @ViewBuilder private func tuning(_ c: ResortCalibration?) -> some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            Text("Calibration").font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader)
            if let c {
                ModelsHint(sentence(c))
                ModelsTable(columns: [("Model", 1.5), ("Correction", 1.2), ("Skill (r)", 1), ("Weight", 1)], rows: ModelID.allCases.compactMap { m in c.models[m.rawValue].map { row(m, $0) } })
            } else {
                ModelsHint("\(resort.stations.isEmpty ? "\(resort.name) has no snow station within 80 km" : "\(resort.name) hasn't been calibrated yet"), so its forecast uses the models without correction.")
            }
        }
    }
    private func row(_ m: ModelID, _ c: ModelCalibration) -> ModelsTableRow {
        func number(_ v: Double?) -> String { v.map { WebMath.fixed($0, 2) } ?? "–" }
        let percent = c.ratio.map { Int(WebMath.round(($0 - 1) * 100)) }, text = percent.map { "\($0 >= 0 ? "+" : "−")\(abs($0))%" } ?? "–"
        return ModelsTableRow(id: m.rawValue, cells: [ModelsTableCell(text: m.name, dot: m), ModelsTableCell(text: text, spoken: percent.map { "\($0 >= 0 ? "plus" : "minus") \(abs($0)) percent" }),
                                                      ModelsTableCell(text: number(c.r)), ModelsTableCell(text: number(c.weight))])
    }
    private func sentence(_ c: ResortCalibration) -> String {
        let stations = c.stations.joined(separator: " + ")
        var out = c.borrowedFrom.map {
            "\(resort.name) has no station \(resort.stations.isEmpty ? "of its own" : "with enough history"), so it uses the calibration for \($0) (\(stations))."
        } ?? "Calibration for \(resort.name) against \(stations)\(c.period.map { ", \($0)" } ?? "")."
        if let k = c.check {
            out += " Raw models forecast \(Int(WebMath.round(k.rawPctOfObserved)))% of the precipitation that fell; after calibration, \(Int(WebMath.round(k.calibratedPctOfObserved)))%."
        }
        if let trim = ForecastEngine.seasonTrim[resort.id] {
            out += " This season the models have run wetter than the station measured, so \(resort.name)'s forecast is trimmed another \(Int(WebMath.round((1 - trim) * 100)))% until the next retune."
        }
        return out
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 0) {
            SourceNote(text: "Data: Open-Meteo, NRCS SNOTEL, California DWR (CDEC), Environment Canada, OpenSkiMap. These are computer model numbers, not a human forecaster's call.")
            FlowLayout(spacing: SnowTheme.Space.l) {
                link("Open-Meteo", "https://open-meteo.com/")
                link("OpenSkiMap", "https://openskimap.org/")
            }
        }
    }
    @ViewBuilder private func link(_ title: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            SafariLink(url: url) {
                HStack(spacing: 3) { Text(title); Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true) }
                    .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.accent).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
            }
        }
    }
}
