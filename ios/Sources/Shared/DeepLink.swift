import Foundation

enum AppTab: String, CaseIterable, Sendable { case forecast, upcoming, favorites, nearby, alerts }          // order and names from 02 §2.1
enum ForecastSection: String, CaseIterable, Sendable { case summary, daily, hourly, models, history, mountain, about }
enum UpcomingMode: String, CaseIterable, Sendable { case rankings, plan, storms, map }

/// Pushed on whichever tab's stack is showing.
enum AppRoute: Hashable, Sendable {
    case compare
    case scoreboard(region: String?)
    case sharedList([String])                        // at most 20 known ids
    case ntfyChannels                                // public ntfy alert channels, pushed from Alerts
}
/// snowforecast://resort/vail?section=daily&day=2026-12-26 · browse?pass=ikon&region=CO · favs?ids=a,b · upcoming · favorites ·
/// nearby · alerts · compare · scoreboard; plus pasted SITE_URL links with the web's #hash forms. Unknown ids give nil.
enum DeepLink: Equatable, Sendable {
    case resort(id: String, section: ForecastSection?, day: DayKey?), tab(AppTab), rankings(pass: PassID?, region: String?), route(AppRoute)
    static let maxShared = 20                        // each card on a shared list loads a forecast

    /// App scheme or SITE_URL#...
    static func parse(_ url: URL, catalog: Catalog) -> DeepLink? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: true), let scheme = c.scheme?.lowercased() else { return nil }
        func query(_ name: String) -> String? { c.queryItems?.first { $0.name == name }?.value }
        if scheme == AppConfig.urlScheme.lowercased() {
            switch c.host?.lowercased() {
            case "resort":
                guard let id = knownID(url.pathComponents.first { $0 != "/" }, catalog) else { return nil }
                return .resort(id: id, section: query("section").flatMap { ForecastSection(rawValue: $0.lowercased()) }, day: query("day").flatMap(validDay))
            case "browse": return rankings(pass: query("pass"), region: query("region"), catalog)
            case "favs": return sharedList(query("ids"), catalog)
            case "compare": return .route(.compare)
            case "scoreboard": return .route(.scoreboard(region: knownRegion(query("region"), catalog)))
            case let host?: return AppTab(rawValue: host).map(DeepLink.tab)
            case nil: return nil
            }
        }
        guard scheme == "https" || scheme == "http", c.host?.lowercased() == AppConfig.siteURL.host()?.lowercased() else { return nil }
        func folder(_ path: String) -> String { path.split(separator: "/").joined(separator: "/") }
        let root = folder(AppConfig.siteURL.path()), path = folder(url.path())
        if path == folder(root + "/scoreboard.html") { return .route(.scoreboard(region: knownRegion(c.fragment, catalog))) }
        guard path == root || path == folder(root + "/index.html") else { return nil }
        // The web leaves the default mountain's name off its address.
        guard let hash = c.percentEncodedFragment, !hash.isEmpty else { return .resort(id: Catalog.defaultResortID, section: nil, day: nil) }
        return parse(hash: hash, catalog: catalog)
    }

    /// app.js parseRoute, plus its list views and mountain names. Takes the text with or without the leading "#".
    static func parse(hash: String, catalog: Catalog) -> DeepLink? {
        var raw = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") { raw.removeFirst() }
        if ["pass=", "region=", "favs="].contains(where: raw.hasPrefix) {
            var values: [String: String] = [:]                   // URLSearchParams: first one wins, "+" is a space
            for pair in raw.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { decode($0.replacingOccurrences(of: "+", with: " ")) }
                if kv.count == 2, values[kv[0]] == nil { values[kv[0]] = kv[1] }
            }
            if let favs = values["favs"] { return sharedList(favs, catalog) }
            return rankings(pass: values["pass"], region: values["region"], catalog)
        }
        let name = decode(raw).lowercased()
        switch name {
        case "favorites": return .tab(.favorites)
        case "upcoming": return .tab(.upcoming)
        case "alerts": return .tab(.alerts)
        case "compare": return .route(.compare)
        default: return knownID(name, catalog).map { .resort(id: $0, section: nil, day: nil) }
        }
    }

    static func appURL(resort id: String) -> URL { URL(string: "\(AppConfig.urlScheme)://resort/\(id)")! }

    /// What the app shares: SITE_URL#vail, #favs=…, #pass=…&region=…. The web has no Nearby page, so that is the plain address.
    func webURL() -> URL {
        switch self {
        case .resort(let id, _, _): return id == Catalog.defaultResortID ? AppConfig.siteURL : Self.page(id)
        case .tab(.forecast), .tab(.nearby): return AppConfig.siteURL
        case .tab(let tab): return Self.page(tab.rawValue)
        case .rankings(let pass, let region):
            let parts = [pass.map { "pass=\($0.rawValue)" }, region.map { "region=\($0)" }].compactMap { $0 }
            return Self.page(parts.isEmpty ? "upcoming" : parts.joined(separator: "&"))
        case .route(.compare): return Self.page("compare")
        case .route(.ntfyChannels): return Self.page("alerts")
        case .route(.sharedList(let ids)): return Self.page("favs=" + ids.prefix(Self.maxShared).joined(separator: ","))
        case .route(.scoreboard(let region)): return Self.page(region ?? "", of: AppConfig.siteURL.appending(path: "scoreboard.html"))
        }
    }

    // MARK: Pieces

    private static func page(_ hash: String, of base: URL = AppConfig.siteURL) -> URL {
        guard !hash.isEmpty, var c = URLComponents(url: base, resolvingAgainstBaseURL: true) else { return base }
        c.fragment = hash
        return c.url ?? base
    }
    private static func decode(_ s: String) -> String { s.removingPercentEncoding ?? s }
    private static func knownID(_ id: String?, _ catalog: Catalog) -> String? { id.map { $0.lowercased() }.flatMap { catalog.byID[$0]?.id } }
    private static func knownRegion(_ code: String?, _ catalog: Catalog) -> String? {
        code.map { $0.uppercased() }.flatMap { c in catalog.states.contains { $0.code == c } ? c : nil }
    }
    /// Unknown passes and states are left out; a link with nothing known left is ignored.
    private static func rankings(pass: String?, region: String?, _ catalog: Catalog) -> DeepLink? {
        let p = pass.flatMap { PassID(rawValue: $0.lowercased()) }, r = knownRegion(region, catalog)
        return p == nil && r == nil ? nil : .rankings(pass: p, region: r)
    }
    private static func sharedList(_ list: String?, _ catalog: Catalog) -> DeepLink? {
        var seen = Set<String>()
        let ids = (list ?? "").split(separator: ",").compactMap { knownID($0.trimmingCharacters(in: .whitespaces), catalog) }.filter { seen.insert($0).inserted }
        return ids.isEmpty ? nil : .route(.sharedList(Array(ids.prefix(maxShared))))
    }
    /// A real date in yyyy-MM-dd, or nil: `WebMath.date` traps on anything else.
    private static func validDay(_ s: String) -> DayKey? {
        let ok = s.wholeMatch(of: /\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])/) != nil
        return ok && WebMath.text(WebMath.date(s)) == s ? s : nil
    }
}
