import Foundation

enum ResortSearch {
    /// pickNorm: lower case, no accents, "mt" and "st" spelled out, anything else but letters and digits turned into one space.
    static func normalize(_ s: String) -> String {
        let plain = s.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }
        var out = String.UnicodeScalarView()
        for u in spellOut(spellOut(Array(plain), "mt", as: "mount"), "st", as: "saint") {
            if ("a"..."z").contains(u) || ("0"..."9").contains(u) { out.append(u) } else if let last = out.last, last != " " { out.append(" ") }
        }
        if out.last == " " { out.removeLast() }
        return String(out)
    }
    /// Replaces a whole word, and swallows one full stop after it.
    private static func spellOut(_ s: [Unicode.Scalar], _ word: String, as full: String) -> [Unicode.Scalar] {
        func isWord(_ u: Unicode.Scalar) -> Bool { ("a"..."z").contains(u) || ("A"..."Z").contains(u) || ("0"..."9").contains(u) || u == "_" }
        let word = Array(word.unicodeScalars)
        var out: [Unicode.Scalar] = [], i = 0
        while i < s.count {
            guard isWord(s[i]) else { out.append(s[i]); i += 1; continue }
            let end = s[i...].firstIndex { !isWord($0) } ?? s.count
            if s[i..<end].elementsEqual(word) {
                out += full.unicodeScalars
                i = end < s.count && s[end] == "." ? end + 1 : end
            } else { out += s[i..<end]; i = end }
        }
        return out
    }

    /// pickScore: 0 is no match. Every word must appear in the name, region, state or passes; then 4 when the name starts with
    /// the query, 3 when a word of the name starts with its first word, 2 when the name contains it, else 1.
    /// `words` is the normalized query, split at spaces.
    static func score(_ r: Resort, words: [String], catalog: Catalog) -> Int {
        guard let first = words.first else { return 4 }          // an empty search matches everything
        let state = catalog.states.first { $0.code == r.state }?.name ?? "", passes = catalog.passes(for: r.id).compactMap { catalog.passes[$0]?.name }
        let text = normalize("\(r.name) \(r.region) \(state) \(r.state) \(passes.joined(separator: " "))")
        guard words.allSatisfy(text.contains) else { return 0 }
        let name = normalize(r.name), query = words.joined(separator: " ")
        return name.hasPrefix(query) ? 4 : name.split(separator: " ").contains { $0.hasPrefix(first) } ? 3 : name.contains(query) ? 2 : 1
    }

    /// The web's A to Z order. Swift's `<` differs.
    static func byName(_ a: String, _ b: String) -> Bool { nameOrder(a, b) < 0 }
    /// Below zero when `a` comes first, like localeCompare.
    static func nameOrder(_ a: String, _ b: String) -> Int {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive], range: nil, locale: Locale(identifier: "en_US")).rawValue
    }
}
