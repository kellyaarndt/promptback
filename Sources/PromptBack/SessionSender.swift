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

    /// Sends waiting for the session's prompt hook, by session id. Registered before
    /// anything is pasted, since the hook can arrive within a moment of Return.
    private var pending: [String: (fragment: String, confirmed: Bool, done: ((Bool) -> Void)?)] = [:]

    /// Hosts where pasting into the session is safe: Claude's own message box, or a terminal
    /// tab running Claude Code. VS Code isn't, since focus may be in a file you're editing.
    static func canSend(to s: TrackedSession) -> Bool {
        switch s.host {
        case .claudeDesktop, .codex, .chatgpt: return s.hostSessionId != nil
        case .terminal, .iterm: return s.tty != nil
        default: return false
        }
    }

    /// Called for every UserPromptSubmit hook event, to confirm a reply landed.
    func promptSubmitted(sessionId: String, prompt: String?) {
        guard let w = pending[sessionId] else { return }
        let matches = prompt.map { Self.normalized($0).contains(w.fragment) } ?? false
        Self.log("prompt hook for \(sessionId.prefix(8)): \(prompt?.count ?? 0) chars, matches: \(matches)")
        guard matches else { return }
        if let done = w.done {
            pending[sessionId] = nil
            done(true)
        } else {
            pending[sessionId]?.confirmed = true // arrived before we started waiting
        }
    }

    private func expectPrompt(_ text: String, sessionId: String) {
        pending[sessionId] = (String(Self.normalized(text).prefix(40)), false, nil)
    }

    /// `returnTo` is the app to go back to afterwards; by default, whatever was in front.
    func send(_ text: String, to s: TrackedSession, returnTo: NSRunningApplication? = nil,
              completion userCompletion: @escaping (Outcome) -> Void) {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.log("send to \(s.host.rawValue) session \(s.id.prefix(8)) tty=\(s.tty ?? "-") (\(reply.count) chars)")
        let completion: (Outcome) -> Void = { o in Self.log("outcome: \(o)"); userCompletion(o) }
        guard !reply.isEmpty else { return }
        guard Self.canSend(to: s) else {
            Self.putOnClipboard(reply)
            SystemBridge.open(s)
            return completion(.notConfirmed("\(s.host.label) sessions can't take replies directly yet. Your reply is on the clipboard: paste it into the session."))
        }

        let previous = returnTo ?? NSWorkspace.shared.frontmostApplication
        SystemBridge.open(s)
        // The desktop app needs a moment to switch to the session after the link opens it.
        let settle: TimeInterval = [.claudeDesktop, .codex, .chatgpt].contains(s.host) ? 0.8 : 0.7 // terminals: time for the tab script
        waitForFront(s.host.bundleIds, timeout: 4) { [weak self] inFront in
            guard let self = self else { return }
            Self.log("in front: \(inFront) (front is \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"))")
            guard inFront else {
                Self.putOnClipboard(reply)
                return completion(.notConfirmed("\(s.host.label) didn't come to the front, so nothing was pasted. Your reply is on the clipboard."))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                // Last check right before typing: never paste into the wrong app.
                guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, s.host.bundleIds.contains(front) else {
                    Self.log("lost focus to \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") before pasting")
                    Self.putOnClipboard(reply)
                    return completion(.notConfirmed("The session's app lost focus before pasting. Your reply is on the clipboard."))
                }
                if [.claudeDesktop, .codex, .chatgpt].contains(s.host) { Self.focusComposer(bundleId: front) }
                // In a terminal, check the tab in front is the session's own before typing:
                // there may be other windows and tabs.
                if s.host == .terminal || s.host == .iterm, let want = s.tty {
                    let wantDev = want.hasPrefix("/dev/") ? want : "/dev/\(want)"
                    let have = SystemBridge.frontTerminalTTY(s.host)
                    Self.log("front tab: \(have ?? "unknown"), session's: \(wantDev)")
                    guard have == wantDev else {
                        Self.putOnClipboard(reply)
                        return completion(.notConfirmed("Couldn't bring the session's \(s.host.label) tab to the front, so nothing was pasted. Your reply is on the clipboard."))
                    }
                }
                // Claude Code in a terminal takes a Return right after pasted text as part of
                // the paste, so it waits longer there before pressing Return.
                let returnDelay: TimeInterval = [.claudeDesktop, .codex, .chatgpt].contains(s.host) ? 0.3 : 1.0
                func finish(_ ok: Bool) {
                    if ok {
                        completion(.delivered)
                    } else {
                        Self.putOnClipboard(reply)
                        completion(.notConfirmed("Pasted, but \(s.host.assistantName) didn't confirm it. If it's not in the session, paste it there: it's on the clipboard."))
                    }
                    // Back to where you were, unless that was the session's own app.
                    if let p = previous, let id = p.bundleIdentifier, !s.host.bundleIds.contains(id),
                       id != Bundle.main.bundleIdentifier {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { p.activate() }
                    }
                }
                self.expectPrompt(reply, sessionId: s.id)
                // After clicking the desktop app's message box, give it a moment to take focus.
                let pasteDelay: TimeInterval = [.claudeDesktop, .codex, .chatgpt].contains(s.host) ? 0.2 : 0
                DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay) {
                self.paste(reply, into: s.host.bundleIds, returnDelay: returnDelay) { pressedReturn in
                    guard pressedReturn else {
                        Self.putOnClipboard(reply)
                        return completion(.notConfirmed("You switched apps before PromptBack could press Return, so it stopped. If the text is in the session's message box, press Return there; it's also on the clipboard."))
                    }
                    self.awaitConfirmation(reply, sessionId: s.id, timeout: 2.5) { ok in
                        if ok { return finish(true) }
                        // Not submitted yet: press Return once more if the session's app is
                        // still in front (an extra Return on an empty input does nothing).
                        guard Self.inFront(s.host.bundleIds) else { return finish(false) }
                        Self.log("not confirmed after 2.5s; pressing Return again")
                        Self.key(36)
                        self.awaitConfirmation(reply, sessionId: s.id, timeout: 6, done: finish)
                    }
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
    /// Pastes with Cmd-V and presses Return, then puts your clipboard back. Each keystroke
    /// is sent only while one of `appIds` is in front, so a key never lands in another app
    /// (you may switch away in between). Reports whether Return was pressed.
    private func paste(_ text: String, into appIds: [String], returnDelay: TimeInterval,
                       then: @escaping (_ pressedReturn: Bool) -> Void) {
        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard Self.inFront(appIds) else {
            Self.restore(saved, to: pb)
            Self.log("focus moved away before pasting; nothing typed")
            return then(false)
        }
        Self.key(9, flags: .maskCommand) // V
        Self.log("pasted; Return in \(returnDelay)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + returnDelay) {
            let ok = Self.inFront(appIds)
            if ok { Self.key(36) } else { Self.log("focus moved to \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") before Return; not pressed") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                Self.restore(saved, to: pb)
                then(ok)
            }
        }
    }

    static func inFront(_ appIds: [String]) -> Bool {
        guard let f = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return appIds.contains(f)
    }

    /// Waits for the prompt hook registered by `expectPrompt`; answers at once if it came already.
    private func awaitConfirmation(_ text: String, sessionId: String, timeout: TimeInterval,
                                   done: @escaping (Bool) -> Void) {
        let fragment = String(Self.normalized(text).prefix(40))
        if let w = pending[sessionId], w.fragment == fragment, w.confirmed {
            pending[sessionId] = nil
            return done(true)
        }
        pending[sessionId] = (fragment, false, done)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self = self, let w = self.pending[sessionId], w.fragment == fragment, w.done != nil else { return }
            self.pending[sessionId] = (fragment, false, nil) // keep listening for a later Return
            done(false)
        }
    }

    // MARK: helpers

    /// Puts the cursor in the desktop app's message box: finds it through Accessibility
    /// (a text area described as "Prompt", the last text area otherwise) and clicks its
    /// center, then puts the pointer back. Asking Accessibility to focus it isn't enough
    /// for the app to move its cursor there; a click is. Returns whether it found the box.
    @discardableResult
    private static func focusComposer(bundleId: String) -> Bool {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.processIdentifier else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) // Electron exposes its page
        var win: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win)
        if win == nil { AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &win) }
        guard let w = win else { log("message box: no window"); return false }
        func string(_ e: AXUIElement, _ a: String) -> String? {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(e, a as CFString, &v)
            return v as? String
        }
        var queue: [AXUIElement] = [w as! AXUIElement]
        var promptBox: AXUIElement?, lastTextArea: AXUIElement?
        var visited = 0
        while !queue.isEmpty, visited < 5000, promptBox == nil {
            let el = queue.removeFirst()
            visited += 1
            if string(el, kAXRoleAttribute) == kAXTextAreaRole as String {
                lastTextArea = el
                if ["Prompt", "Do anything", "Work with Codex", "Work with ChatGPT"].contains(string(el, kAXDescriptionAttribute) ?? "") { promptBox = el }
            }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) == .success,
               let children = kids as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        guard let box = promptBox ?? lastTextArea else { log("message box: not found"); return false }
        AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(box, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(box, kAXSizeAttribute as CFString, &sizeRef)
        var pos = CGPoint.zero, size = CGSize.zero
        if let p = posRef, CFGetTypeID(p) == AXValueGetTypeID() { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
        if let z = sizeRef, CFGetTypeID(z) == AXValueGetTypeID() { AXValueGetValue(z as! AXValue, .cgSize, &size) }
        guard size.width > 0, size.height > 0 else { log("message box: found, no position; focused only"); return true }
        let center = CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
        let back = CGEvent(source: nil)?.location
        let src = CGEventSource(stateID: .combinedSessionState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: center, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        if let b = back { CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: b, mouseButton: .left)?.post(tap: .cghidEventTap) }
        log("message box: clicked (\(promptBox != nil ? "Prompt box" : "last text area"))")
        return true
    }

    /// Steps of each send, without the reply's text, in reply.log next to PromptBack's
    /// other files, for working out why a reply didn't arrive.
    static func log(_ line: String) {
        let url = Settings.supportDir.appendingPathComponent("reply.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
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
