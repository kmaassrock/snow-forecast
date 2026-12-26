import Foundation

/// JavaScript-style regular expressions over one line of text, so nws.js's patterns can be copied character for character.
private struct Pattern: @unchecked Sendable {                    // NSRegularExpression is immutable and thread-safe
    private let regex: NSRegularExpression
    init(_ pattern: String, ignoringCase: Bool = false) { regex = try! NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : []) }
    func matches(_ s: String) -> Bool { regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    /// The whole match, then its groups; a group that took no part is nil.
    func groups(_ s: String) -> [String?]? {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).map { m in (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } } }
    }
    func replace(_ s: String, with t: String = "") -> String { regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t) }
}
private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

/// The National Weather Service's Area Forecast Discussion (nws.js parseAfd).
enum AFDParser {
    struct Parsed: Hashable, Sendable {
        var office = "", officeLine = "", issuedLine = ""        // "Grand Junction", "Grand Junction CO"
        var sections: [ForecastDiscussion.Section] = [], watches: [String]?
    }
    private static let heading = Pattern(#"^\.([A-Z][A-Z0-9 /&,'-]*?)\s*(\/[^/]*\/|\([^)]*\))?(?:,?\s*Issued\s+(?:at\s+)?([^.]*?))?\s*\.\.\.\s*(.*)$"#)
    private static let skip = Pattern(#"^(AVIATION|MARINE|FIRE WEATHER|HYDROLOGY|CLIMATE|TIDES|COASTAL|BEACH|RIP CURRENT|AIR QUALITY|PRELIMINARY POINT|EQUIPMENT|SPACE WEATHER)"#)
    private static let lead = ["KEY MESSAGES", "SYNOPSIS", "DISCUSSION", "SHORT TERM"]
    private static let tail = Pattern(#"\s+$"#), spaces = Pattern(#"\s+"#), column = Pattern(#"\S {3,}\S"#), bullet = Pattern(#"^[-*]\s+(.*)$"#)
    private static let headline = Pattern(#"^\.\.\..+\.\.\.$"#), dots = Pattern(#"^\.\.\.|\.\.\.$"#), label = Pattern(#"^[^.]{0,60}:$"#)
    private static let officeName = Pattern(#"^National Weather Service\s+(.+)$"#, ignoringCase: true), stateCode = Pattern(#"\s+[A-Z]{2}$"#)
    private static let clock = Pattern(#"^\d{3,4} (AM|PM) "#, ignoringCase: true), issuedAt = Pattern(#"^Issued at\s+"#, ignoringCase: true)
    private static let none = Pattern(#"(^|\.\.\.)\s*None\.?$"#, ignoringCase: true), indented = Pattern(#"^\s"#)

    private struct Draft { let key: String, sub: String; var issued: String, lines: [String] }

    static func parse(_ text: String) -> Parsed {
        var out = Parsed(), drafts: [Draft] = [], open: Draft?
        func close() { if let d = open { drafts.append(d); open = nil } }
        for line in text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n").map({ tail.replace($0) }) {
            let l = line.trimmed
            if l == "$$" { close(); break }                      // the rest is the forecasters' initials
            if let h = heading.groups(line) {
                close()
                open = Draft(key: spaces.replace(h[1]!.trimmed, with: " "), sub: h[2].map { String($0.dropFirst().dropLast()).trimmed } ?? "", issued: h[3] ?? "", lines: [])
                if let first = h[4], !first.isEmpty { open?.lines.append(first) }      // older products start the text on the heading line
                continue
            }
            if l == "&&" { close(); continue }
            guard let section = open else {
                if drafts.isEmpty {
                    if let name = officeName.groups(l), out.officeLine.isEmpty { out.officeLine = name[1]!.trimmed; out.office = stateCode.replace(out.officeLine) }
                    else if !out.officeLine.isEmpty, out.issuedLine.isEmpty, clock.matches(l) { out.issuedLine = l }
                }
                continue
            }
            if section.lines.allSatisfy({ $0.trimmed.isEmpty }), issuedAt.matches(l) { open?.issued = issuedAt.replace(l); continue }
            open?.lines.append(line)
        }
        close()
        for d in drafts {
            if d.key.contains("WATCHES/WARNINGS") { if let w = watches(d.lines) { out.watches = w }; continue }
            if skip.matches(d.key) { continue }
            let blocks = blocks(d.lines)
            if !blocks.isEmpty { out.sections.append(.init(key: d.key, title: sentence(d.key), sub: d.sub, issued: d.issued, blocks: blocks)) }
        }
        return out
    }
    static func parse(_ text: String, cwa: String, issued: Date?, isStale: Bool) -> ForecastDiscussion {
        let p = parse(text)
        return ForecastDiscussion(cwa: cwa, office: p.office.isEmpty ? cwa : p.office, issued: issued, sections: p.sections, watches: p.watches, isStale: isStale)
    }

    /// Shown open; the other sections fold.
    static func lead(_ sections: [ForecastDiscussion.Section]) -> ForecastDiscussion.Section? {
        lead.lazy.compactMap { k in sections.first { $0.key == k } }.first ?? sections.first
    }
    /// Summary's line: the first key message or paragraph, but not a bare "KEY MESSAGES:".
    static func headline(_ sections: [ForecastDiscussion.Section]) -> String {
        for block in lead(sections)?.blocks ?? [] {
            let text: String? = switch block { case .paragraph(let p): p; case .list(let items): items.first; default: nil }
            if let text, !text.isEmpty, !label.matches(text) { return text }
        }
        return ""
    }
    /// "SHORT TERM" → "Short term"
    static func sentence(_ s: String) -> String { s.prefix(1) + s.dropFirst().lowercased() }
    static func productURL(_ cwa: String) -> URL { URL(string: "https://forecast.weather.gov/product.php?site=\(cwa)&issuedby=\(cwa)&product=AFD&format=txt&version=1&glossary=0")! }

    private static func watches(_ lines: [String]) -> [String]? {
        let filled = lines.filter { !$0.trimmed.isEmpty }
        if filled.allSatisfy({ none.matches($0.trimmed) }) { return nil }       // "CO...None." everywhere, or nothing written
        var joined: [String] = []                                               // a state's list wraps onto indented lines
        for raw in filled {
            if indented.matches(raw), let last = joined.last { joined[joined.count - 1] = last + (last.hasSuffix("-") ? "" : " ") + raw.trimmed } else { joined.append(raw.trimmed) }
        }
        return joined.filter { !none.matches($0) }
    }

    private static func blocks(_ lines: [String]) -> [ForecastDiscussion.Block] {
        var out: [ForecastDiscussion.Block] = []
        func add(_ b: ForecastDiscussion.Block) {                               // key messages have blank lines between them: one list, not several
            if case .list(let more) = b, case .list(let had) = out.last { out[out.count - 1] = .list(had + more) } else { out.append(b) }
        }
        for chunk in lines.split(whereSeparator: { $0.trimmed.isEmpty }) {
            if chunk.count >= 2, chunk.filter({ column.matches($0.trimmed) }).count >= 2 { add(.preformatted(chunk.joined(separator: "\n"))); continue }
            var paragraph: [String] = [], list: [String] = []
            func endParagraph() {
                guard !paragraph.isEmpty else { return }
                let t = paragraph.joined(separator: " ")
                add(headline.matches(t) ? .heading(dots.replace(t).trimmed) : .paragraph(t))
                paragraph = []
            }
            for raw in chunk {
                let l = raw.trimmed
                if let b = bullet.groups(l) { endParagraph(); list.append(b[1]!) } else if !list.isEmpty { list[list.count - 1] += " " + l } else { paragraph.append(l) }
            }
            endParagraph()
            if !list.isEmpty { add(.list(list)) }
        }
        return out
    }
}

/// Weather alerts at a mountain (nws.js pickAlerts and the words around them).
enum NWSAlerts {
    struct Paragraph: Hashable, Sendable { let label: String?, text: String }           // "* WHAT...Snow." → What, Snow.
    static let descriptionLimit = 700, instructionLimit = 500

    private struct Answer: Decodable { let features: [Feature]? }
    private struct Feature: Decodable { let properties: Properties?
        init(from d: Decoder) throws { properties = try? d.container(keyedBy: Key.self).decode(Properties.self, forKey: .properties) }
        enum Key: String, CodingKey { case properties } }
    private struct Properties: Decodable {
        struct Reference: Decodable { let identifier: String? }
        let id: String?, event: String?, status: String?, messageType: String?, severity: String?, onset: String?, effective: String?, ends: String?, expires: String?
        let headline: String?, description: String?, instruction: String?, senderName: String?, web: String?, references: [Reference]?
    }

    /// Sea and shore, heat, fire weather, air quality, frost, outlooks, tests and notices that aren't about weather.
    private static let skip = Pattern(#"Small Craft|Gale|Hazardous Seas|Freezing Spray|Hurricane Force Wind|Marine|Brisk Wind|Low Water|Lake Wind|Rip Current|Beach Hazard|High Surf|Coastal|Lakeshore|Tsunami|Heat|Air Quality|Air Stagnation|Red Flag|Fire Weather|Frost|Freeze (Warning|Watch)|Outlook|Short Term Forecast|\bTest\b|Child Abduction|Blue Alert|Law Enforcement|Telephone Outage|Administrative"#, ignoringCase: true)
    private static let atSea = Pattern(#"^Storm (Warning|Watch)$"#, ignoringCase: true)
    private static let warning = Pattern(#"Warning$|Emergency$"#, ignoringCase: true), watch = Pattern(#"Watch$"#, ignoringCase: true), advisory = Pattern(#"Advisory$"#, ignoringCase: true)

    static func kind(_ event: String) -> WeatherAlert.Kind { warning.matches(event) ? .warning : watch.matches(event) ? .watch : advisory.matches(event) ? .advisory : .statement }

    /// The GeoJSON answer → the alerts worth showing, most serious first.
    static func pick(_ json: Data, now: Date) throws -> [WeatherAlert] {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json) else { throw ServiceError.badData }
        let all = (answer.features ?? []).compactMap(\.properties), replaced = Set(all.flatMap { $0.references ?? [] }.compactMap(\.identifier))
        var seen = Set<String>(), out: [WeatherAlert] = []
        for p in all {
            let event = (p.event ?? "").trimmed
            guard !event.isEmpty, p.status == "Actual", p.messageType != "Cancel", !replaced.contains(p.id ?? ""), !skip.matches(event), !atSea.matches(event) else { continue }
            if let over = ISOTime.date(p.ends ?? p.expires), over <= now { continue }
            let onset = p.onset ?? p.effective, key = "\(event)|\(onset ?? "null")|\(p.ends ?? "null")"    // once for the zone, once for the county
            guard seen.insert(key).inserted else { continue }
            out.append(WeatherAlert(id: p.id ?? key, event: event, kind: kind(event), severity: p.severity ?? "", onset: ISOTime.date(onset), ends: ISOTime.date(p.ends),
                                    headline: p.headline ?? "", description: p.description ?? "", instruction: p.instruction ?? "", sender: p.senderName ?? "", web: p.web ?? ""))
        }
        func rank(_ a: WeatherAlert) -> (Int, Int, Double) {
            (-a.kind.rawValue, -(["Extreme": 4, "Severe": 3, "Moderate": 2, "Minor": 1][a.severity] ?? 0), a.onset?.timeIntervalSince1970 ?? 0)
        }
        return out.enumerated().sorted { let a = rank($0.element), b = rank($1.element); return a == b ? $0.offset < $1.offset : a < b }.map(\.element)
    }

    /// "until Sat 5 AM", "Sat 5 AM to Sun 11 AM", "from 9 PM today", in the mountain's time.
    static func when(_ a: WeatherAlert, _ zone: TimeZone, now: Date) -> String {
        if let start = a.onset, start > now { return a.ends.map { "\(time(start, zone, now)) to \(time($0, zone, now))" } ?? "from \(time(start, zone, now))" }
        return a.ends.map { "until \(time($0, zone, now))" } ?? "in effect now"
    }
    private static func time(_ t: Date, _ zone: TimeZone, _ now: Date) -> String {
        func text(_ d: Date, _ format: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = zone; f.dateFormat = format
            return f.string(from: d)
        }
        let clock = text(t, "h:mm a").replacingOccurrences(of: ":00", with: "")
        if text(t, "yyyy-MM-dd") == text(now, "yyyy-MM-dd") { return "\(clock) today" }
        return "\(text(t, t.timeIntervalSince(now) > 6 * 86_400 ? "MMM d" : "EEE")) \(clock)"
    }

    private static let gap = Pattern(#"\n\s*\n"#), wrap = Pattern(#"\s*\n\s*"#), shout = Pattern(#"^\.\.\..*\.\.\.$"#), item = Pattern(#"^\*\s*([A-Z][A-Z /]*?)\.\.\.\s*(.*)$"#)
    private static let star = Pattern(#"^\*\s*"#), lastWord = Pattern(#"\s+\S*$"#), ending = Pattern(#"[\s.…]*$"#)

    /// Paragraphs without the hard line breaks, cut at a word near `limit` characters and ended with "…".
    static func paragraphs(_ text: String, limit: Int = .max) -> [Paragraph] {
        var out: [Paragraph] = [], used = 0
        for p in gap.replace(text.replacingOccurrences(of: "\r", with: ""), with: "\u{1}").components(separatedBy: "\u{1}") {
            let p = wrap.replace(p, with: " ").trimmed
            if p.isEmpty || shout.matches(p) { continue }        // "...WARNING IN EFFECT..." repeats the headline
            let m = item.groups(p), next = Paragraph(label: m.map { AFDParser.sentence($0[1]!.trimmed) }, text: m.map { $0[2]! } ?? star.replace(p))
            let length = next.text.utf16.count
            if length > limit - used {
                let room = limit - used
                if room >= 80 || out.isEmpty {
                    out.append(Paragraph(label: next.label, text: lastWord.replace((next.text as NSString).substring(to: min(length, max(room, 80)))) + "…"))
                } else { out[out.count - 1] = Paragraph(label: out.last!.label, text: ending.replace(out.last!.text) + "…") }
                break
            }
            out.append(next); used += length
        }
        return out
    }

    private static let page = Pattern(#"^https?:\/\/((?:[a-z0-9-]+\.)*weather\.gov)(\/[^\s"'<>]+)$"#, ignoringCase: true)
    /// The alert's own page at weather.gov if it gave one, else the forecast page for the spot, which lists its alerts.
    static func link(_ web: String, lat: Double?, lon: Double?) -> URL? {
        if let m = page.groups(web.trimmed), m[2] != "/" { return URL(string: "https://\(m[1]!)\(m[2]!)") }
        guard let lat, let lon else { return nil }
        return URL(string: "https://forecast.weather.gov/MapClick.php?lat=\(WebMath.fixed(lat, 4))&lon=\(WebMath.fixed(lon, 4))")
    }
}
