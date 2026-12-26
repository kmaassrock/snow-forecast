import SwiftUI

extension String {
    /// What VoiceOver should say for printed text: 6–13" → "6 to 13 inches", 11,100′ → "11100 feet", ~4" → "about 4 inches".
    var spoken: String {
        replacingOccurrences(of: "~", with: "about ")
            .replacing(/(\d)–(\d)/) { "\($0.output.1) to \($0.output.2)" }
            .replacing(/(\d),(\d{3})/) { "\($0.output.1)\($0.output.2)" }
            .replacing(/([\d.]+)"/) { $0.output.1 == "1" ? "1 inch" : "\($0.output.1) inches" }
            .replacing(/(\d)′/) { "\($0.output.1) feet" }
            .replacing(/\bmph\b/) { _ in "miles per hour" }
            .replacingOccurrences(of: " · ", with: ", ")
    }
}

extension AttributedString {
    var spoken: String { String(characters).spoken }
}

extension Format {
    /// "Fri Dec 26"
    static func dayAndDate(_ day: DayKey) -> String { weekday(day) + " " + shortDate(day) }
    /// "Thu Dec 25 to Sat Dec 27", or one day when both ends match.
    static func daySpan(_ from: DayKey, _ to: DayKey) -> String { from == to ? dayAndDate(from) : "\(dayAndDate(from)) to \(dayAndDate(to))" }
}
