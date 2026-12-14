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

// MARK: hub pages: Shortcuts, Voice, Settings

/// Shared look for the hub's pages: a section title with an optional line under it.
struct HubSection<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) {
            VStack(alignment: .leading, spacing: Design.Space.xSmall) {
                Text(title).font(Design.section).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(Design.detail).foregroundStyle(Design.muted) }
            }
            content()
        }
    }
}

struct HubCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) { content() }
            .padding(Design.Space.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PromptBackCard(fill: Design.surface))
    }
}

struct ShortcutsPage: View {
    @ObservedObject var shortcuts: ShortcutStore = .shared
    @StateObject private var recorder = ShortcutRecorder()

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) {
            Text("Choose your preferred shortcuts for PromptBack.").foregroundStyle(Design.muted)
            ForEach(ShortcutAction.allCases) { action in
                ShortcutRow(action: action, shortcuts: shortcuts.shortcuts(for: action), recorder: recorder)
            }
            if let msg = recorder.message {
                PromptBackNotice(symbol: "keyboard", title: "Shortcut update", detail: msg, tone: Design.attention) { EmptyView() }
            }
            HStack {
                Text("Tapping a modifier on its own needs Accessibility permission. Key combinations work in every app.")
                    .font(Design.detail).foregroundStyle(Design.muted)
                Spacer()
                Button("Reset to defaults") { recorder.cancel(); shortcuts.resetToDefaults() }
            }
        }
        .onDisappear { recorder.cancel() }
    }
}

struct VoicePage: View {
    @ObservedObject var controller: AppController
    @ObservedObject var settings: Settings
    @ObservedObject var models: KokoroModelStore = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xLarge) {
            HubSection(title: "Voice", subtitle: "Natural voices run on this Mac with Kokoro. Nothing you hear leaves your computer.") {
                HubCard {
                    if controller.kokoroVoices.isEmpty {
                        Text(models.state == .missing
                             ? "Download the natural voices (\(KokoroModelStore.downloadSizeText), once) to choose one. Until then a Mac voice reads."
                             : "Voices appear here once the download finishes.")
                            .foregroundStyle(Design.muted)
                        if models.state == .missing { Button("Download voices") { models.download() } }
                        if case .downloading(let f) = models.state { ProgressView(value: f) }
                    } else {
                        HStack {
                            Picker("Voice", selection: $settings.voiceId) {
                                ForEach(controller.kokoroVoices.sorted(by: Self.kokoroOrder), id: \.self) { v in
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
                }
            }
            HubSection(title: "Volume", subtitle: "PromptBack's voice next to your music and other sounds. Above 100% the voice itself is made louder.") {
                HubCard {
                    VolumeSlider(settings: settings, player: controller.player).frame(maxWidth: 360)
                }
            }
            PronunciationSection(player: controller.player)
            HubSection(title: "Speed", subtitle: "From 1x to 2x. Changes apply from the next sentence.") {
                HubCard {
                    HStack {
                        Slider(value: $settings.speed, in: 1.0...2.0, step: 0.1) { editing in
                            if !editing { controller.player.settingsChanged() }
                        }
                        .frame(maxWidth: 320)
                        .accessibilityLabel("Playback speed")
                        Text(String(format: "%.1fx", settings.speed)).monospacedDigit()
                    }
                }
            }
        }
    }

    /// British voices first, then American; women before men within each.
    static func kokoroOrder(_ a: String, _ b: String) -> Bool {
        func rank(_ v: String) -> Int { ["bf", "bm", "af", "am"].firstIndex(of: String(v.prefix(2))) ?? 9 }
        return rank(a) != rank(b) ? rank(a) < rank(b) : a < b
    }
}

/// 0 to 200%, used on the Voice page and in the player's volume popover.
struct VolumeSlider: View {
    @ObservedObject var settings: Settings
    let player: Player

    var body: some View {
        HStack(spacing: Design.Space.small) {
            Image(systemName: "speaker.fill").foregroundStyle(Design.muted).accessibilityHidden(true)
            Slider(value: $settings.volume, in: 0...2, step: 0.05)
                .onChange(of: settings.volume) { _, _ in player.volumeChanged() }
                .accessibilityLabel("PromptBack volume")
                .accessibilityValue("\(Int((settings.volume * 100).rounded())) percent")
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(Design.muted).accessibilityHidden(true)
            Text("\(Int((settings.volume * 100).rounded()))%")
                .font(Design.detail.monospacedDigit().weight(.semibold))
                .frame(width: 40, alignment: .trailing)
        }
    }
}

/// Words the voice gets wrong, each spelled the way it should sound.
struct PronunciationSection: View {
    let player: Player
    @ObservedObject var store: PronunciationStore = .shared

    var body: some View {
        HubSection(title: "Pronunciation",
                   subtitle: "Spell a word the way it should sound. Spaces split it into separate words, so KelOS can be Kell oh ess.") {
            HubCard {
                if store.entries.isEmpty {
                    Text("No words yet.").foregroundStyle(Design.muted)
                }
                ForEach($store.entries) { $entry in
                    HStack(spacing: Design.Space.small) {
                        TextField("Word", text: $entry.word)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .accessibilityLabel("Word")
                        Image(systemName: "arrow.right").foregroundStyle(Design.muted).accessibilityHidden(true)
                        TextField("Say it as", text: $entry.sayAs)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                            .accessibilityLabel("Say it as")
                        PromptBackIconButton(symbol: "speaker.wave.2", title: "Hear it") {
                            player.sampleText(entry.sayAs)
                        }
                        .disabled(entry.sayAs.trimmingCharacters(in: .whitespaces).isEmpty)
                        PromptBackIconButton(symbol: "trash", title: "Remove word") { store.remove(entry.id) }
                    }
                }
                Button {
                    store.add()
                } label: {
                    Label("Add word", systemImage: "plus")
                }
                Text("Capitals don't matter, and only whole words match, so \"KelOS's\" is fixed too. Changes apply from the next sentence.")
                    .font(Design.detail).foregroundStyle(Design.muted)
            }
        }
    }
}

struct GeneralSettingsPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject private var loginItem = LoginItem.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xLarge) {
            HubSection(title: "Appearance", subtitle: "Match your Mac, or always use light or dark.") {
                HubCard {
                    Picker("Theme", selection: $settings.theme) {
                        ForEach(Theme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Theme")
                    .frame(maxWidth: 360)
                }
            }
            HubSection(title: "Sessions", subtitle: "When a session you follow gets a reply, PromptBack queues it, shows the player, notifies you and starts its summary.") {
                HubCard {
                    Toggle("Follow every new session", isOn: $settings.watchAllNew)
                    Toggle("Play a sound when a followed session replies", isOn: $settings.playDing)
                    Toggle("Bring the session forward when I press Play", isOn: $settings.openSessionOnPlay)
                    Toggle("Pause when the microphone turns on or right Command is pressed", isOn: $settings.pauseOnMic)
                }
            }
            HubSection(title: "Startup") {
                HubCard {
                    Toggle("Open PromptBack when I log in", isOn: Binding(get: { loginItem.isEnabled }, set: { loginItem.set($0) }))
                    if loginItem.needsApproval {
                        HStack {
                            Text("macOS needs your OK in Login Items.").font(Design.detail).foregroundStyle(Design.attention)
                            Button("Open Login Items") { loginItem.openLoginItemsSettings() }
                        }
                    }
                    if let err = loginItem.error { Text(err).font(Design.detail).foregroundStyle(Design.danger) }
                }
            }
            HStack {
                Spacer()
                Button("Quit PromptBack") { NSApp.terminate(nil) }
            }
        }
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
