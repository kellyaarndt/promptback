import Foundation
import NaturalLanguage

/// One spoken unit. `range` is a UTF-16 range in the full cleaned text, which is
/// what NSTextView and AVSpeechSynthesizer both use.
public struct Sentence: Equatable {
    public let range: NSRange
    public let text: String

    public init(range: NSRange, text: String) {
        self.range = range
        self.text = text
    }
}

public enum SentenceSplitter {
    /// Splits by paragraph (line) first, then by sentence inside each line, so bullets
    /// never merge into one long utterance.
    public static func split(_ text: String) -> [Sentence] {
        let ns = text as NSString
        var result: [Sentence] = []
        let tokenizer = NLTokenizer(unit: .sentence)

        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { para, paraRange, _, _ in
            guard let para = para, !para.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            tokenizer.string = para
            tokenizer.enumerateTokens(in: para.startIndex..<para.endIndex) { r, _ in
                let local = NSRange(r, in: para)
                let raw = (para as NSString).substring(with: local)
                let lead = raw.prefix(while: { $0.isWhitespace }).utf16.count
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let range = NSRange(location: paraRange.location + local.location + lead, length: trimmed.utf16.count)
                    result.append(Sentence(range: range, text: trimmed))
                }
                return true
            }
        }
        return result
    }

    /// Index of the sentence that contains a character offset, or the nearest one before it.
    public static func index(containing location: Int, in sentences: [Sentence]) -> Int? {
        guard !sentences.isEmpty else { return nil }
        var best = 0
        for (i, s) in sentences.enumerated() {
            if s.range.location <= location { best = i } else { break }
        }
        return best
    }
}

/// Sections for "skip to next section", like tracks in a music player.
public enum Sections {
    /// Sentence indices where sections start. Headings define sections when the reply has
    /// at least two; otherwise each block separated by a blank line is a section.
    public static func starts(text: String, headingOffsets: [Int], sentences: [Sentence]) -> [Int] {
        guard !sentences.isEmpty else { return [] }
        let headings = Set(headingOffsets)
        var byHeading: Set<Int> = [0]
        for (i, s) in sentences.enumerated() where headings.contains(s.range.location) { byHeading.insert(i) }
        if byHeading.count >= 2 { return byHeading.sorted() }

        let ns = text as NSString
        var byBlock: [Int] = [0]
        for i in 1..<sentences.count {
            let prevEnd = NSMaxRange(sentences[i - 1].range)
            let gap = ns.substring(with: NSRange(location: prevEnd, length: sentences[i].range.location - prevEnd))
            if gap.contains("\n\n") { byBlock.append(i) }
        }
        return byBlock
    }
}

/// Lines up the words in a sentence's text with the words a voice actually spoke, so the
/// read-along highlight follows the audio. Spoken and written words don't always match one
/// to one ("26" is spoken as two words), so a mismatch falls back to matching by position.
public enum WordTiming {
    /// UTF-16 ranges of the words in `text`.
    public static func wordRanges(_ text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        let ns = text as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { _, r, _, _ in
            ranges.append(r)
        }
        return ranges
    }

    /// Start times estimated from the clip's length when the voice gives no timings:
    /// each word gets time in proportion to its length, plus a little for the gap after it.
    public static func estimatedStarts(wordRanges: [NSRange], duration: Double, leadIn: Double = 0.05, tail: Double = 0.15) -> [Double] {
        guard !wordRanges.isEmpty, duration > 0 else { return [] }
        let weights = wordRanges.map { Double($0.length) + 1.5 }
        let total = weights.reduce(0, +)
        let span = max(duration - leadIn - tail, duration * 0.5)
        var t = min(leadIn, duration * 0.1)
        return weights.map { w in
            defer { t += span * w / total }
            return t
        }
    }

    /// Start time, in seconds, for each written word.
    public static func starts(wordRanges: [NSRange], spoken: [(start: Double, end: Double)]) -> [Double] {
        guard !wordRanges.isEmpty, !spoken.isEmpty else { return [] }
        if wordRanges.count == spoken.count { return spoken.map(\.start) }

        // Place each written word by how far through the sentence it is (by characters),
        // then snap to the nearest spoken word start.
        let total = Double(wordRanges.reduce(0) { $0 + $1.length })
        let first = spoken.first!.start
        let span = max(spoken.last!.end - first, 0.001)
        var before = 0.0
        return wordRanges.map { r in
            let estimate = first + span * (before / max(total, 1))
            before += Double(r.length)
            return spoken.min(by: { abs($0.start - estimate) < abs($1.start - estimate) })!.start
        }
    }
}
