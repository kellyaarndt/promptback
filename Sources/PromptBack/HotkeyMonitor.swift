import AppKit
import Carbon.HIToolbox
import Combine

/// Runs the shortcuts in ShortcutStore.
///
/// - Modifier taps and double taps (like right Option) are watched with NSEvent monitors,
///   which need Accessibility permission. A tap counts only when no other key is pressed
///   while the modifier is down, so modifier-key characters still type normally. A single
///   tap waits briefly only when the same key also has a double-tap shortcut.
/// - Key combinations are registered with macOS as global hot keys, so they work in any
///   app and the keystroke doesn't reach that app.
/// - Right Command is reported separately so playback can pause when Wispr Flow dictates.
final class HotkeyMonitor {
    var onAction: ((ShortcutAction) -> Void)?
    var onRightCommand: (() -> Void)?

    private let store = ShortcutStore.shared
    private let doubleTapWindow: TimeInterval = 0.3
    private let maxHold: TimeInterval = 0.4

    private var monitors: [Any] = []
    private var downKey: UInt16?
    private var downAt: Date?
    private var otherKeyDuringHold = false
    private var pendingTap: (key: UInt16, work: DispatchWorkItem)?

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var hotKeyActions: [UInt32: ShortcutAction] = [:]
    private var handlerRef: EventHandlerRef?
    private var watch: AnyCancellable?

    func start() {
        let flags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e) }
        let keys: (NSEvent) -> Void = { [weak self] _ in self?.otherKeyDuringHold = true }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }

        installHotKeyHandler()
        registerCombos()
        // Re-register when shortcuts change, and pause them while one is being recorded.
        watch = store.$bindings.combineLatest(store.$isRecording)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, recording in
                guard let self = self else { return }
                self.unregisterCombos()
                if !recording { self.registerCombos() }
            }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        unregisterCombos()
        watch = nil
    }

    // MARK: modifier taps

    private func flagsChanged(_ e: NSEvent) {
        guard !store.isRecording else { return }
        let code = e.keyCode
        guard Shortcut.modifierKeys[code] != nil else { return }
        let isDown = modifierIsDown(code, flags: e.modifierFlags)

        if code == 54, isDown, !isBound(code) { onRightCommand?() }

        if isDown {
            otherKeyDuringHold = downKey != nil // another modifier was already held
            downKey = code
            downAt = Date()
        } else if downKey == code, let at = downAt {
            downKey = nil
            downAt = nil
            let clean = !otherKeyDuringHold && Date().timeIntervalSince(at) < maxHold
            otherKeyDuringHold = false
            if clean { registerTap(code) }
        } else {
            otherKeyDuringHold = true // a different modifier was released mid-hold
        }
    }

    private func modifierIsDown(_ code: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        switch code {
        case 54, 55: return flags.contains(.command)
        case 58, 61: return flags.contains(.option)
        case 59, 62: return flags.contains(.control)
        case 56, 60: return flags.contains(.shift)
        case 63: return flags.contains(.function)
        default: return false
        }
    }

    private func action(for shortcut: Shortcut) -> ShortcutAction? {
        ShortcutAction.allCases.first { store.shortcuts(for: $0).contains(shortcut) }
    }

    private func isBound(_ code: UInt16) -> Bool {
        action(for: Shortcut(kind: .tap, keyCode: code)) != nil || action(for: Shortcut(kind: .doubleTap, keyCode: code)) != nil
    }

    private func registerTap(_ code: UInt16) {
        let single = action(for: Shortcut(kind: .tap, keyCode: code))
        let double = action(for: Shortcut(kind: .doubleTap, keyCode: code))
        guard single != nil || double != nil else { return }

        if let pending = pendingTap, pending.key == code {
            pending.work.cancel()
            pendingTap = nil
            if let d = double { onAction?(d) }
            return
        }
        guard double != nil else {
            if let s = single { onAction?(s) } // nothing to wait for
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingTap = nil
            if let s = single { self?.onAction?(s) }
        }
        pendingTap = (code, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: work)
    }

    // MARK: key combinations

    private static let signature: OSType = 0x50424B59 // "PBKY"

    private func installHotKeyHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event = event, let userData = userData else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { monitor.hotKeyPressed(id.id) }
            return noErr
        }, 1, &spec, me, &handlerRef)
    }

    private func hotKeyPressed(_ id: UInt32) {
        guard !store.isRecording, let action = hotKeyActions[id] else { return }
        onAction?(action)
    }

    private func registerCombos() {
        var next: UInt32 = 1
        for action in ShortcutAction.allCases {
            for s in store.shortcuts(for: action) where s.kind == .combo {
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: Self.signature, id: next)
                if RegisterEventHotKey(UInt32(s.keyCode), s.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
                   let ref = ref {
                    hotKeyRefs.append(ref)
                    hotKeyActions[next] = action
                } else {
                    NSLog("PromptBack: couldn't register \(s.chips.joined(separator: " ")); another app may use it")
                }
                next += 1
            }
        }
    }

    private func unregisterCombos() {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        hotKeyActions.removeAll()
    }
}
