import AppKit
import PromptBackCore
import SwiftUI

private typealias Design = PromptBackDesign

/// The text box that drops down inside the player: a reply to a session, or a fix for
/// how a word sounds. It lives in the player (under the bar, or under the open player's
/// controls) rather than a window of its own.
///
/// The player normally never takes focus from the app you're in. Opening the box is the
/// exception: PromptBack becomes the active app, because typing, ⌘V and Wispr Flow (which
/// types into the active app) only reach the active app. Sending or cancelling puts you
/// back in the app you came from.
final class Composer: ObservableObject {
    enum Mode: Equatable { case reply(sessionId: String), fixWord }
    enum Status: Equatable { case ready, working, done(String), problem(String) }

    @Published private(set) var mode: Mode?
    @Published var text = ""
    @Published private(set) var status: Status = .ready
    @Published private(set) var focusRequest = 0

    /// Told when the box opens or closes, so the app can activate and size the player.
    var onOpenChange: ((Bool) -> Void)?
    private weak var controller: AppController?
    private var previousApp: NSRunningApplication?

    init(controller: AppController) { self.controller = controller }

    var isOpen: Bool { mode != nil }

    var replySession: TrackedSession? {
        if case .reply(let id) = mode { return controller?.store.session(id) }
        return nil
    }

    // MARK: open and close

    func openReply(sessionId: String) {
        if mode != .reply(sessionId: sessionId) { text = "" } // a draft for another session doesn't carry over
        open(.reply(sessionId: sessionId))
        if let s = replySession, !SessionSender.canSend(to: s) {
            status = .problem("\(s.host.label) sessions can't take replies directly yet. Send copies your reply and opens the session so you can paste it.")
        }
    }

    func openFixWord() {
        if mode != .fixWord { text = "" }
        open(.fixWord)
    }

    private func open(_ m: Mode) {
        let front = NSWorkspace.shared.frontmostApplication
        if !isOpen, front?.bundleIdentifier != Bundle.main.bundleIdentifier { previousApp = front }
        mode = m
        status = .ready
        onOpenChange?(true)
        focusRequest += 1
    }

    /// Closes the box; with `returning`, puts you back in the app you came from.
    func close(returning: Bool = true) {
        guard isOpen else { return }
        mode = nil
        status = .ready
        onOpenChange?(false)
        if returning { previousApp?.activate() }
    }

    // MARK: submit

    func submit() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, status != .working else { return }
        switch mode {
        case .reply: sendReply()
        case .fixWord: saveFix()
        case nil: break
        }
    }

    private func sendReply() {
        guard let c = controller, let s = replySession else { return }
        status = .working
        c.sender.send(text, to: s, returnTo: previousApp) { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .delivered:
                self.status = .done(s.host == .codex ? "Sent. Codex has it." : "Sent. Claude has it.")
                self.text = ""
                // The sender already took you back to your app.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    if case .done = self.status { self.close(returning: false) }
                }
            case .notConfirmed(let why):
                self.status = .problem(why)
            }
        }
    }

    private func saveFix() {
        guard let fix = PronunciationCommand.parse(text) else {
            status = .problem("Write the word, then \"as\", then how to say it: \"ElevenLabs as 11 Labs\".")
            return
        }
        PronunciationStore.shared.set(fix.word, sayAs: fix.sayAs)
        status = .done("Saved: \(fix.word) is now said as \"\(fix.sayAs)\". Listen for it now.")
        text = ""
        controller?.player.pronunciationChanged(word: fix.word)
    }
}

/// The drop-down box itself, shared by the bar and the open player.
struct ComposerDrawer: View {
    @ObservedObject var composer: Composer
    var openList: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            HStack(alignment: .firstTextBaseline) {
                Text(heading).font(Design.body.weight(.semibold)).lineLimit(1)
                Spacer()
                Button { composer.close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Design.muted)
                    .help("Close")
                    .keyboardShortcut(.cancelAction)
            }
            if case .reply = composer.mode {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $composer.text)
                        .font(.system(size: 14))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .onKeyPress(.return, phases: .down) { press in
                            if press.modifiers.contains(.shift) { return .ignored } // Shift-Return: new line
                            composer.submit()
                            return .handled
                        }
                    if composer.text.isEmpty {
                        Text("Type, or dictate with Wispr Flow…")
                            .font(.system(size: 14)).foregroundStyle(Design.muted)
                            .padding(.leading, 5).allowsHitTesting(false)
                    }
                }
                .padding(6)
                .frame(height: 64)
                .background(Design.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Design.action : Design.border) }
            } else {
                TextField("ElevenLabs as 11 Labs", text: $composer.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(composer.submit)
            }
            HStack(alignment: .firstTextBaseline) {
                statusLine
                Spacer(minLength: Design.Space.small)
                if composer.mode == .fixWord {
                    Button("All words…", action: openList).buttonStyle(.link).font(Design.detail)
                }
                Button(submitTitle, action: composer.submit)
                    .controlSize(.small)
                    .disabled(composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || composer.status == .working)
            }
        }
        .padding(Design.Space.medium)
        .background(Design.inset, in: RoundedRectangle(cornerRadius: Design.Radius.card))
        // A click in the box asks macOS again to make PromptBack active, in case it declined
        // when the box opened; typing and Wispr Flow need it.
        .simultaneousGesture(TapGesture().onEnded { if !NSApp.isActive { NSApp.activate() } })
        .onAppear { focused = true }
        .onChange(of: composer.focusRequest) { _, _ in focused = true }
    }

    private var heading: String {
        if let s = composer.replySession { return "Reply to \(s.title)" }
        return "Fix how a word sounds"
    }

    private var submitTitle: String {
        if composer.mode == .fixWord { return "Save and hear it" }
        if let s = composer.replySession, !SessionSender.canSend(to: s) { return "Copy and open" }
        return "Send"
    }

    @ViewBuilder private var statusLine: some View {
        switch composer.status {
        case .ready:
            Text(composer.mode == .fixWord ? "Word, then \"as\", then how to say it" : "Return sends · Shift-Return for a new line · sent as you")
                .font(Design.detail).foregroundStyle(Design.muted).lineLimit(1)
        case .working:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Sending…").font(Design.detail).foregroundStyle(Design.muted)
            }
        case .done(let msg):
            Label(msg, systemImage: "checkmark.circle.fill").font(Design.detail.weight(.semibold))
                .foregroundStyle(Design.success).lineLimit(2)
        case .problem(let msg):
            Text(msg).font(Design.detail).foregroundStyle(Design.attention).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shows the drop-down box while it's open. A view of its own so the bar and the player
/// redraw when it opens or closes.
struct ComposerSlot: View {
    @ObservedObject var composer: Composer
    var padding: EdgeInsets = EdgeInsets()
    var openList: () -> Void = {}

    var body: some View {
        if composer.isOpen {
            ComposerDrawer(composer: composer, openList: openList).padding(padding)
        }
    }
}
