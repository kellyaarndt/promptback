import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = AppController()
    private var statusItem: NSStatusItem!
    private var panel: NSPanel!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildPanel()
        buildStatusItem()
        controller.showPanel = { [weak self] in self?.showPanel() }
        controller.start()

        // Menu-bar icon reflects playback and the queue.
        controller.player.$state.combineLatest(controller.player.$queue)
            .receive(on: RunLoop.main)
            .sink { [weak self] state, queue in self?.updateIcon(playing: state == .playing, queued: queue.count) }
            .store(in: &cancellables)
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon(playing: false, queued: 0)
    }

    private func updateIcon(playing: Bool, queued: Int) {
        let name = playing ? "speaker.wave.2.fill" : "speaker.wave.2"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "PromptBack")
        statusItem.button?.title = queued > 0 ? " \(queued)" : ""
        statusItem.button?.imagePosition = .imageLeading
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Show PromptBack", action: #selector(showPanelAction), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Play / pause", action: #selector(playPause), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit PromptBack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }
        panel.isVisible ? panel.orderOut(nil) : showPanel()
    }

    @objc private func showPanelAction() { showPanel() }

    func applicationWillTerminate(_ notification: Notification) {
        controller.player.kokoro.shutdown()
    }
    @objc private func playPause() { controller.hotkeyTap() }

    /// A floating panel that never steals focus from the app you're working in.
    private func buildPanel() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: false)
        panel.title = "PromptBack"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: PanelView(controller: controller, player: controller.player,
                                                             store: controller.store, settings: controller.settings))
        panel.contentMinSize = NSSize(width: 420, height: 480)
        panel.setFrameAutosaveName("PromptBackPanel")
        if !panel.setFrameUsingName("PromptBackPanel"), let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - 440, y: f.maxY - 620))
        }
    }

    private func showPanel() {
        panel.orderFrontRegardless()
    }
}
