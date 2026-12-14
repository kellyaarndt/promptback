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
    private var turns: [(text: String, date: Date?)?] = []
    private var lastMessageId: String?

    public init() {}

    /// Final replies so far, oldest first. The last one may belong to a turn still running.
    public var replies: [String] { turns.compactMap { $0?.text } }

    /// Final replies with when each was written (from the entry's timestamp, when present).
    public var datedReplies: [(text: String, date: Date?)] { turns.compactMap { $0 } }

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
            if typed { turns.append(nil); lastMessageId = nil }
        case "assistant":
            guard !turns.isEmpty, let blocks = content as? [[String: Any]] else { return }
            let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // One message can arrive as several entries; join their text.
            let id = message["id"] as? String
            let date = Self.date(entry["timestamp"])
            if let id, id == lastMessageId, let earlier = turns[turns.count - 1] {
                turns[turns.count - 1] = (earlier.text + text, date ?? earlier.date)
            } else {
                turns[turns.count - 1] = (text, date)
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
