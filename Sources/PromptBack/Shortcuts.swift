import AppKit
import Carbon.HIToolbox

/// Things a shortcut can do.
enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    case playPause, stop, readSelection, nextSection, previousSection, nextSentence, previousSentence, togglePanel, toggleFold, fixWord, reply, openSettings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playPause: return "Play or pause"
        case .stop: return "Stop"
        case .readSelection: return "Read highlighted text"
        case .nextSection: return "Next section"
        case .previousSection: return "Previous section"
        case .nextSentence: return "Next sentence"
        case .previousSentence: return "Previous sentence"
        case .togglePanel: return "Show or hide the panel"
        case .toggleFold: return "Fold or unfold windows"
        case .fixWord: return "Fix how a word sounds"
        case .reply: return "Reply to the session"
        case .openSettings: return "Open settings"
        }
    }

    var detail: String {
        switch self {
        case .playPause: return "Plays highlighted text, the session you're looking at, or the next queued reply"
        case .stop: return "Stops reading and clears the current position"
        case .readSelection: return "Reads whatever is highlighted in any app"
        case .nextSection: return "Skips to the next heading or paragraph"
        case .previousSection: return "Back to the start of this section, then the one before"
        case .nextSentence: return "Skips ahead one sentence"
        case .previousSentence: return "Goes back one sentence"
        case .togglePanel: return "Opens or hides the PromptBack panel"
        case .toggleFold: return "Folds the player into its bar and closes the hub, or opens the player"
        case .fixWord: return "Opens a box to type a word and how to say it, then replays the sentence"
        case .reply: return "Opens a reply box for the selected or playing session; type or dictate, then Return sends it"
        case .openSettings: return "Opens PromptBack's settings page"
        }
    }
}

/// One shortcut: a single modifier key tapped once or twice (like right Option), or a
/// key combination with at least one modifier (like Control-Command-P).
struct Shortcut: Codable, Hashable {
    enum Kind: String, Codable { case tap, doubleTap, combo }

    var kind: Kind
    var keyCode: UInt16
    /// Device-independent modifier flags, for combos.
    var modifiers: UInt = 0
    /// What the key prints, captured when recorded, for combos.
    var keyLabel: String = ""

    // Modifier keys that can be tapped on their own.
    static let modifierKeys: [UInt16: (symbol: String, name: String, side: String)] = [
        54: ("⌘", "Cmd", "→"), 55: ("⌘", "Cmd", "←"),
        61: ("⌥", "Opt", "→"), 58: ("⌥", "Opt", "←"),
        62: ("⌃", "Ctrl", "→"), 59: ("⌃", "Ctrl", "←"),
        60: ("⇧", "Shift", "→"), 56: ("⇧", "Shift", "←"),
        63: ("fn", "", ""),
    ]

    static let rightOption = Shortcut(kind: .tap, keyCode: 61)
    static let rightOptionDouble = Shortcut(kind: .doubleTap, keyCode: 61)
    /// Control-Option-F (F is key code 3).
    static let controlOptionF = Shortcut(kind: .combo, keyCode: 3,
                                         modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue, keyLabel: "F")

    /// Labels for the key chips, in the order they're pressed.
    var chips: [String] {
        switch kind {
        case .tap, .doubleTap:
            guard let m = Self.modifierKeys[keyCode] else { return ["Key \(keyCode)"] }
            return [m.name.isEmpty ? m.symbol : "\(m.symbol) \(m.name) \(m.side)"]
        case .combo:
            let flags = NSEvent.ModifierFlags(rawValue: modifiers)
            var parts: [String] = []
            if flags.contains(.control) { parts.append("⌃ Ctrl") }
            if flags.contains(.option) { parts.append("⌥ Opt") }
            if flags.contains(.shift) { parts.append("⇧ Shift") }
            if flags.contains(.command) { parts.append("⌘ Cmd") }
            parts.append(keyLabel.isEmpty ? "Key \(keyCode)" : keyLabel)
            return parts
        }
    }

    var prefix: String? { kind == .doubleTap ? "Double tap" : nil }

    /// Carbon modifier mask for RegisterEventHotKey.
    var carbonModifiers: UInt32 {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// Readable label for special keys; letters and digits use what the key printed.
    static func label(forKeyCode code: UInt16, characters: String?) -> String {
        let special: [UInt16: String] = [
            49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 117: "Fwd Delete", 53: "Esc",
            123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        ]
        if let s = special[code] { return s }
        return (characters ?? "").uppercased()
    }

    static func isFunctionKey(_ code: UInt16) -> Bool {
        [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113].contains(code)
    }
}

/// The shortcuts for each action, saved in user defaults.
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    private let key = "shortcuts.v1"

    @Published private(set) var bindings: [ShortcutAction: [Shortcut]] = [:]
    /// Set while a shortcut field is recording, so the shortcuts don't fire.
    @Published var isRecording = false

    static let defaults: [ShortcutAction: [Shortcut]] = [
        .playPause: [.rightOption],
        .stop: [.rightOptionDouble],
        .toggleFold: [.controlOptionF],
    ]

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([String: [Shortcut]].self, from: data) {
            for (k, v) in saved { if let a = ShortcutAction(rawValue: k) { bindings[a] = v } }
            // Actions added since you last changed shortcuts start with their defaults,
            // unless you've already given that shortcut to something else.
            let used = Set(bindings.values.flatMap { $0 })
            for (a, v) in Self.defaults where saved[a.rawValue] == nil {
                bindings[a] = v.filter { !used.contains($0) }
            }
        } else {
            bindings = Self.defaults
        }
    }

    func shortcuts(for action: ShortcutAction) -> [Shortcut] { bindings[action] ?? [] }

    /// Assigns `shortcut` to `action` (replacing the one at `index`, or adding it). A shortcut
    /// can only do one thing, so it's taken off any other action; returns that action.
    @discardableResult
    func assign(_ shortcut: Shortcut, to action: ShortcutAction, at index: Int?) -> ShortcutAction? {
        var takenFrom: ShortcutAction?
        for a in ShortcutAction.allCases where a != action {
            if bindings[a]?.contains(shortcut) == true {
                bindings[a]?.removeAll { $0 == shortcut }
                takenFrom = a
            }
        }
        var list = bindings[action] ?? []
        list.removeAll { $0 == shortcut }
        if let i = index, i < list.count { list[i] = shortcut } else { list.append(shortcut) }
        bindings[action] = list
        save()
        return takenFrom
    }

    func remove(_ action: ShortcutAction, at index: Int) {
        guard var list = bindings[action], index < list.count else { return }
        list.remove(at: index)
        bindings[action] = list
        save()
    }

    func resetToDefaults() {
        bindings = Self.defaults
        save()
    }

    private func save() {
        let raw = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { UserDefaults.standard.set(data, forKey: key) }
    }
}
