import Foundation

/// The stdin JSON Claude Code sends to command hooks.
/// Fields per https://code.claude.com/docs/en/hooks.md (checked 2026-12-13).
public struct HookPayload: Decodable {
    public let sessionId: String
    public let hookEventName: String
    public let cwd: String?
    public let transcriptPath: String?
    public let prompt: String?             // UserPromptSubmit
    public let sessionTitle: String?       // UserPromptSubmit, SessionStart (custom titles only)
    public let lastAssistantMessage: String? // Stop: the final reply text, no tool narration
    public let stopHookActive: Bool?       // Stop
    public let message: String?            // Notification
    public let notificationType: String?   // Notification
    public let source: String?             // SessionStart
    public let reason: String?             // SessionEnd

    /// For events PromptBack reads itself, such as Codex's session logs.
    public init(sessionId: String, hookEventName: String, cwd: String? = nil, transcriptPath: String? = nil,
                prompt: String? = nil, sessionTitle: String? = nil, lastAssistantMessage: String? = nil) {
        self.sessionId = sessionId; self.hookEventName = hookEventName; self.cwd = cwd
        self.transcriptPath = transcriptPath; self.prompt = prompt; self.sessionTitle = sessionTitle
        self.lastAssistantMessage = lastAssistantMessage
        stopHookActive = nil; message = nil; notificationType = nil; source = nil; reason = nil
    }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case hookEventName = "hook_event_name"
        case cwd
        case transcriptPath = "transcript_path"
        case prompt
        case sessionTitle = "session_title"
        case lastAssistantMessage = "last_assistant_message"
        case stopHookActive = "stop_hook_active"
        case message
        case notificationType = "notification_type"
        case source
        case reason
    }
}

/// Where a session lives, which decides how PromptBack brings it to the front.
public enum SessionHost: String, Codable {
    case claudeDesktop, vscode, terminal, iterm, otherTerminal, unknown
    /// Codex in the ChatGPT app, read from its session logs rather than hooks.
    case codex
    /// A regular chat in the ChatGPT app, read from the same session logs as Codex.
    case chatgpt

    /// `entrypoint` is CLAUDE_CODE_ENTRYPOINT and `termProgram` is TERM_PROGRAM, both
    /// read by the hook script from its environment.
    public static func from(entrypoint: String?, termProgram: String?) -> SessionHost {
        switch entrypoint ?? "" {
        case "claude-desktop": return .claudeDesktop
        case "claude-vscode": return .vscode
        default: break
        }
        switch termProgram ?? "" {
        case "vscode": return .vscode
        case "Apple_Terminal": return .terminal
        case "iTerm.app": return .iterm
        case "": return .unknown
        default: return .otherTerminal
        }
    }

    public var label: String {
        switch self {
        case .claudeDesktop: return "Claude app"
        case .vscode: return "VS Code"
        case .terminal: return "Terminal"
        case .iterm: return "iTerm"
        case .otherTerminal: return "Terminal"
        case .unknown: return "Claude Code"
        case .codex: return "Codex"
        case .chatgpt: return "ChatGPT"
        }
    }

    /// Who writes the replies in this kind of session.
    public var assistantName: String {
        switch self {
        case .codex: return "Codex"
        case .chatgpt: return "ChatGPT"
        default: return "Claude"
        }
    }

    /// Bundle IDs of the app that shows this session, for matching the frontmost app.
    public var bundleIds: [String] {
        switch self {
        case .claudeDesktop: return ["com.anthropic.claudefordesktop"]
        case .vscode: return ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92"] // last is Cursor
        case .terminal: return ["com.apple.Terminal"]
        case .iterm: return ["com.googlecode.iterm2"]
        case .otherTerminal: return ["com.mitchellh.ghostty", "dev.warp.Warp-Stable"]
        case .unknown: return []
        case .codex, .chatgpt: return ["com.openai.codex"] // the ChatGPT app
        }
    }
}

public enum SessionRules {
    /// Typing #listen anywhere in a prompt marks that session for a ding when it finishes.
    public static func wantsListen(_ prompt: String?) -> Bool {
        guard let p = prompt else { return false }
        return p.range(of: #"(^|\s)#listen\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A short human title: the custom session title, else the first line of the first
    /// prompt, else the folder name.
    public static func title(sessionTitle: String?, prompt: String?, cwd: String?) -> String {
        if let t = sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if var p = prompt {
            // Tagged blocks the app adds (pasted text, system reminders, command output) aren't what you asked.
            p = p.replacingOccurrences(of: #"<([a-zA-Z][\w-]*)[^>]*>[\s\S]*?</\1[^>]*>"#, with: "", options: .regularExpression)
            p = p.replacingOccurrences(of: #"(^|\s)#listen\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
            p = p.replacingOccurrences(of: #"[ \t]+([,.;:!?])"#, with: "$1", options: .regularExpression)
            p = p.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            let first = p.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            if !first.isEmpty { return first.count > 60 ? String(first.prefix(57)) + "..." : first }
        }
        if let c = cwd, !c.isEmpty { return (c as NSString).lastPathComponent }
        return "Untitled session"
    }

    /// Stable identity for a reply, so "heard" and resume markers survive restarts.
    public static func replyKey(_ text: String) -> String {
        var h: UInt64 = 1469598103934665603 // FNV-1a
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }
}
