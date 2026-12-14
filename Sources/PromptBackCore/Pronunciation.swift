import Foundation

/// A word and how to say it, spelled the way it sounds: "KelOS" said as "Kell oh ess".
public struct Pronunciation: Codable, Equatable, Identifiable {
    public var id: UUID
    public var word: String
    public var sayAs: String

    public init(id: UUID = UUID(), word: String, sayAs: String) {
        self.id = id
        self.word = word
        self.sayAs = sayAs
    }

    /// Swaps each listed word for its spoken form before the voice reads `text`. Matching
    /// ignores case and takes whole words only, so "KelOS's" changes and "KelOSX" doesn't.
    /// Longer words go first, so "PromptBack" wins over a separate entry for "Prompt".
    public static func apply(_ list: [Pronunciation], to text: String) -> String {
        var out = text
        for p in list.sorted(by: { $0.word.count > $1.word.count }) {
            let word = p.word.trimmingCharacters(in: .whitespacesAndNewlines)
            let say = p.sayAs.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, !say.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: say))
        }
        return out
    }
}
