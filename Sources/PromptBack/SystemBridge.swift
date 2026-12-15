import AppKit
import ApplicationServices
import CoreAudio
import PromptBackCore

/// Accessibility, clipboard and app-switching helpers.
enum SystemBridge {
    /// Asks macOS for Accessibility permission (needed for the hotkey and reading selections).
    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: selected text

    /// Selected text in the frontmost app through the Accessibility API.
    static func selectedTextViaAX() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// Apps where Cmd-C with nothing selected copies something anyway (VS Code copies the line).
    private static let noClipboardFallback: Set<String> = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92"]

    /// Falls back to copying the selection, then puts the clipboard back the way it was.
    static func selectedTextViaClipboard(completion: @escaping (String?) -> Void) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if noClipboardFallback.contains(front) { return completion(nil) }

        let pb = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
        let before = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let cKey: CGKeyCode = 8
        let down = CGEvent(keyboardEventSource: src, virtualKey: cKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: cKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            var text: String?
            if pb.changeCount != before { text = pb.string(forType: .string) }
            pb.clearContents()
            let items = saved.map { d -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (t, v) in d { item.setData(v, forType: t) }
                return item
            }
            if !items.isEmpty { pb.writeObjects(items) }
            let t = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            completion((t?.isEmpty ?? true) ? nil : t)
        }
    }

    /// Title of the frontmost app's focused window, for matching the session you're looking at.
    static func frontWindowTitle() -> String? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success, let w = win else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }

    // MARK: opening a session

    /// Brings the session's app forward, at the session itself where the app allows it.
    static func open(_ s: TrackedSession) {
        switch s.host {
        case .claudeDesktop:
            // The desktop app accepts claude://code/continue?session=local_<id> (checked in app 2026-12-13).
            if let h = s.hostSessionId, let url = URL(string: "claude://code/continue?session=\(h)") {
                NSWorkspace.shared.open(url)
            } else {
                activate(bundleIds: s.host.bundleIds)
            }
        case .vscode:
            if let cwd = s.cwd, let url = URL(string: "vscode://file" + (cwd.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cwd)) {
                NSWorkspace.shared.open(url)
            } else {
                activate(bundleIds: s.host.bundleIds)
            }
        case .terminal:
            if let tty = s.tty { selectTerminalTab(tty: tty) } else { activate(bundleIds: s.host.bundleIds) }
        case .iterm:
            if let tty = s.tty { selectITermSession(tty: tty) } else { activate(bundleIds: s.host.bundleIds) }
        default:
            activate(bundleIds: s.host.bundleIds)
        }
    }

    static func activate(bundleIds: [String]) {
        for id in bundleIds {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                app.activate()
                return
            }
        }
    }

    /// Selects the iTerm tab and pane running the session. macOS asks once for Automation permission.
    private static func selectITermSession(tty: String) {
        let dev = tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
        let script = """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(dev)" then
                            select w
                            tell t to select
                            tell s to select
                        end if
                    end repeat
                end repeat
            end repeat
            activate
        end tell
        """
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
        }
    }

    /// Selects the Terminal tab running the session. macOS asks once for Automation permission.
    private static func selectTerminalTab(tty: String) {
        let dev = tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
        let script = """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(dev)" then
                        set selected of t to true
                        set index of w to 1
                    end if
                end repeat
            end repeat
            activate
        end tell
        """
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
        }
    }
}

/// Watches the default microphone. Fires when any app starts recording, such as Wispr Flow.
final class MicMonitor {
    var onMicStarted: (() -> Void)?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var wasRunning = false

    func start() {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr else { return }

        var runAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(device, &runAddr, DispatchQueue.main) { [weak self] _, _ in
            self?.check()
        }
        wasRunning = isRunning()
    }

    private func isRunning() -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &running)
        return running != 0
    }

    private func check() {
        let now = isRunning()
        if now && !wasRunning { onMicStarted?() }
        wasRunning = now
    }
}
