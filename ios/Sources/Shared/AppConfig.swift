import Foundation

enum AppConfig {                                      // every value comes from Config.xcconfig through Info.plist
    static func info(_ key: String) -> String? { (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 } }
    static let siteURL = info("SiteURL").flatMap(URL.init(string:)) ?? URL(string: "https://kmaassrock.github.io/snow-forecast/")!
    static let urlScheme = info("URLScheme") ?? "snowforecast"
    static let appGroup = info("AppGroup") ?? ""
    static var refreshTaskID: String { (Bundle.main.bundleIdentifier ?? "") + ".refresh" }
    static let userAgent = "SnowForecast-iOS/" + (info("CFBundleShortVersionString") ?? "1")      // never a name or email
}
