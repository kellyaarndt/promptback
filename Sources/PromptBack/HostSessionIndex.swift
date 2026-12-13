import Foundation

/// Reads whether the Claude desktop app still has a session, and whether it's archived,
/// so PromptBack can drop sessions you archive or delete there.
///
/// The desktop app keeps one record per Code tab session at
/// ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/<local_id>.json
/// with an `isArchived` flag, and deleting a session removes its record. This layout is
/// not a documented API (found 2026-12-13, desktop app 19.9903.1) and may change, so the
/// caller only acts on what it can positively see: a record that says archived, or a record
/// that existed before and is now gone.
enum HostSessionIndex {
    enum DesktopState { case active, archived }

    private static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    }

    /// Desktop session id (local_...) to its state, or nil when the store can't be read,
    /// in which case nothing should be removed.
    static func desktopSessions() -> [String: DesktopState]? {
        let fm = FileManager.default
        guard let accounts = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var result: [String: DesktopState] = [:]
        for account in accounts {
            guard let orgs = try? fm.contentsOfDirectory(at: account, includingPropertiesForKeys: nil) else { continue }
            for org in orgs {
                guard let files = try? fm.contentsOfDirectory(at: org, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    let id = file.deletingPathExtension().lastPathComponent
                    guard let data = try? Data(contentsOf: file),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    result[id] = (obj["isArchived"] as? Bool ?? false) ? .archived : .active
                }
            }
        }
        // An empty result most likely means the layout changed, not that every session was deleted.
        return result.isEmpty ? nil : result
    }
}
