import Foundation

/// A plain-text check that a reply needs something from you. When it fires, the summary
/// says "Worth a listen" whatever the model decided, so a question is never skipped.
public enum ListenCheck {
    /// Phrases that hand a decision or a step back to you, as whole-word patterns.
    /// "your call" counts only at the end of a clause, so "your Call Center brief" doesn't.
    static let asks = [
        "want me to", "should i", "shall i", "would you like", "do you want", "your call(?=\\s*[.:,;!?)]|\\s*$)",
        "let me know", "which do you prefer", "which would you", "needs? your", "waiting on (you|your)",
        "your go-ahead", "your approval", "before i proceed", "ok(ay)? to proceed", "can you confirm", "please confirm",
    ].compactMap { try? NSRegularExpression(pattern: "\\b(?:\($0))\\b", options: [.caseInsensitive]) }

    /// How many phrase patterns compiled; a self-test checks none were dropped.
    public static var phraseCount: Int { asks.count }

    /// Why the reply needs you, quoting the line that asks, or nil when nothing does.
    /// Only the end counts (the last 600 characters), where the assistant hands back; a question
    /// or phrase quoted earlier in a reply doesn't. Code blocks are ignored.
    public static func reason(_ reply: String, assistant: String = "Claude") -> String? {
        let text = SpeechText.clean(reply)
        let tail = String(text.suffix(600))
        let sentences = SentenceSplitter.split(tail).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let q = sentences.last(where: { $0.hasSuffix("?") }) {
            return "\(assistant) asks: \"\(shorten(q))\""
        }
        func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
            re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        for re in asks where matches(re, tail) {
            guard let line = sentences.last(where: { matches(re, $0) }) else { continue }
            return "\(assistant) needs you: \"\(shorten(line))\""
        }
        return nil
    }

    private static func shorten(_ s: String) -> String {
        s.count > 110 ? String(s.prefix(110)).trimmingCharacters(in: .whitespaces) + "…" : s
    }
}
