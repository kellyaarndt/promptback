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
}

/// Extra context the hook script adds from its environment.
struct HookEnvelope {
    var entrypoint: String?
    var hostSessionId: String?
    var termProgram: String?
    var tty: String?
}

/// Tracks every Claude Code session the hook reports, persisted between launches.
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [TrackedSession] = []

    /// Called when a watched session finishes a reply.
    var onWatchedReply: ((TrackedSession) -> Void)?

    private let fileURL = Settings.supportDir.appendingPathComponent("sessions.json")
    private let maxSessions = 40

    init() { load() }

    func handle(_ p: HookPayload, _ env: HookEnvelope) {
        var s = sessions.first { $0.id == p.sessionId } ?? TrackedSession(
            id: p.sessionId,
            host: SessionHost.from(entrypoint: env.entrypoint, termProgram: env.termProgram),
            hostSessionId: nil, tty: nil, cwd: p.cwd,
            title: SessionRules.title(sessionTitle: p.sessionTitle, prompt: nil, cwd: p.cwd),
            status: .idle, watched: Settings.shared.watchAllNew,
            lastReply: nil, replyKey: nil, heard: true, resumeSentence: nil, updatedAt: Date())

        if let h = env.hostSessionId, !h.isEmpty { s.hostSessionId = h }
        if let t = env.tty, !t.isEmpty, t != "??" { s.tty = t }
        if let c = p.cwd { s.cwd = c }
        if let t = p.sessionTitle, !t.isEmpty { s.title = t }
        s.updatedAt = Date()

        var finishedWatched = false
        switch p.hookEventName {
        case "UserPromptSubmit":
            s.status = .running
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
        if finishedWatched { onWatchedReply?(s) }
    }

    func setWatched(_ id: String, _ on: Bool) { mutate(id) { $0.watched = on } }
    func markHeard(_ id: String) { mutate(id) { $0.heard = true; $0.resumeSentence = nil } }
    func setResume(_ id: String, replyKey: String, sentence: Int) {
        mutate(id) { if $0.replyKey == replyKey { $0.resumeSentence = sentence } }
    }
    func remove(_ id: String) { sessions.removeAll { $0.id == id }; save() }
    func session(_ id: String) -> TrackedSession? { sessions.first { $0.id == id } }

    /// Sessions shown by an app, most recent first.
    func sessions(in host: SessionHost) -> [TrackedSession] {
        sessions.filter { $0.host == host && $0.lastReply != nil }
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
