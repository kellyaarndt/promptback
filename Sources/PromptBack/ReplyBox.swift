import AppKit
import PromptBackCore
import SwiftUI

private typealias Design = PromptBackDesign

/// "Reply to <session>": type or dictate (Wispr Flow types into it like any text box),
/// then Return sends it into the session as your own message. Shift-Return adds a line.
final class ReplyWindow {
    private let model: ReplyModel
    private var window: NSWindow?

    init(controller: AppController) {
        model = ReplyModel(controller: controller)
    }

    func show(for session: TrackedSession, below anchor: NSRect?) {
        let w = window ?? makeWindow()
        model.prepare(for: session)
        if let a = anchor, let screen = (NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main)?.visibleFrame {
            var origin = NSPoint(x: a.maxX - w.frame.width, y: a.minY - w.frame.height - 8)
            if origin.y < screen.minY { origin.y = a.maxY + 8 }
            origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - w.frame.width - 8)
            origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - w.frame.height)
            w.setFrameOrigin(origin)
        }
        w.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let w = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 230),
                         styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Reply"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.hidesOnDeactivate = false
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        model.close = { [weak w] in w?.orderOut(nil) }
        w.contentView = NSHostingView(rootView: ReplyView(model: model))
        w.center()
        window = w
        return w
    }
}

final class ReplyModel: ObservableObject {
    enum Status: Equatable { case editing, sending, sent, problem(String) }

    @Published var text = ""
    @Published var status: Status = .editing
    @Published var focusRequest = 0
    @Published private(set) var sessionTitle = ""
    @Published private(set) var hostLabel = ""
    private var sessionId: String?
    private let controller: AppController
    var close: () -> Void = {}

    init(controller: AppController) { self.controller = controller }

    var canSend: Bool {
        guard let id = sessionId, let s = controller.store.session(id) else { return false }
        return SessionSender.canSend(to: s)
    }

    func prepare(for s: TrackedSession) {
        if sessionId != s.id { text = "" } // a draft for another session doesn't carry over
        sessionId = s.id
        sessionTitle = s.title
        hostLabel = s.host.label
        status = SessionSender.canSend(to: s) ? .editing
            : .problem("\(s.host.label) sessions can't take replies directly yet. Send copies your reply and opens the session so you can paste it.")
        focusRequest += 1
    }

    func send() {
        guard let id = sessionId, let s = controller.store.session(id),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, status != .sending else { return }
        status = .sending
        controller.sender.send(text, to: s) { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .delivered:
                self.status = .sent
                self.text = ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if self.status == .sent { self.close() } }
            case .notConfirmed(let why):
                self.status = .problem(why)
            }
        }
    }
}

private struct ReplyView: View {
    @ObservedObject var model: ReplyModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Reply to \(model.sessionTitle)").font(Design.body.weight(.semibold)).lineLimit(1)
                Text("\(model.hostLabel) · sent as your own message").font(Design.detail).foregroundStyle(Design.muted)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.text)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) { return .ignored } // Shift-Return: new line
                        model.send()
                        return .handled
                    }
                if model.text.isEmpty {
                    Text("Type, or dictate with Wispr Flow…")
                        .font(.system(size: 14))
                        .foregroundStyle(Design.muted)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(6)
            .frame(minHeight: 80)
            .background(Design.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Design.action : Design.border) }
            HStack(alignment: .firstTextBaseline) {
                statusLine
                Spacer()
                Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                Button(model.canSend ? "Send" : "Copy and open") { model.send() }
                    .disabled(model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.status == .sending)
            }
        }
        .padding(Design.Space.large)
        .padding(.top, Design.Space.small)
        .frame(minWidth: 360, minHeight: 200)
        .background(Design.canvas)
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { _, _ in focused = true }
    }

    @ViewBuilder private var statusLine: some View {
        switch model.status {
        case .editing:
            Text("Return sends · Shift-Return for a new line").font(Design.detail).foregroundStyle(Design.muted)
        case .sending:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Sending…").font(Design.detail).foregroundStyle(Design.muted)
            }
        case .sent:
            Label("Sent. Claude has it.", systemImage: "checkmark.circle.fill")
                .font(Design.detail.weight(.semibold)).foregroundStyle(Design.success)
        case .problem(let why):
            Text(why).font(Design.detail).foregroundStyle(Design.attention).fixedSize(horizontal: false, vertical: true)
        }
    }
}
