import Foundation
import PromptBackCore

struct TrackedSession: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case idle, running, done, needsInput, ended }

    var id: String                 // Claude Code session_id
    var host: SessionHost
    var hostSessionId: String?     // Claude desktop's local_... id, used for its deep link
    var tty: String?               // Terminal tab, when known
    var cwd: String?
    var title: String
    var status: Status
    var watched: Bool
    var lastReply: String?         // raw markdown of the final reply
    var replyKey: String?
    var heard: Bool
    var resumeSentence: Int?       // where playback stopped inside the reply
    var updatedAt: Date
    var transcriptPath: String? = nil // Claude Code's conversation file
    var seenInHost: Bool? = nil       // the host's own record was found at least once
}

/// One of a session's replies, for menus.
struct ReplyItem: Identifiable {
    let id: String       // position and reply key; the same text can appear twice
    let key: String
    let text: String
    let preview: String  // the opening words, cleaned for display
    let date: Date?
    let prompt: String   // what you asked, shortened for display; empty when unknown
}

/// Extra context the hook script adds from its environment.
struct HookEnvelope {
    var entrypoint: String?
    var hostSessionId: String?
    var termProgram: String?
    var tty: String?
    /// Set when the host isn't worked out from the hook's environment (Codex).
    var host: SessionHost? = nil
}

/// Tracks every Claude Code session the hook reports, persisted between launches.
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [TrackedSession] = []

    /// Called when a watched session finishes a reply.
    var onWatchedReply: ((TrackedSession) -> Void)?
    /// Called with each prompt a session receives, so a reply sent from PromptBack can be confirmed.
    var onPromptSubmitted: ((_ sessionId: String, _ prompt: String?) -> Void)?
    /// Called with the ids of sessions removed because they were archived or deleted.
    var onRemoved: (([String]) -> Void)?

    private let fileURL = Settings.supportDir.appendingPathComponent("sessions.json")
    private let maxSessions = 40

    /// Each session's replies, oldest first, refreshed in the background so menus can
    /// show them without reading conversation files on the spot.
    @Published private(set) var history: [String: [ReplyItem]] = [:]

    init() {
        load()
        refreshHistory()
    }

    /// Rereads the reply lists for `ids`, or for every session.
    func refreshHistory(_ ids: [String]? = nil) {
        let snapshot = sessions.filter { ids?.contains($0.id) ?? true }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var lists: [String: [ReplyItem]] = [:]
            for s in snapshot {
                lists[s.id] = Self.replies(of: s).enumerated().map { i, r in
                    ReplyItem(id: "\(i)-\(r.key)", key: r.key, text: r.text, preview: Self.preview(r.text), date: r.date,
                              prompt: Self.shorten(r.prompt, 80))
                }
            }
            DispatchQueue.main.async { self?.history.merge(lists) { _, new in new } }
        }
    }

    private static func preview(_ markdown: String) -> String {
        shorten(SpeechText.clean(markdown).split(whereSeparator: \.isWhitespace).joined(separator: " "), 70)
    }

    private static func shorten(_ s: String, _ limit: Int) -> String {
        s.count > limit ? String(s.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    func handle(_ p: HookPayload, _ env: HookEnvelope) {
        var s = sessions.first { $0.id == p.sessionId } ?? TrackedSession(
            id: p.sessionId,
            host: env.host ?? SessionHost.from(entrypoint: env.entrypoint, termProgram: env.termProgram),
            hostSessionId: nil, tty: nil, cwd: p.cwd,
            title: SessionRules.title(sessionTitle: p.sessionTitle, prompt: nil, cwd: p.cwd),
            status: .idle, watched: Settings.shared.watchAllNew,
            lastReply: nil, replyKey: nil, heard: true, resumeSentence: nil, updatedAt: Date())

        if let h = env.hostSessionId, !h.isEmpty { s.hostSessionId = h }
        if let t = env.tty, !t.isEmpty, t != "??" { s.tty = t }
        if let c = p.cwd { s.cwd = c }
        if let tp = p.transcriptPath, !tp.isEmpty { s.transcriptPath = tp }
        if let t = p.sessionTitle, !t.isEmpty { s.title = t }
        s.updatedAt = Date()

        var finishedWatched = false
        switch p.hookEventName {
        case "UserPromptSubmit":
            s.status = .running
            onPromptSubmitted?(s.id, p.prompt)
            if p.sessionTitle == nil, s.title == (s.cwd as NSString?)?.lastPathComponent || s.title == "Untitled session" {
                s.title = SessionRules.title(sessionTitle: nil, prompt: p.prompt, cwd: p.cwd)
            }
            if SessionRules.wantsListen(p.prompt) { s.watched = true }
        case "Stop":
            s.status = .done
            if let reply = p.lastAssistantMessage, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let key = SessionRules.replyKey(reply)
                if key != s.replyKey {
                    s.lastReply = reply
                    s.replyKey = key
                    s.heard = false
                    s.resumeSentence = nil
                    finishedWatched = s.watched
                }
            }
        case "Notification":
            if ["permission_prompt", "agent_needs_input"].contains(p.notificationType ?? "") { s.status = .needsInput }
        case "SessionEnd":
            s.status = .ended
        default: // SessionStart and anything newer
            if s.status == .ended { s.status = .idle }
        }

        upsert(s)
        if p.hookEventName == "Stop" { refreshHistory([s.id]) }
        if finishedWatched { onWatchedReply?(s) }
    }

    /// Drops sessions you archived or deleted in Claude Code. It only acts on what it can
    /// see for certain: the desktop app's record says archived, or a record or conversation
    /// file that existed before is now gone. If the desktop store can't be read, desktop
    /// sessions are left alone.
    func reconcile() {
        let desktop = HostSessionIndex.desktopSessions()
        let fm = FileManager.default
        var removed: [String] = []
        var changed = false

        for i in sessions.indices {
            let s = sessions[i]
            if s.host == .claudeDesktop, let h = s.hostSessionId {
                guard let desktop = desktop else { continue }
                switch desktop[h] {
                case .archived?: removed.append(s.id)
                case .active?: if s.seenInHost != true { sessions[i].seenInHost = true; changed = true }
                case nil: if s.seenInHost == true { removed.append(s.id) }
                }
            } else if let tp = s.transcriptPath {
                if fm.fileExists(atPath: tp) {
                    if s.seenInHost != true { sessions[i].seenInHost = true; changed = true }
                } else if s.seenInHost == true {
                    removed.append(s.id)
                }
            }
        }

        if !removed.isEmpty {
            sessions.removeAll { removed.contains($0.id) }
            onRemoved?(removed)
        }
        if changed || !removed.isEmpty { save() }
    }

    func setWatched(_ id: String, _ on: Bool) { mutate(id) { $0.watched = on } }
    func markHeard(_ id: String) { mutate(id) { $0.heard = true; $0.resumeSentence = nil } }
    func setResume(_ id: String, replyKey: String, sentence: Int) {
        mutate(id) { if $0.replyKey == replyKey { $0.resumeSentence = sentence } }
    }
    func remove(_ id: String) { sessions.removeAll { $0.id == id }; save() }

    /// Every final reply in the session, oldest first, as (reply key, markdown). Earlier
    /// replies come from Claude Code's conversation file; the newest is the one the Stop
    /// hook delivered, so it's there even if the file can't be read.
    func replies(for id: String) -> [(key: String, text: String, date: Date?, prompt: String)] {
        guard let s = session(id) else { return [] }
        return Self.replies(of: s)
    }

    /// Works on a copy of the session, so it's safe off the main thread.
    static func replies(of s: TrackedSession) -> [(key: String, text: String, date: Date?, prompt: String)] {
        var list: [(key: String, text: String, date: Date?, prompt: String)] = []
        if let tp = s.transcriptPath {
            list = transcriptReplies(tp, codex: s.host == .codex || s.host == .chatgpt).map { (SessionRules.replyKey($0.text), $0.text, $0.date, $0.prompt) }
        }
        if let last = s.lastReply, let key = s.replyKey {
            if let i = list.lastIndex(where: { $0.key == key }) { list = Array(list.prefix(through: i)) }
            else { list.append((key, last, s.updatedAt, "")) }
        }
        return list
    }

    func session(_ id: String) -> TrackedSession? { sessions.first { $0.id == id } }

    /// Sessions shown by an app, most recent first.
    func sessions(in host: SessionHost) -> [TrackedSession] {
        sessions.filter { $0.host == host && $0.lastReply != nil }
    }

    // Conversation files grow to tens of megabytes, so each is read once and then only
    // from where the last read stopped.
    private static var transcripts: [String: (reader: any ReplyLog, offset: UInt64)] = [:]
    private static let transcriptLock = NSLock()

    private static func transcriptReplies(_ path: String, codex: Bool) -> [TranscriptReplies.Reply] {
        transcriptLock.lock(); defer { transcriptLock.unlock() }
        let fresh: () -> any ReplyLog = { codex ? CodexRollout() : TranscriptReplies() }
        var entry = transcripts[path] ?? (fresh(), 0)
        guard let handle = FileHandle(forReadingAtPath: path) else { return entry.reader.finalReplies }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        if size < entry.offset { entry = (fresh(), 0) } // the file was rewritten
        if size > entry.offset {
            try? handle.seek(toOffset: entry.offset)
            if let data = try? handle.readToEnd() { entry.offset += UInt64(entry.reader.feed(data)) }
        }
        transcripts[path] = entry
        return entry.reader.finalReplies
    }

    private func mutate(_ id: String, _ f: (inout TrackedSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        f(&sessions[i])
        save()
    }

    private func upsert(_ s: TrackedSession) {
        sessions.removeAll { $0.id == s.id }
        sessions.insert(s, at: 0)
        if sessions.count > maxSessions { sessions = Array(sessions.prefix(maxSessions)) }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        sessions = (try? decoder.decode([TrackedSession].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
