import AppKit
import ApplicationServices
import PromptBackCore

/// Sends a reply you wrote in PromptBack into a running Claude Code session, as if you
/// typed it there: it opens the session, pastes into Claude's message box, presses Return,
/// then puts you back in the app you were using. Because it arrives as your own message,
/// an approval ("yes, push it") counts as yours.
///
/// Delivery is confirmed by the session's own UserPromptSubmit hook, not assumed. It never
/// pastes unless the session's app is in front, and when anything can't be confirmed the
/// reply is left on the clipboard so nothing you wrote is lost.
final class SessionSender {
    enum Outcome: Equatable {
        case delivered
        /// Didn't go through, or couldn't be confirmed; the reply is on the clipboard.
        case notConfirmed(String)
    }

    private var waiting: [String: (fragment: String, done: (Bool) -> Void)] = [:] // by session id

    /// Hosts where pasting into the session is safe: Claude's own message box, or a terminal
    /// tab running Claude Code. VS Code isn't, since focus may be in a file you're editing.
    static func canSend(to s: TrackedSession) -> Bool {
        switch s.host {
        case .claudeDesktop: return s.hostSessionId != nil
        case .terminal, .iterm: return s.tty != nil
        default: return false
        }
    }

    /// Called for every UserPromptSubmit hook event, to confirm a reply landed.
    func promptSubmitted(sessionId: String, prompt: String?) {
        guard let w = waiting[sessionId], let p = prompt, Self.normalized(p).contains(w.fragment) else { return }
        waiting[sessionId] = nil
        w.done(true)
    }

    /// `returnTo` is the app to go back to afterwards; by default, whatever was in front.
    func send(_ text: String, to s: TrackedSession, returnTo: NSRunningApplication? = nil,
              completion: @escaping (Outcome) -> Void) {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return }
        guard Self.canSend(to: s) else {
            Self.putOnClipboard(reply)
            SystemBridge.open(s)
            return completion(.notConfirmed("\(s.host.label) sessions can't take replies directly yet. Your reply is on the clipboard: paste it into the session."))
        }

        let previous = returnTo ?? NSWorkspace.shared.frontmostApplication
        SystemBridge.open(s)
        // The desktop app needs a moment to switch to the session after the link opens it.
        let settle: TimeInterval = s.host == .claudeDesktop ? 0.8 : 0.35
        waitForFront(s.host.bundleIds, timeout: 4) { [weak self] inFront in
            guard let self = self else { return }
            guard inFront else {
                Self.putOnClipboard(reply)
                return completion(.notConfirmed("\(s.host.label) didn't come to the front, so nothing was pasted. Your reply is on the clipboard."))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                // Last check right before typing: never paste into the wrong app.
                guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, s.host.bundleIds.contains(front) else {
                    Self.putOnClipboard(reply)
                    return completion(.notConfirmed("The session's app lost focus before pasting. Your reply is on the clipboard."))
                }
                if s.host == .claudeDesktop { Self.focusComposer(bundleId: front) }
                self.paste(reply) {
                    self.awaitConfirmation(reply, sessionId: s.id) { ok in
                        if ok {
                            completion(.delivered)
                        } else {
                            Self.putOnClipboard(reply)
                            completion(.notConfirmed("Pasted, but Claude didn't confirm it. If it's not in the session, paste it there: it's on the clipboard."))
                        }
                    }
                    // Back to where you were, unless that was the session's own app.
                    if let p = previous, let id = p.bundleIdentifier, !s.host.bundleIds.contains(id),
                       id != Bundle.main.bundleIdentifier {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { p.activate() }
                    }
                }
            }
        }
    }

    // MARK: steps

    private func waitForFront(_ ids: [String], timeout: TimeInterval, done: @escaping (Bool) -> Void) {
        let start = Date()
        func check() {
            if let f = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, ids.contains(f) { return done(true) }
            if Date().timeIntervalSince(start) > timeout { return done(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
        }
        check()
    }

    /// Pastes with Cmd-V and presses Return, then puts your clipboard back.
    private func paste(_ text: String, then: @escaping () -> Void) {
        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        Self.key(9, flags: .maskCommand) // V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Self.key(36) // Return
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                Self.restore(saved, to: pb)
                then()
            }
        }
    }

    private func awaitConfirmation(_ text: String, sessionId: String, done: @escaping (Bool) -> Void) {
        let fragment = String(Self.normalized(text).prefix(40))
        waiting[sessionId] = (fragment, done)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self = self, let w = self.waiting[sessionId], w.fragment == fragment else { return }
            self.waiting[sessionId] = nil
            done(false)
        }
    }

    // MARK: helpers

    /// Puts focus in the desktop app's message box when Accessibility can find it, in case
    /// you'd clicked somewhere else in that session. Best effort: when it can't, the box
    /// usually has focus already after opening the session.
    private static func focusComposer(bundleId: String) {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) // Electron exposes its page
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success, let w = win else { return }
        var queue: [AXUIElement] = [w as! AXUIElement]
        var lastTextArea: AXUIElement?
        var visited = 0
        while !queue.isEmpty, visited < 5000 {
            let el = queue.removeFirst()
            visited += 1
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
            if (role as? String) == (kAXTextAreaRole as String) { lastTextArea = el }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) == .success,
               let children = kids as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        // The message box is the last text area on the page.
        if let box = lastTextArea { AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
    }

    static func normalized(_ s: String) -> String {
        s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    static func putOnClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func snapshot(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to pb: NSPasteboard) {
        pb.clearContents()
        let items = saved.map { d -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (t, v) in d { item.setData(v, forType: t) }
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
    }
}
