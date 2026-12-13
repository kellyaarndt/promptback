import Foundation

/// Turns an LLM's markdown reply into text that sounds natural when spoken.
/// The cleaned text is also what the read-along panel shows, so highlight ranges line up.
public enum SpeechText {
    public static let codeBlockPlaceholder = "Code block skipped."

    /// Cleaned text plus where each heading starts (UTF-16 offsets), for section skipping.
    public struct Cleaned: Equatable {
        public let text: String
        public let headingOffsets: [Int]
    }

    public static func clean(_ input: String) -> String { cleanStructured(input).text }

    public static func cleanStructured(_ input: String) -> Cleaned {
        let headingMark: Character = "\u{1}" // stripped below, after its position is recorded
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        var i = 0

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)

            // Fenced code blocks are replaced by one short sentence.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { i += 1 }
                i += 1
                out.append(codeBlockPlaceholder)
                continue
            }

            // Markdown tables are summarized instead of read cell by cell.
            if trimmed.hasPrefix("|") {
                var rows: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(describeTable(rows))
                continue
            }

            i += 1
            if trimmed.isEmpty { out.append(""); continue }
            if isHorizontalRule(trimmed) { continue }

            var line = trimmed
            var structural = false
            var heading = false

            if line.hasPrefix("#") {
                line = String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
                structural = true
                heading = true
            }
            while line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if let r = line.range(of: #"^([-*+•]|\d+[.)])\s+"#, options: .regularExpression) {
                line.removeSubrange(r)
                structural = true
            }
            if let r = line.range(of: #"^\[[ xX]\]\s+"#, options: .regularExpression) {
                line.removeSubrange(r)
            }

            line = cleanInline(line)
            if line.isEmpty { continue }
            // Headings and bullets get a full stop so the voice pauses between them.
            if structural, let last = line.last, !".!?:;".contains(last) { line += "." }
            out.append(heading ? String(headingMark) + line : line)
        }

        var text = out.joined(separator: "\n")
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        var plain = ""
        var offsets: [Int] = []
        var u16 = 0
        for ch in text {
            if ch == headingMark { offsets.append(u16); continue }
            plain.append(ch)
            u16 += String(ch).utf16.count
        }
        return Cleaned(text: plain, headingOffsets: offsets)
    }

    /// Inline markdown: links, emphasis, inline code, URLs, HTML.
    public static func cleanInline(_ s: String) -> String {
        var t = s
        let rules: [(String, String)] = [
            (#"!\[[^\]]*\]\([^)]*\)"#, ""),                       // images
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),                     // [text](url) -> text
            (#"<https?://[^>]+>"#, ""),                            // <https://...>
            (#"https?://[^\s)]+"#, ""),                            // bare URLs
            (#"`([^`]+)`"#, "$1"),                                 // inline code
            (#"\*\*(.+?)\*\*"#, "$1"),                             // bold
            (#"__(.+?)__"#, "$1"),
            (#"~~(.+?)~~"#, "$1"),                                 // strikethrough
            (#"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, "$1"), // *italic*
            (#"(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])"#, "$1"),   // _italic_
            (#"</?[A-Za-z][^>]*>"#, ""),                           // HTML tags
            (#"\s*(→|->|=>)\s*"#, " to "),                          // arrows read as "to"
            (#"[ \t]{2,}"#, " "),
            (#"\s+([,.;:!?])"#, "$1"),                             // no space before punctuation
            (#"\(\s*\)"#, ""),                                     // empty parens left by removed URLs
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func isHorizontalRule(_ s: String) -> Bool {
        s.range(of: #"^([-*_]\s*){3,}$"#, options: .regularExpression) != nil
    }

    static func isTableSeparator(_ s: String) -> Bool {
        s.range(of: #"^\|?[\s:\-|]+$"#, options: .regularExpression) != nil && s.contains("-")
    }

    static func cells(_ row: String) -> [String] {
        row.split(separator: "|", omittingEmptySubsequences: false)
            .map { cleanInline(String($0).trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty }
    }

    static func describeTable(_ rows: [String]) -> String {
        guard let header = rows.first else { return "" }
        let columns = cells(header)
        let dataRows = rows.dropFirst().filter { !isTableSeparator($0) }.count
        let rowWord = dataRows == 1 ? "row" : "rows"
        if columns.isEmpty { return "Table with \(dataRows) \(rowWord)." }
        return "Table with \(dataRows) \(rowWord). Columns: \(columns.joined(separator: ", "))."
    }
}
