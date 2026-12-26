import Foundation

/// avalanche.org's one map of every US zone. Kept 60 minutes in memory, never on disk.
actor AvalancheClient: AvalancheRepository {
    struct Zone: Sendable { let polygons: [[[[Double]]]], info: AvalancheZone }            // polygon → rings (outline first, then holes) → [lon, lat]
    private let http: any HTTPClient, now: @Sendable () -> Date
    private var layer: Remembered<[Zone]>?
    init(http: any HTTPClient, now: @escaping @Sendable () -> Date = { .now }) { self.http = http; self.now = now }

    /// Nil when no US zone covers or nearly touches the mountain, as in Canada.
    func zone(_ r: Resort) async throws -> AvalancheZone? {
        if let layer, layer.fresh(now(), 3600) { return Self.pick(layer.value, lat: r.lat, lon: r.lon) }
        let (data, _) = try await http.data(URL(string: "https://api.avalanche.org/v2/public/products/map-layer")!, headers: [:], timeout: 20, tries: 1)
        let zones = try Self.zones(data)
        layer = Remembered(value: zones, at: now())
        return Self.pick(zones, lat: r.lat, lon: r.lon)
    }

    // MARK: Which zone

    /// The zone around the point, else the one with the nearest corner under 0.3° away.
    static func pick(_ zones: [Zone], lat: Double, lon: Double) -> AvalancheZone? {
        if let around = zones.first(where: { $0.polygons.contains { contains($0, lat, lon) } }) { return around.info }
        var best: (AvalancheZone, Double)?
        for z in zones {
            for p in z.polygons.joined().joined() {
                let d = (p[0] - lon) * (p[0] - lon) + (p[1] - lat) * (p[1] - lat)
                if d < best?.1 ?? (0.3 * 0.3) { best = (z.info, d) }
            }
        }
        return best?.0
    }
    private static func contains(_ rings: [[[Double]]], _ lat: Double, _ lon: Double) -> Bool {
        func inside(_ ring: [[Double]]) -> Bool {
            var odd = false, j = ring.count - 1
            for i in ring.indices {
                let (xi, yi, xj, yj) = (ring[i][0], ring[i][1], ring[j][0], ring[j][1])
                if (yi > lat) != (yj > lat), lon < (xj - xi) * (lat - yi) / (yj - yi) + xi { odd.toggle() }
                j = i
            }
            return odd
        }
        guard let outline = rings.first else { return false }
        return inside(outline) && !rings.dropFirst().contains(where: inside)
    }

    // MARK: Decoding, one zone at a time

    private struct Layer: Decodable { let features: [Feature] }
    private struct Feature: Decodable {
        struct Geometry: Decodable {
            let polygons: [[[[Double]]]]
            enum CodingKeys: CodingKey { case type, coordinates }
            init(from d: Decoder) throws {
                let c = try d.container(keyedBy: CodingKeys.self)
                switch try c.decode(String.self, forKey: .type) {
                case "Polygon": polygons = [try c.decode([[[Double]]].self, forKey: .coordinates)]
                case "MultiPolygon": polygons = try c.decode([[[[Double]]]].self, forKey: .coordinates)
                default: polygons = []
                }
                guard polygons.joined().joined().allSatisfy({ $0.count >= 2 }) else { throw ServiceError.badData }
            }
        }
        struct Properties: Decodable { let name: String?, center: String?, danger_level: Int?, off_season: Bool?, color: String?, travel_advice: String?, link: String? }
        let geometry: Geometry?, properties: Properties?
        enum CodingKeys: CodingKey { case geometry, properties }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            geometry = try? c.decode(Geometry.self, forKey: .geometry); properties = try? c.decode(Properties.self, forKey: .properties)
        }
    }
    static func zones(_ json: Data) throws -> [Zone] {
        guard let layer = try? JSONDecoder().decode(Layer.self, from: json) else { throw ServiceError.badData }
        return layer.features.compactMap { f in
            guard let g = f.geometry, !g.polygons.isEmpty, let p = f.properties else { return nil }
            let level = (p.danger_level ?? -1), color = p.color?.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil ? p.color : nil
            return Zone(polygons: g.polygons, info: AvalancheZone(name: p.name ?? "", center: p.center ?? "", level: (1...5).contains(level) ? level : level == 0 ? 0 : -1, offSeason: p.off_season ?? false, colorHex: color,
                                                                  advice: p.travel_advice.flatMap(SafeHTML.text), link: SafeHTML.webLink(p.link) ?? URL(string: "https://avalanche.org/")))
        }
    }
}

/// Reads HTML written by strangers as plain text with bold, italic and web links. Nothing in it can run, load or restyle:
/// NSAttributedString's own HTML importer can fetch remote content, so it is never used.
enum SafeHTML {
    private static let silent: Set<String> = ["script", "style", "template", "noscript"]
    private static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’",
                                                  "ldquo": "“", "rdquo": "”", "hellip": "…", "deg": "°", "bull": "•", "middot": "·", "frac12": "½", "frac14": "¼", "frac34": "¾", "eacute": "é"]

    static func webLink(_ href: String?) -> URL? {
        guard let href = href?.trimmingCharacters(in: .whitespacesAndNewlines), href.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil,
              let url = URL(string: href), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// Nil when there is no text left. Paragraphs are a blank line apart; list items start with "• ".
    static func text(_ html: String) -> AttributedString? {
        var out = AttributedString(), bold = 0, italic = 0, links: [URL?] = [], pendingSpace = false, breaks = 0, bullet = false
        func add(_ raw: Substring) {
            for (i, word) in entities(raw).split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).enumerated() {
                if i > 0 { pendingSpace = true }
                guard !word.isEmpty else { continue }
                if out.characters.isEmpty == false { if breaks > 0 { out += AttributedString(String(repeating: "\n", count: breaks)) } else if pendingSpace, !bullet { out += AttributedString(" ") } }
                if bullet { out += AttributedString("• ") }
                pendingSpace = false; breaks = 0; bullet = false
                var piece = AttributedString(String(word)), style: InlinePresentationIntent = []
                if bold > 0 { style.insert(.stronglyEmphasized) }
                if italic > 0 { style.insert(.emphasized) }
                if !style.isEmpty { piece.inlinePresentationIntent = style }
                if let link = links.last ?? nil { piece.link = link }
                out += piece
            }
        }
        var rest = Substring(html)
        while let lt = rest.firstIndex(of: "<") {
            add(rest[..<lt])
            rest = rest[lt...]
            if rest.hasPrefix("<!--") { rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""; continue }
            let after = rest.dropFirst().first
            guard after?.isLetter == true || after == "/" || after == "!" || after == "?" else { add("<"); rest = rest.dropFirst(); continue }     // "slopes < 30°"
            guard let gt = end(of: rest) else { rest = ""; break }
            let body = rest[rest.index(after: lt)..<gt]
            rest = rest[rest.index(after: gt)...]
            let closing = body.hasPrefix("/"), name = body.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
            if silent.contains(name), !closing {
                rest = rest.range(of: "</\(name)", options: .caseInsensitive).map { rest[$0.lowerBound...] } ?? ""
                continue
            }
            switch name {
            case "b", "strong": bold = max(0, bold + (closing ? -1 : 1))
            case "i", "em": italic = max(0, italic + (closing ? -1 : 1))
            case "a": if closing { _ = links.popLast() } else { links.append(webLink(href(in: body))) }
            case "br": breaks = min(2, breaks + 1)
            case "li": breaks = max(breaks, 1); bullet = !closing
            case "p", "ul", "ol", "div", "h1", "h2", "h3", "h4", "h5", "h6": breaks = name == "p" || name.hasPrefix("h") ? 2 : max(breaks, 1)
            default: break
            }
        }
        add(rest)
        return out.characters.isEmpty ? nil : out
    }
    /// The tag's ">", ignoring any inside quotes.
    private static func end(of tag: Substring) -> Substring.Index? {
        var quote: Character?
        for i in tag.indices {
            let c = tag[i]
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == ">" { return i }
        }
        return tag.firstIndex(of: ">")                           // a stray quote: end at the first one after all
    }
    private static func href(in tag: Substring) -> String? {
        guard let m = tag.range(of: #"\shref\s*=\s*("[^"]*"|'[^']*'|[^\s"'>]+)"#, options: [.regularExpression, .caseInsensitive]), let eq = tag[m].firstIndex(of: "=") else { return nil }
        return entities(tag[tag.index(after: eq)..<m.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r\"'"))
    }
    private static func entities(_ s: Substring) -> String {
        guard s.contains("&") else { return String(s) }
        var out = "", rest = s
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            guard let semi = tail.prefix(10).firstIndex(of: ";") else { out += "&"; rest = tail; continue }
            let name = tail[..<semi]
            var text = named[String(name)]
            if name.hasPrefix("#") {
                let hex = name.dropFirst().first.map { $0 == "x" || $0 == "X" } == true
                text = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10).flatMap(Unicode.Scalar.init).flatMap { $0.value >= 32 ? String(Character($0)) : " " }
            }
            if let text { out += text; rest = tail[tail.index(after: semi)...] } else { out += "&"; rest = tail }
        }
        return out + rest
    }
}
