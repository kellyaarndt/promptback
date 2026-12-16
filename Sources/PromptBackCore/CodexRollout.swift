import Foundation

/// Reads a Codex session log (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`), written by
/// the ChatGPT app's Codex and the Codex CLI. The format isn't a documented API; this
/// reads only what it needs and skips anything it doesn't recognize.
///
/// A turn runs from `task_started` to `task_complete`. Its reply is the assistant's
/// final-answer text (progress notes are skipped); its prompt is what you typed, with the
/// context Codex adds (AGENTS.md, environment details) left out. Feed it lines as the file
/// grows; only new lines are read.
public struct CodexRollout: ReplyLog {
    public struct Meta: Equatable {
        public let threadId: String
        public let cwd: String?
        /// Written by the ChatGPT app rather than the CLI.
        public let isDesktop: Bool
        /// A background helper thread (a reviewer or sub-agent), not one you work in.
        public let isHelper: Bool
        /// A regular ChatGPT chat in the app, rather than a Codex thread. The app logs both.
        public let isChatGPT: Bool
    }

    public enum Event: Equatable {
        case prompt(String, Date?)
        case reply(String, Date?)
    }

    public private(set) var meta: Meta?
    public private(set) var finalReplies: [TranscriptReplies.Reply] = []
    /// Set to collect `events` as lines arrive; off when only the reply list is wanted.
    public var collectEvents = false
    public private(set) var events: [Event] = []

    private var prompts: [String] = []
    private var finals: [String] = []
    private var lastText: String?

    public init() {}

    public var replies: [String] { finalReplies.map(\.text) }

    public mutating func takeEvents() -> [Event] {
        defer { events = [] }
        return events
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

    private static let marks = [#""type":"session_meta""#, #""type":"message""#, #""type":"task_started""#,
                                #""type":"task_complete""#, #""type":"turn_aborted""#].map { Array($0.utf8) }

    private mutating func line(_ bytes: UnsafeBufferPointer<UInt8>) {
        // Most lines are tool calls, reasoning and token counts; skip them unparsed.
        guard Self.marks.contains(where: { Self.contains(bytes, $0) }),
              let entry = try? JSONSerialization.jsonObject(with: Data(buffer: bytes)) as? [String: Any],
              let payload = entry["payload"] as? [String: Any] else { return }
        let date = TranscriptReplies.date(entry["timestamp"])
        switch (entry["type"] as? String, payload["type"] as? String) {
        case ("session_meta", _):
            guard let id = payload["id"] as? String else { return }
            let originator = (payload["originator"] as? String ?? "").lowercased()
            let helper = payload["source"] is [String: Any]
                || ["guardian_review", "subagent"].contains(payload["thread_source"] as? String ?? "")
            meta = Meta(threadId: id, cwd: payload["cwd"] as? String,
                        isDesktop: originator.contains("desktop"), isHelper: helper,
                        isChatGPT: originator.contains("work"))
        case ("event_msg", "task_started"):
            prompts = []; finals = []; lastText = nil
        case ("event_msg", "turn_aborted"):
            prompts = []; finals = []; lastText = nil
        case ("response_item", "message"):
            let blocks = payload["content"] as? [[String: Any]] ?? []
            switch payload["role"] as? String {
            case "user":
                let raw = blocks.filter { $0["type"] as? String == "input_text" }.compactMap { $0["text"] as? String }.joined(separator: " ")
                guard let prompt = Self.promptText(raw) else { return }
                prompts.append(prompt)
                if collectEvents { events.append(.prompt(prompt, date)) }
            case "assistant":
                let text = blocks.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String }.joined()
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if payload["phase"] as? String == "final_answer" { finals.append(text) }
                if payload["phase"] as? String != "commentary" { lastText = text }
            default:
                return
            }
        case ("event_msg", "task_complete"):
            let last = (payload["last_agent_message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let text = !finals.isEmpty ? finals.joined(separator: "\n\n") : (!last.isEmpty ? last : (lastText ?? ""))
            defer { prompts = []; finals = []; lastText = nil }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            finalReplies.append(TranscriptReplies.Reply(prompt: prompts.joined(separator: " "), text: text, date: date))
            if collectEvents { events.append(.reply(text, date)) }
        default:
            return
        }
    }

    /// What you typed, or nil for context Codex adds on its own.
    static func promptText(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("# AGENTS.md instructions") { return nil }
        // Attachments come first as a list of files; what you typed follows "## My request".
        if trimmed.hasPrefix("# Files mentioned by the user:"), let r = trimmed.range(of: "\n## My request"),
           let nl = trimmed[r.upperBound...].firstIndex(of: "\n") {
            trimmed = String(trimmed[trimmed.index(after: nl)...])
        }
        let untagged = trimmed.replacingOccurrences(of: #"<([a-zA-Z][\w-]*)[^>]*>[\s\S]*?</\1>"#, with: " ", options: .regularExpression)
        let text = untagged.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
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

/// A conversation file that yields final replies as it's read.
public protocol ReplyLog {
    init()
    mutating func feed(_ data: Data) -> Int
    var finalReplies: [TranscriptReplies.Reply] { get }
}

extension TranscriptReplies: ReplyLog {}
