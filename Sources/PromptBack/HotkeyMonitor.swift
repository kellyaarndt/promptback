import AppKit

/// Right Option as a hotkey, chosen so it doesn't clash with Wispr Flow on right Command.
///
///   Tap right Option          play or pause
///   Double-tap right Option   stop
///   Right Command pressed     pause (Wispr Flow is about to dictate)
///
/// A tap only counts when no other key is pressed while Option is down, so Option-key
/// characters still type normally. Global key monitoring needs Accessibility permission.
final class HotkeyMonitor {
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onRightCommand: (() -> Void)?

    private static let rightOption: UInt16 = 61
    private static let rightCommand: UInt16 = 54
    private let doubleTapWindow: TimeInterval = 0.3
    private let maxHold: TimeInterval = 0.4

    private var monitors: [Any] = []
    private var optionDownAt: Date?
    private var otherKeyDuringHold = false
    private var pendingTap: DispatchWorkItem?

    func start() {
        let flags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e) }
        let keys: (NSEvent) -> Void = { [weak self] _ in self?.otherKeyDuringHold = true }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func flagsChanged(_ e: NSEvent) {
        if e.keyCode == Self.rightCommand, e.modifierFlags.contains(.command) {
            onRightCommand?()
            return
        }
        guard e.keyCode == Self.rightOption else {
            if optionDownAt != nil { otherKeyDuringHold = true } // another modifier joined in
            return
        }
        if e.modifierFlags.contains(.option) {
            optionDownAt = Date()
            otherKeyDuringHold = false
        } else if let downAt = optionDownAt {
            optionDownAt = nil
            guard !otherKeyDuringHold, Date().timeIntervalSince(downAt) < maxHold else { return }
            registerTap()
        }
    }

    private func registerTap() {
        if let pending = pendingTap {
            pending.cancel()
            pendingTap = nil
            onDoubleTap?()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingTap = nil
            self?.onTap?()
        }
        pendingTap = work
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: work)
    }
}
