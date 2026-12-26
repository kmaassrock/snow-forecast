import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
    /// Resolves per trait collection, so it works in the app, sheets, widgets and ImageRenderer.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

enum SnowTheme {
    enum C {
        // Surfaces and ink
        static let canvas = Color(light: 0xE8EEF5, dark: 0x060B13)
        static let surface = Color(light: 0xFFFFFF, dark: 0x101826)
        static let surface2 = Color(light: 0xF2F6FA, dark: 0x1A2536)
        static let hairline = Color(light: 0xD5DEE8, dark: 0x2A3748)
        static let ink = Color(light: 0x0A1A2F, dark: 0xF1F6FB)
        static let ink2 = Color(light: 0x46586E, dark: 0xABB9CA)
        static let ink3 = Color(light: 0x596A80, dark: 0x8C9BAF)
        static let accent = Color(light: 0x0A5FC2, dark: 0x6CB4FF)
        static let onAccent = Color(light: 0xFFFFFF, dark: 0x04152B)
        static let star = Color(light: 0xE0A100, dark: 0xFFD54A)
        // Hero (dark in both modes)
        static let heroTop = Color(light: 0x0B2140, dark: 0x050A14)
        static let heroMid = Color(light: 0x17467C, dark: 0x0B1B34)
        static let heroBottom = Color(light: 0x24689F, dark: 0x173F66)
        static let heroPowder = Color(light: 0xD9BCFF, dark: 0xD9BCFF)
        static let heroWarn = Color(light: 0xFFD27A, dark: 0xFFD27A)
        // Snow amount
        static let amt0 = Color(light: 0xA3B0BF, dark: 0x4C5B70)
        static let amt1 = Color(light: 0x6DB6F2, dark: 0x3D72BE)
        static let amt3 = Color(light: 0x2474DB, dark: 0x64A6FF)
        static let powder = Color(light: 0x7F2BDB, dark: 0xBB86FF)
        static let powderDeep = Color(light: 0x3A0B7A, dark: 0xF0E2FF)
        static let onPowder = Color(light: 0xFFFFFF, dark: 0x1C0838)
        static let onPowderDeep = Color(light: 0xFFFFFF, dark: 0x1C0838)
        // Snow type
        static let typeWet = Color(light: 0x44546A, dark: 0x5E6D83)
        static let typeMedium = Color(light: 0x1F5BC4, dark: 0x4580EC)
        static let typeLight = Color(light: 0x2E8FE0, dark: 0x63BDF8)
        static let typeDry = Color(light: 0x43C3D4, dark: 0xBDF4F6)
        // Weather
        static let rain = Color(light: 0xBE2160, dark: 0xFF74A4)
        static let cellSnow = Color(light: 0xD7E1F4, dark: 0x223B69)
        static let cellRain = Color(light: 0xF2D3DF, dark: 0x533249)
        static let cellHeavy = Color(light: 0xD9BFF4, dark: 0x584681)
        static let beforeLifts = Color(light: 0x1E5FAE, dark: 0x3F83D8)
        static let whileOpen = Color(light: 0x7DBBEE, dark: 0xA6D6FF)
        static let temp = Color(light: 0xB4281C, dark: 0xFF8A7A)
        static let cold = Color(light: 0x0B6FA8, dark: 0x7FD0FF)
        static let windLine = Color(light: 0x46586E, dark: 0xABB9CA)
        static let measured = Color(light: 0x556275, dark: 0xA0A6B1)
        // Meaning
        static let good = Color(light: 0x12703D, dark: 0x6FDC9F)
        static let warn = Color(light: 0x8F5200, dark: 0xFFB84D)
        static let danger = Color(light: 0xB4281C, dark: 0xFF8A7A)
        // NWS alerts
        static let nwsWarning = Color(light: 0xB4281C, dark: 0xFF8A7A)
        static let nwsWarningFill = Color(light: 0xF8EAE8, dark: 0x362A33)
        static let nwsWatch = Color(light: 0xA64B00, dark: 0xFFA35C)
        static let nwsWatchFill = Color(light: 0xF6EDE6, dark: 0x362E2F)
        static let nwsAdvisory = Color(light: 0x7A5B00, dark: 0xF2CC5B)
        static let nwsAdvisoryFill = Color(light: 0xF2EFE6, dark: 0x34352E)
        static let nwsStatement = Color(light: 0x46586E, dark: 0xABB9CA)
        static let nwsStatementFill = Color(light: 0xECEEF0, dark: 0x293240)
        // Terrain
        static let terrainBeginner = Color(light: 0x2E9E4F, dark: 0x3DB866)
        static let terrainIntermediate = Color(light: 0x2F6FE0, dark: 0x5C93F5)
        static let terrainAdvanced = Color(light: 0x1D2330, dark: 0xD5DDEA)
        static let terrainExpert = Color(light: 0xB3261E, dark: 0xF2705F)
        // Passes
        static let epic = Color(light: 0x1F3B73, dark: 0x2C4F96)
        static let ikon = Color(light: 0x111827, dark: 0xE5E7EB)
        static let onIkon = Color(light: 0xFFFFFF, dark: 0x111827)
        static let indy = Color(light: 0x0F766E, dark: 0x12806F)
        // Models
        static let hrrr = Color(light: 0x257DE0, dark: 0x338CED)
        static let nbm = Color(light: 0xF47230, dark: 0xE76624)
        static let ecmwf = Color(light: 0x00B894, dark: 0x00A888)
        static let gfs = Color(light: 0xF2A600, dark: 0xD28E05)
        static let canadian = Color(light: 0xEE7FAC, dark: 0xE24D8B)
        static let icon = Color(light: 0x008A17, dark: 0x0AAC23)
        static let ukmo = Color(light: 0x6A4CE2, dark: 0x9887EF)
        // Derived
        static let heroInk = Color.white, heroInk2 = Color.white.opacity(0.86)
        static let heroGlass = Color.white.opacity(0.14), heroGlassLine = Color.white.opacity(0.28)
        /// Avalanche danger, index 0 = level 1. Never themed.
        static let avalanche: [Color] = [0x50B848, 0xFFF200, 0xF7941E, 0xED1C24, 0x231F20].map { Color(hex: $0) }
        static let avalancheInk: [Color] = [0x111111, 0x111111, 0x111111, 0xFFFFFF, 0xFFFFFF].map { Color(hex: $0) }
        static func amount(_ inches: Double) -> Color {
            let v = inches >= 0.95 ? inches.rounded() : inches
            return v >= 12 ? powderDeep : v >= 6 ? powder : v >= 3 ? amt3 : v >= 1 ? amt1 : amt0
        }
    }
    enum Space { static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32 }
    enum Radius { static let chip: CGFloat = 6, tile: CGFloat = 12, card: CGFloat = 18, sheet: CGFloat = 24 }
    enum Stake { static let powder = 6.0, deep = 12.0, minDomain = 6.0 }
    static let minTarget: CGFloat = 44
}

// MARK: - Helpers built on the tokens. Plain strings only: the widget compiles this file without Engine.

private extension Color {
    init(light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark, opacity: darkOpacity)) : UIColor(Color(hex: light, opacity: lightOpacity)) })
    }
}

extension SnowTheme.C {
    // Ridges behind the hero (02 §1.2); the nearest one is the canvas itself, so the header ends in a snowfield.
    static let ridgeFar = Color(light: 0xFFFFFF, 0.14, dark: 0x94A3B8, 0.12)
    static let ridgeMid = Color(light: 0xFFFFFF, 0.24, dark: 0x94A3B8, 0.20)
    static let ridgeCap = Color(light: 0xFFFFFF, 0.55, dark: 0xE2E8F0, 0.45)
    static let ridgeNear = canvas
    static let liftHours = Color(light: 0x0A5FC2, 0.06, dark: 0x6CB4FF, 0.10)
    static let thaw = Color(light: 0xB4281C, 0.12, dark: 0xFF8A7A, 0.18)

    /// "t-wet" | "t-med" | "t-light" | "t-dry", as in upcoming.json. Unknown or nil reads as medium.
    static func snowType(_ code: String?) -> Color {
        switch code { case "t-wet": typeWet; case "t-light": typeLight; case "t-dry": typeDry; default: typeMedium }
    }
    /// By Open-Meteo model name. The two AI reference models, and anything new, are `ink3`.
    static func model(_ id: String) -> Color {
        switch id {
        case "ncep_hrrr_conus": hrrr
        case "ncep_nbm_conus": nbm
        case "ecmwf_ifs": ecmwf
        case "gfs_global": gfs
        case "gem_seamless": canadian
        case "icon_seamless": icon
        case "ukmo_seamless": ukmo
        default: ink3
        }
    }
    /// Road status 0–3 (02 §1.2); nil is unknown, drawn as a hollow ring.
    static func road(_ severity: Int?) -> Color {
        switch severity { case 0: good; case 1: nwsAdvisory; case 2: warn; case 3: danger; default: ink3 }
    }
    /// Text color for a snow total: powder tones from 6", plain ink below.
    static func amountText(_ inches: Double) -> Color { SnowTheme.isPowder(inches) ? amount(inches) : ink }
}

extension SnowTheme {
    /// 02 §1.4. Every number also gets `.monospacedDigit()`.
    enum F {
        static let bigNumber = Font.system(.largeTitle, design: .rounded, weight: .bold)
        static let tileNumber = Font.system(.title2, design: .rounded, weight: .bold)
        static let rowNumber = Font.system(.title3, design: .rounded, weight: .bold)
        static let resortName = Font.system(.title, weight: .bold)
        static let cardTitle = Font.headline
        static let body = Font.subheadline
        static let label = Font.footnote
        static let caption = Font.caption
    }
    static let heroGradient = LinearGradient(stops: [.init(color: C.heroTop, location: 0), .init(color: C.heroMid, location: 0.55), .init(color: C.heroBottom, location: 1)],
                                             startPoint: .top, endPoint: .bottom)
    /// Powder by the printed number, so 5.96", shown as 6", counts.
    static func isPowder(_ inches: Double) -> Bool { WebMath.round(inches) >= Stake.powder }

    /// Short label (02 §1.2), the Differentiate Without Color initial, and the words VoiceOver says.
    static func snowTypeName(_ code: String?) -> (label: String, initial: String, spoken: String)? {
        switch code {
        case "t-wet": ("Heavy", "H", "heavy, wet snow")
        case "t-med": ("Medium", "M", "medium density snow")
        case "t-light": ("Light", "L", "light snow")
        case "t-dry": ("Dry powder", "D", "light and dry powder")
        default: nil
        }
    }
}
