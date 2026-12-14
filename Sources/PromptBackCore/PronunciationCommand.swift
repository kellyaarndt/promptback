import Foundation

/// Reads a quick fix typed in the player, such as "ElevenLabs as 11 Labs",
/// "KelOS = Kell oh ess" or "say PromptBack like Prompt Back".
public enum PronunciationCommand {
    static let separators = [" should sound like ", " sounds like ", " should be ", " like ", " as ", "=", "->", "→", ":"]
    static let leads = ["pronounce ", "say "]

    /// The word and how to say it, or nil when the text doesn't have both.
    public static func parse(_ input: String) -> (word: String, sayAs: String)? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in leads where text.lowercased().hasPrefix(lead) {
            text = String(text.dropFirst(lead.count))
        }
        let lower = text.lowercased()
        for sep in separators {
            guard let r = lower.range(of: sep) else { continue }
            let i = lower.distance(from: lower.startIndex, to: r.lowerBound)
            let start = text.index(text.startIndex, offsetBy: i)
            let end = text.index(start, offsetBy: sep.count)
            let word = clean(String(text[..<start])), say = clean(String(text[end...]))
            guard !word.isEmpty, !say.isEmpty else { return nil }
            return (word, say)
        }
        return nil
    }

    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’.")))
    }
}
