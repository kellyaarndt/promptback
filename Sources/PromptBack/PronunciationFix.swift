import AppKit
import PromptBackCore
import SwiftUI

private typealias Design = PromptBackDesign

/// A panel that can take typing while another app stays active, the way Spotlight does.
/// macOS won't hand focus to PromptBack on request, so its text boxes live in these.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// "Fix how a word sounds" in a small window of its own. The player is a panel that never
/// takes keyboard focus (so it doesn't pull you out of your app), and a popover attached
/// to it couldn't reliably take typing either; this window becomes key when it opens.
final class PronunciationFixWindow {
    private let model: FixModel
    private var window: NSWindow?

    init(player: Player, openList: @escaping () -> Void) {
        model = FixModel(player: player, openList: openList)
    }

    /// Opens the window just under `anchor` (the player), ready to type.
    func show(below anchor: NSRect?) {
        let w = window ?? makeWindow()
        if let a = anchor, let screen = (NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main)?.visibleFrame {
            var origin = NSPoint(x: a.maxX - w.frame.width, y: a.minY - w.frame.height - 8)
            if origin.y < screen.minY { origin.y = a.maxY + 8 } // no room below
            origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - w.frame.width - 8)
            origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - w.frame.height)
            w.setFrameOrigin(origin)
        }
        model.prepare()
        // macOS won't hand focus to another app on request, so this panel takes the keyboard
        // without activating PromptBack, the way launchers like Spotlight do.
        w.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let w = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 170),
                         styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.hidesOnDeactivate = false
        w.title = "Fix how a word sounds"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden // the heading inside says it
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.contentView = NSHostingView(rootView: FixView(model: model, close: { [weak w] in w?.close() }))
        w.center()
        window = w
        return w
    }
}

final class FixModel: ObservableObject {
    @Published var text = ""
    @Published var message: String?
    @Published var focusRequest = 0
    let player: Player
    let openList: () -> Void

    init(player: Player, openList: @escaping () -> Void) {
        self.player = player
        self.openList = openList
    }

    func prepare() {
        message = nil
        focusRequest += 1
    }

    /// Saves the fix, then replays the current sentence (or says the word) with it.
    func save() {
        guard let fix = PronunciationCommand.parse(text) else {
            message = "Write the word, then \"as\", then how to say it: \"ElevenLabs as 11 Labs\"."
            return
        }
        PronunciationStore.shared.set(fix.word, sayAs: fix.sayAs)
        message = "Saved: \(fix.word) is now said as \"\(fix.sayAs)\". Listen for it now."
        text = ""
        player.pronunciationChanged(word: fix.word)
    }
}

private struct FixView: View {
    @ObservedObject var model: FixModel
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            Text("Fix how a word sounds").font(Design.body.weight(.semibold))
            TextField("ElevenLabs as 11 Labs", text: $model.text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(model.save)
            Text(model.message ?? "Type the word, then how to say it, like \"KelOS as Kell oh ess\".")
                .font(Design.detail)
                .foregroundStyle(model.message?.hasPrefix("Saved") == true ? Design.success : Design.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("All words…") { close(); model.openList() }
                    .buttonStyle(.link)
                    .font(Design.detail)
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                Button("Save and hear it", action: model.save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Design.Space.large)
        .padding(.top, Design.Space.medium) // clear of the window's close button
        .frame(width: 360)
        .background(Design.canvas)
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { _, _ in focused = true }
    }
}
