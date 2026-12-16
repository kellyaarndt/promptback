import Foundation

/// Reads a session's earlier final replies from Claude Code's conversation file (JSONL),
/// so you can skip back to them after a newer reply replaced the one you were hearing.
/// The file format isn't a documented API; if it changes, only the newest reply (kept
/// from the Stop hook) stays reachable.
///
/// A turn starts with a prompt you typed; its final reply is the text of the last
/// assistant message before the next prompt. Tool results, sub-agent messages and
/// compaction summaries don't start turns. Feed it lines as the file grows: conversation
/// files reach tens of megabytes, so only new lines are read.
public struct TranscriptReplies {
    /// A final reply, the prompt that asked for it, and when the reply was written.
    public struct Reply {
        public let prompt: String
        public let text: String
        public let date: Date?

        public init(prompt: String, text: String, date: Date?) {
            self.prompt = prompt; self.text = text; self.date = date
        }
    }

    private var turns: [(prompt: String, reply: (text: String, date: Date?)?)] = []
    private var lastMessageId: String?

    public init() {}

    /// Final replies so far, oldest first. The last one may belong to a turn still running.
    public var replies: [String] { finalReplies.map(\.text) }

    /// Final replies with their prompts and times, oldest first.
    public var finalReplies: [Reply] {
        turns.compactMap { t in t.reply.map { Reply(prompt: t.prompt, text: $0.text, date: $0.date) } }
    }

    /// The prompt as you'd recognize it: tagged blocks the app adds (command output,
    /// reminders) removed and whitespace collapsed.
    static func promptText(_ content: Any?) -> String {
        let raw: String
        if let s = content as? String { raw = s }
        else if let blocks = content as? [[String: Any]] {
            raw = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ")
        } else { raw = "" }
        let untagged = raw.replacingOccurrences(of: #"<([a-zA-Z][\w-]*)[^>]*>[\s\S]*?</\1>"#, with: " ", options: .regularExpression)
        return untagged.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()

    static func date(_ value: Any?) -> Date? {
        guard let s = value as? String else { return nil }
        return isoFractional.date(from: s) ?? iso.date(from: s)
    }

    public static func finalReplies(jsonl: String) -> [String] {
        var t = TranscriptReplies()
        t.feed(Data(jsonl.utf8))
        return t.replies
    }

    /// Reads complete lines from `data`. Returns how many bytes it used; a trailing partial
    /// line is left for the next call.
    @discardableResult
    public mutating func feed(_ data: Data) -> Int {
        var used = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var start = 0
            for i in 0..<bytes.count where bytes[i] == 10 {
                if i > start { line(UnsafeBufferPointer(rebasing: bytes[start..<i])) }
                start = i + 1
            }
            used = start
        }
        return used
    }

    private static let userMark = Array(#""type":"user""#.utf8)
    private static let assistantMark = Array(#""type":"assistant""#.utf8)
    private static let toolResultMark = Array(#""tool_result""#.utf8)

    private mutating func line(_ bytes: UnsafeBufferPointer<UInt8>) {
        // Most lines are other entry types or large tool results; skip them unparsed.
        let isUser = Self.contains(bytes, Self.userMark)
        guard isUser || Self.contains(bytes, Self.assistantMark) else { return }
        if isUser, Self.contains(bytes, Self.toolResultMark) { return }
        guard let entry = try? JSONSerialization.jsonObject(with: Data(buffer: bytes)) as? [String: Any],
              let type = entry["type"] as? String,
              entry["isSidechain"] as? Bool != true,
              let message = entry["message"] as? [String: Any] else { return }
        let content = message["content"]
        switch type {
        case "user":
            guard entry["isMeta"] as? Bool != true, entry["isCompactSummary"] as? Bool != true else { return }
            let typed = content is String
                || ((content as? [[String: Any]])?.contains { $0["type"] as? String == "text" } ?? false)
            if typed { turns.append((Self.promptText(content), nil)); lastMessageId = nil }
        case "assistant":
            guard !turns.isEmpty, let blocks = content as? [[String: Any]] else { return }
            let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // One message can arrive as several entries; join their text.
            let id = message["id"] as? String
            let date = Self.date(entry["timestamp"])
            let last = turns.count - 1
            if let id, id == lastMessageId, let earlier = turns[last].reply {
                turns[last].reply = (earlier.text + text, date ?? earlier.date)
            } else {
                turns[last].reply = (text, date)
            }
            lastMessageId = id
        default:
            return
        }
    }

    private static func contains(_ hay: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        guard hay.count >= needle.count, let first = needle.first else { return false }
        var i = 0
        let last = hay.count - needle.count
        while i <= last {
            if hay[i] == first {
                var j = 1
                while j < needle.count && hay[i + j] == needle[j] { j += 1 }
                if j == needle.count { return true }
            }
            i += 1
        }
        return false
    }
}
