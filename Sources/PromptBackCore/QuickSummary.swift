import Foundation

/// A summary without a language model, for Macs that can't run Apple Intelligence or
/// when it fails: the opening line of each section, plus the question check for the
/// listen-or-skip call. It only picks lines from the reply; it never rewrites them.
public enum QuickSummary {
    public static func make(_ reply: String) -> (points: [String], worthListening: Bool, reason: String) {
        let cleaned = SpeechText.cleanStructured(reply)
        let sentences = SentenceSplitter.split(cleaned.text).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let starts = Sections.starts(text: cleaned.text, headingOffsets: cleaned.headingOffsets,
                                     sentences: SentenceSplitter.split(cleaned.text))
        // Headings, bold labels and fragments ("Icon", "Code block skipped.") make poor
        // points; a real sentence has a few words and ends like one.
        func usable(_ s: String) -> Bool {
            guard let last = s.last, ".!?…)\"”".contains(last) else { return false }
            return s.split(separator: " ").count >= 5 && s != "Code block skipped."
        }

        var picked: [Int] = []
        let bounds = (starts.isEmpty ? [0] : starts) + [sentences.count]
        for (a, b) in zip(bounds, bounds.dropFirst()) where picked.count < 5 {
            if let i = (a..<b).first(where: { usable(sentences[$0]) }) { picked.append(i) }
        }
        // Few sections: fill from the reply's opening lines.
        for i in sentences.indices where picked.count < 3 && !picked.contains(i) && usable(sentences[i]) {
            picked.append(i)
        }
        let points = picked.sorted().map { shorten(sentences[$0]) }

        if let why = ListenCheck.reason(reply) { return (points, true, why) }
        return (points, false, "Nothing at the end asks you to decide or do anything.")
    }

    private static func shorten(_ s: String) -> String {
        let words = s.split(separator: " ")
        return words.count > 28 ? words.prefix(28).joined(separator: " ") + "…" : s
    }
}
