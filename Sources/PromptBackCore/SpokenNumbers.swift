import Foundation

/// Spells out numbers as words for voices that can't read digits. Kokoro has no number
/// handling: "47" reaches its letter guesser and comes out as "eks-ks". The Apple voice
/// reads digits itself and doesn't need this.
public enum SpokenNumbers {
    public static func expand(_ text: String) -> String {
        var s = text
        // ISO dates first, so their dashes don't read as ranges: 2026-12-14 → December 14, 2026.
        s = replace(#"\b(\d{4})-(\d{2})-(\d{2})\b"#, in: s) { m in
            guard let month = Int(m[2]), let day = Int(m[3]), (1...12).contains(month), (1...31).contains(day)
            else { return m[0] }
            return "\(monthNames[month - 1]) \(ordinal(day)), \(year(m[1]))"
        }
        // Thousands separators: 1,500 → 1500.
        s = replace(#"(?<=\d),(?=\d{3}\b)"#, in: s) { _ in "" }
        // Money with an optional scale: $1.2M, $35k, $5.99, €20, £3 billion.
        s = replace(#"([$€£])(\d+(?:\.\d+)?)(?:\s?(k|K|M|B|bn|thousand|million|billion|trillion)\b)?"#, in: s) { m in
            let unit = ["$": "dollars", "€": "euros", "£": "pounds"][m[1]] ?? ""
            let scale = ["k": "thousand", "K": "thousand", "M": "million", "B": "billion", "bn": "billion"][m[3]] ?? m[3]
            if scale.isEmpty, let dot = m[2].firstIndex(of: "."), m[2][m[2].index(after: dot)...].count == 2,
               let whole = Int(m[2][..<dot]), let cents = Int(m[2][m[2].index(after: dot)...]), unit == "dollars" {
                return cents == 0 ? "\(cardinal(whole)) dollars" : "\(cardinal(whole)) dollars and \(cardinal(cents)) cents"
            }
            return [number(m[2]), scale, unit].filter { !$0.isEmpty }.joined(separator: " ")
        }
        // Times: 7:59, 10:05am.
        s = replace(#"\b(\d{1,2}):(\d{2})\s?(am|pm|AM|PM)?\b"#, in: s) { m in
            guard let h = Int(m[1]), let min = Int(m[2]), h < 24, min < 60 else { return m[0] }
            let minutes = min == 0 ? (m[3].isEmpty ? "o'clock" : "") : min < 10 ? "oh \(cardinal(min))" : cardinal(min)
            let suffix = m[3].isEmpty ? "" : m[3].lowercased() == "am" ? "A M" : "P M"
            return [cardinal(h), minutes, suffix].filter { !$0.isEmpty }.joined(separator: " ")
        }
        // Version numbers and other dotted runs: 1.0.3 → one point zero point three.
        s = replace(#"\b\d+(?:\.\d+){2,}\b"#, in: s) { m in
            m[0].split(separator: ".").map { cardinal(Int($0) ?? 0) }.joined(separator: " point ")
        }
        // Ranges: 2-3, 10–20.
        s = replace(#"(?<![\w.])(\d+(?:\.\d+)?)\s?[-–]\s?(\d+(?:\.\d+)?)(?![\w.])"#, in: s) { m in
            "\(number(m[1])) to \(number(m[2]))"
        }
        s = replace(#"(\d+(?:\.\d+)?)\s?%"#, in: s) { m in "\(number(m[1])) percent" }
        s = replace(#"\b(\d+(?:\.\d+)?)x\b"#, in: s) { m in "\(number(m[1])) times" }
        s = replace(#"\b(\d+)(st|nd|rd|th)\b"#, in: s) { m in ordinal(Int(m[1]) ?? 0) }
        // Years read in pairs: 1999 → nineteen ninety-nine, 2026 → twenty twenty-six.
        s = replace(#"(?<![\d.,])\b(19\d\d|20\d\d)\b(?![\d.,]\d)"#, in: s) { m in year(m[1]) }
        // Anything left, including digits stuck to letters (M1, GPT4, 3D).
        s = replace(#"\d+(?:\.\d+)?"#, in: s) { m in " \(number(m[0])) " }
        return s.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" (?=[.,;:!?)])"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let monthNames = ["January", "February", "March", "April", "May", "June", "July",
                                     "August", "September", "October", "November", "December"]

    private static let spellOut: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .spellOut
        return f
    }()

    /// Hyphens become spaces: Kokoro reads "forty-seven" as two words with a pause.
    static func cardinal(_ n: Int) -> String {
        (spellOut.string(from: NSNumber(value: n)) ?? String(n)).replacingOccurrences(of: "-", with: " ")
    }

    /// "47" → forty seven; "3.05" → three point zero five; leading zeros read as digits.
    static func number(_ digits: String) -> String {
        let parts = digits.split(separator: ".", maxSplits: 1).map(String.init)
        let whole: String
        if parts[0].count > 1, parts[0].hasPrefix("0") {
            whole = parts[0].map { cardinal(Int(String($0)) ?? 0) }.joined(separator: " ")
        } else if parts[0].count > 15 {
            whole = parts[0].map { cardinal(Int(String($0)) ?? 0) }.joined(separator: " ")
        } else {
            whole = cardinal(Int(parts[0]) ?? 0)
        }
        guard parts.count == 2 else { return whole }
        return whole + " point " + parts[1].map { cardinal(Int(String($0)) ?? 0) }.joined(separator: " ")
    }

    static func ordinal(_ n: Int) -> String {
        let words = cardinal(n).split(separator: " ").map(String.init)
        guard let last = words.last else { return String(n) }
        let irregular = ["one": "first", "two": "second", "three": "third", "five": "fifth", "eight": "eighth",
                         "nine": "ninth", "twelve": "twelfth"]
        let lastOrdinal: String
        if let w = irregular[last] { lastOrdinal = w }
        else if last.hasSuffix("y") { lastOrdinal = String(last.dropLast()) + "ieth" }
        else { lastOrdinal = last + "th" }
        return (words.dropLast() + [lastOrdinal]).joined(separator: " ")
    }

    static func year(_ digits: String) -> String {
        guard let y = Int(digits) else { return digits }
        let hi = y / 100, lo = y % 100
        if lo == 0 { return hi % 10 == 0 ? cardinal(y) : "\(cardinal(hi)) hundred" } // 2000, 1900
        if y >= 2000 && y < 2010 { return cardinal(y) }                               // two thousand nine
        return "\(cardinal(hi)) \(lo < 10 ? "oh " : "")\(cardinal(lo))"
    }

    /// Replaces each match of `pattern` with `transform`'s result. The transform gets the
    /// whole match at [0] and each group after it ("" for a group that didn't take part).
    private static func replace(_ pattern: String, in text: String, _ transform: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += transform(groups)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}
