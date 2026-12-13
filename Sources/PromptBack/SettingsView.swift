import AppKit
import SwiftUI

private typealias Design = PromptBackDesign

// MARK: recorder

/// Records a new shortcut from the keyboard while a shortcut field is in edit mode.
/// Tap a modifier once or twice, or press a key with at least one modifier. Esc cancels.
final class ShortcutRecorder: ObservableObject {
    struct Target: Equatable { let action: ShortcutAction; let index: Int? }

    @Published private(set) var target: Target?
    @Published var message: String?

    private let store = ShortcutStore.shared
    private var monitor: Any?
    private var downKey: UInt16?
    private var downAt: Date?
    private var otherKey = false
    private var pending: (key: UInt16, work: DispatchWorkItem)?

    func begin(_ action: ShortcutAction, index: Int?) {
        cancel()
        target = Target(action: action, index: index)
        message = nil
        store.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            self?.handle(e)
            return nil // swallow keys while recording
        }
    }

    func cancel() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        pending?.work.cancel()
        pending = nil
        downKey = nil
        target = nil
        store.isRecording = false
    }

    private func commit(_ s: Shortcut) {
        guard let t = target else { return }
        if let from = store.assign(s, to: t.action, at: t.index) {
            message = "\(s.chips.joined(separator: " ")) moved here from \u{201C}\(from.title)\u{201D}."
        }
        cancel()
    }

    private func handle(_ e: NSEvent) {
        if e.type == .keyDown {
            otherKey = true
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            if e.keyCode == 53, mods.isEmpty { return cancel() } // Esc
            let hasModifier = !mods.intersection([.command, .option, .control]).isEmpty
            guard hasModifier || Shortcut.isFunctionKey(e.keyCode) else {
                message = "Add \u{2318}, \u{2325} or \u{2303} to that key, or tap a modifier key on its own."
                return
            }
            commit(Shortcut(kind: .combo, keyCode: e.keyCode, modifiers: mods.rawValue,
                            keyLabel: Shortcut.label(forKeyCode: e.keyCode, characters: e.charactersIgnoringModifiers)))
            return
        }

        // flagsChanged: a modifier tapped on its own, once or twice.
        let code = e.keyCode
        guard Shortcut.modifierKeys[code] != nil else { return }
        let down = e.modifierFlags.contains(flag(for: code))
        if down {
            otherKey = downKey != nil
            downKey = code
            downAt = Date()
        } else if downKey == code, let at = downAt {
            downKey = nil
            let clean = !otherKey && Date().timeIntervalSince(at) < 0.5
            otherKey = false
            guard clean else { return }
            if let p = pending, p.key == code {
                p.work.cancel()
                pending = nil
                commit(Shortcut(kind: .doubleTap, keyCode: code))
            } else {
                let work = DispatchWorkItem { [weak self] in self?.commit(Shortcut(kind: .tap, keyCode: code)) }
                pending = (code, work)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            }
        }
    }

    private func flag(for code: UInt16) -> NSEvent.ModifierFlags {
        switch code {
        case 54, 55: return .command
        case 58, 61: return .option
        case 59, 62: return .control
        case 56, 60: return .shift
        default: return .function
        }
    }
}

// MARK: settings window

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var settings: Settings
    @ObservedObject var shortcuts: ShortcutStore = .shared
    @StateObject private var recorder = ShortcutRecorder()
    @ObservedObject private var loginItem = LoginItem.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xLarge) {
                HStack(spacing: Design.Space.small) {
                    PromptBackBrandMark()
                    Text("Settings").font(Design.display)
                }
                .accessibilityAddTraits(.isHeader)

                section("Appearance") {
                    card {
                        Picker("Appearance", selection: $settings.theme) {
                            ForEach(Theme.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("Appearance")
                        .frame(maxWidth: 360)
                    }
                }

                section("Shortcuts") {
                    ForEach(ShortcutAction.allCases) { action in
                        ShortcutRow(action: action, shortcuts: shortcuts.shortcuts(for: action), recorder: recorder)
                    }
                    if let msg = recorder.message {
                        PromptBackNotice(symbol: "keyboard", title: "Shortcut update",
                                         detail: msg, tone: Design.attention) { EmptyView() }
                    }
                    HStack {
                        Text("Tapping a modifier on its own needs Accessibility permission. Key combinations work in every app.")
                            .font(Design.detail).foregroundStyle(Design.muted)
                        Spacer()
                        Button("Reset to defaults") { recorder.cancel(); shortcuts.resetToDefaults() }
                    }
                }

                section("Voice", subtitle: "Natural voices run on this Mac with Kokoro.") {
                    card {
                        if controller.kokoroVoices.isEmpty {
                            Text("Download natural voices from the playback panel to choose a voice.")
                                .foregroundStyle(Design.muted)
                        } else {
                            HStack {
                                Picker("Voice", selection: $settings.voiceId) {
                                    ForEach(controller.kokoroVoices.sorted(by: kokoroOrder), id: \.self) { v in
                                        Text(KokoroEngine.displayName(v)).tag(KokoroEngine.voicePrefix + v)
                                    }
                                }
                                .frame(maxWidth: 320)
                                .onChange(of: settings.voiceId) { _, id in
                                    controller.player.resetVoiceFallback()
                                    controller.player.kokoro.warmUp(voiceId: id)
                                    controller.player.settingsChanged()
                                }
                                Button("Sample") { controller.player.sampleVoice() }
                            }
                        }
                        HStack {
                            Text("Speed")
                            Slider(value: $settings.speed, in: 1.0...2.0, step: 0.1) { editing in
                                if !editing { controller.player.settingsChanged() }
                            }
                            .frame(maxWidth: 260)
                            .accessibilityLabel("Playback speed")
                            Text(String(format: "%.1fx", settings.speed)).monospacedDigit()
                        }
                    }
                }

                section("Sessions", subtitle: "When PromptBack dings and what Play does.") {
                    card {
                        Toggle("Open PromptBack when I log in", isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.set($0) }))
                        if loginItem.needsApproval {
                            HStack {
                                Text("macOS needs your OK in Login Items.").font(.callout).foregroundStyle(.orange)
                                Button("Open Login Items") { loginItem.openLoginItemsSettings() }
                            }
                        }
                        if let err = loginItem.error { Text(err).font(.callout).foregroundStyle(.red) }
                        Toggle("Mark every new session to ding", isOn: $settings.watchAllNew)
                        Toggle("Play a ding sound", isOn: $settings.playDing)
                        Toggle("Bring the session forward when I press Play", isOn: $settings.openSessionOnPlay)
                        Toggle("Pause when the microphone turns on or right Command is pressed", isOn: $settings.pauseOnMic)
                    }
                }

                HStack {
                    Spacer()
                    Button("Quit PromptBack") { NSApp.terminate(nil) }
                }
            }
            .padding(Design.Space.xxLarge)
            .frame(maxWidth: 760)
        }
        .frame(minWidth: 640, minHeight: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.canvas)
        .foregroundStyle(Design.text)
        .tint(Design.action)
        .font(Design.body)
        .onDisappear { recorder.cancel() }
    }

    private func section<Content: View>(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) {
            VStack(alignment: .leading, spacing: Design.Space.xSmall) {
                Text(title).font(Design.section).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(Design.detail).foregroundStyle(Design.muted)
                }
            }
            content()
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) { content() }
            .padding(Design.Space.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PromptBackCard(fill: Design.surface))
    }

    /// British voices first, then American; women before men within each.
    private func kokoroOrder(_ a: String, _ b: String) -> Bool {
        func rank(_ v: String) -> Int { ["bf", "bm", "af", "am"].firstIndex(of: String(v.prefix(2))) ?? 9 }
        return rank(a) != rank(b) ? rank(a) < rank(b) : a < b
    }
}

/// One action with its shortcuts: chips, pencil to change, trash to remove, + to add another.
struct ShortcutRow: View {
    let action: ShortcutAction
    let shortcuts: [Shortcut]
    @ObservedObject var recorder: ShortcutRecorder
    private let maxPerAction = 2

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.large) {
            VStack(alignment: .leading, spacing: Design.Space.xSmall) {
                Text(action.title).font(Design.body.weight(.semibold))
                Text(action.detail).font(Design.detail).foregroundStyle(Design.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: Design.Space.small) {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: Design.Space.small) {
                        field(index: i, shortcut: s)
                        if i == shortcuts.count - 1 && shortcuts.count < maxPerAction {
                            addButton
                        } else {
                            Color.clear.frame(width: 32)
                        }
                    }
                }
                if shortcuts.isEmpty || isRecordingNew {
                    HStack(spacing: Design.Space.small) {
                        field(index: nil, shortcut: nil)
                        Color.clear.frame(width: 32)
                    }
                }
            }
        }
        .padding(Design.Space.medium)
        .modifier(PromptBackCard(fill: Design.surface))
    }

    private var isRecordingNew: Bool {
        recorder.target == .init(action: action, index: nil) && !shortcuts.isEmpty
    }

    private var addButton: some View {
        PromptBackIconButton(symbol: "plus", title: "Add another shortcut for \(action.title)",
                             kind: .secondary, size: 32) {
            recorder.begin(action, index: nil)
        }
    }

    private func field(index: Int?, shortcut: Shortcut?) -> some View {
        let recording = recorder.target == .init(action: action, index: index)
        return HStack(spacing: Design.Space.xSmall) {
            if recording {
                Text("Press keys or tap a modifier. Esc cancels.")
                    .font(Design.detail).foregroundStyle(Design.text)
            } else if let s = shortcut {
                if let prefix = s.prefix { Text(prefix).font(Design.detail).foregroundStyle(Design.muted) }
                ForEach(s.chips, id: \.self) { chip in
                    Text(chip)
                        .font(Design.detail.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, Design.Space.xSmall).padding(.vertical, Design.Space.xSmall)
                        .background(Design.inset, in: RoundedRectangle(cornerRadius: Design.Radius.chip))
                }
            } else {
                Text("Add a shortcut").font(Design.detail).foregroundStyle(Design.muted)
            }
            Spacer(minLength: Design.Space.xSmall)
            PromptBackIconButton(symbol: recording ? "xmark" : (shortcut == nil ? "plus" : "pencil"),
                                 title: recording ? "Cancel recording" : (shortcut == nil ? "Add shortcut" : "Change shortcut"),
                                 size: 26) {
                recording ? recorder.cancel() : recorder.begin(action, index: index)
            }
            if let i = index, !recording {
                PromptBackIconButton(symbol: "trash", title: "Remove shortcut", size: 26) {
                    ShortcutStore.shared.remove(action, at: i)
                }
            }
        }
        .padding(.horizontal, Design.Space.small)
        .frame(width: 288, height: 34)
        .background(Design.canvas, in: RoundedRectangle(cornerRadius: Design.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: Design.Radius.control)
                .strokeBorder(recording ? Design.action : Design.border, lineWidth: recording ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { if !recording { recorder.begin(action, index: index) } }
    }
}
