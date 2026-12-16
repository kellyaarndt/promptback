import Foundation
import PromptBackCore

/// Watches Codex's session logs (`~/.codex/sessions`) and reports each prompt and finished
/// reply in a Codex thread, the way Claude Code's hooks do. It only reads: nothing in
/// Codex's settings changes. The log format isn't a documented API; if it changes, Codex
/// threads simply stop appearing.
final class CodexWatcher {
    struct Update {
        let path: String
        let meta: CodexRollout.Meta
        let title: String?
        let event: CodexRollout.Event
    }

    /// Called on the main thread.
    var onUpdate: ((Update) -> Void)?

    private let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions")
    private let indexURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/session_index.jsonl")
    private let queue = DispatchQueue(label: "PromptBack.codex", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var files: [String: (reader: CodexRollout, offset: UInt64)] = [:]
    private var seeded = false

    static var available: Bool { FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.codex/sessions") }

    func start() {
        guard timer == nil, Self.available else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.5, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
    }

    /// Today's and yesterday's folders: a thread you're working in writes to the folder of
    /// the day it started, so a long-running one may need an older folder; those are picked
    /// up once and then followed while they keep growing.
    private func candidateFiles() -> [String] {
        let cal = Calendar.current
        var paths = Set(files.keys)
        for back in 0...1 {
            guard let day = cal.date(byAdding: .day, value: -back, to: Date()) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: day)
            let dir = root.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".jsonl") {
                paths.insert(dir.appendingPathComponent(name).path)
            }
        }
        // Every 30 seconds, also any older thread written to in the last hour, such as one
        // you reopened days after starting it.
        polls += 1
        if polls % 20 == 1, let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let url as URL in all where url.pathExtension == "jsonl" {
                let m = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let m, Date().timeIntervalSince(m) < 3600 { paths.insert(url.path) }
            }
        }
        return Array(paths)
    }
    private var polls = 0

    private func poll() {
        var updates: [Update] = []
        for path in candidateFiles() {
            guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? UInt64 else {
                files[path] = nil
                continue
            }
            var entry = files[path] ?? (CodexRollout(), 0)
            if size < entry.offset { entry = (CodexRollout(), 0) }
            guard size > entry.offset || files[path] == nil else { continue }
            // Files already there at launch are read quietly; only what's new after that counts.
            entry.reader.collectEvents = seeded
            if size > entry.offset, let h = FileHandle(forReadingAtPath: path) {
                try? h.seek(toOffset: entry.offset)
                if let data = try? h.readToEnd() { entry.offset += UInt64(entry.reader.feed(data)) }
                try? h.close()
            }
            let events = entry.reader.takeEvents()
            files[path] = entry
            guard let meta = entry.reader.meta, !meta.isHelper, !events.isEmpty else { continue }
            // A new thread can arrive with history imported from elsewhere: report only the
            // newest prompt and reply, and only if they're recent.
            let recent = { (d: Date?) in d.map { Date().timeIntervalSince($0) < 300 } ?? true }
            var latest: [CodexRollout.Event] = []
            if let p = events.last(where: { if case .prompt = $0 { return true }; return false }),
               case .prompt(_, let d) = p, recent(d) { latest.append(p) }
            if let r = events.last(where: { if case .reply = $0 { return true }; return false }),
               case .reply(_, let d) = r, recent(d) { latest.append(r) }
            // Keep the order they happened in.
            latest.sort { (events.lastIndex(of: $0) ?? 0) < (events.lastIndex(of: $1) ?? 0) }
            let title = latest.isEmpty ? nil : threadName(meta.threadId)
            updates += latest.map { Update(path: path, meta: meta, title: title, event: $0) }
        }
        seeded = true
        guard !updates.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in updates.forEach { self?.onUpdate?($0) } }
    }

    /// The name Codex shows for a thread, from its session index; the last entry wins.
    private func threadName(_ id: String) -> String? {
        guard let text = try? String(contentsOf: indexURL, encoding: .utf8) else { return nil }
        var name: String?
        for line in text.split(separator: "\n") where line.contains(id) {
            if let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               obj["id"] as? String == id, let n = obj["thread_name"] as? String, !n.isEmpty { name = n }
        }
        return name
    }
}
