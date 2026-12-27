import Foundation

/// What core.js MODELS says about each model, apart from its color, which belongs to the design system.
extension ModelID {
    var name: String {
        switch self {
        case .hrrr: "HRRR"; case .nbm: "NBM"; case .ecmwf: "ECMWF"; case .gfs: "GFS"; case .gem: "Canadian"
        case .icon: "ICON"; case .ukmo: "UKMO"; case .aifs: "ECMWF AI"; case .aigfs: "NOAA AI"
        }
    }
    var note: String {
        switch self {
        case .hrrr: "3 km · 2 days"; case .nbm: "2.5 km · 11 days"; case .ecmwf: "9 km · 15 days"; case .gfs: "13 km · 16 days"
        case .gem: "2.5–15 km · 10 days"; case .icon: "13 km · 7 days"; case .ukmo: "10 km · 7 days"
        case .aifs: "AIFS · reference only"; case .aigfs: "AIGFS · reference only"
        }
    }
    /// Mountains where the model is left out of the request. HRRR's map ends just short of its two and answers zero there,
    /// which would drag the blend down. NOAA AI runs about twice as wet as the corrected models at Whistler.
    var hideAt: Set<String> {
        switch self { case .hrrr: ["sun-peaks", "lake-louise"]; case .aigfs: ["whistler"]; default: [] }
    }
    /// Weight before calibration, which multiplies it by measured skill.
    func priorWeight(leadHours: Int) -> Double {
        switch self {
        case .hrrr: leadHours < 24 ? 2 : 1.5
        case .nbm, .ecmwf: 1.5
        case .gfs, .gem, .icon, .ukmo: 1
        case .aifs, .aigfs: 0
        }
    }
    /// The models to ask for at a mountain, in table order.
    static func available(at resortID: String) -> [ModelID] { allCases.filter { !$0.hideAt.contains(resortID) } }
    /// Ensemble members borrow the calibration of the model they come from. Keyed by the name in the answer's keys.
    static let ensembleParents: [String: ModelID] = ["ncep_gefs_seamless": .gfs, "ecmwf_ifs025_ensemble": .ecmwf]
}

extension ForecastEngine {
    static let pastDays = 3, forecastDays = 15
    /// Mountains whose models ran much wetter this season than their station measured. Multiplies every ratio in the calibration.
    static let seasonTrim: [String: Double] = ["whistler": 0.7]
}
