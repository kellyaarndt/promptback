import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = AppController()
    private var statusItem: NSStatusItem!
    private var panel: NSPanel!
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var openedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The launch event is only readable this early.
        openedAtLogin = launchedAsLoginItem()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.settings.theme.apply()
        buildPanel()
        buildStatusItem()
        controller.showPanel = { [weak self] in self?.showPanel() }
        controller.togglePanel = { [weak self] in
            guard let self = self else { return }
            self.panel.isVisible ? self.panel.orderOut(nil) : self.showPanel()
        }
        controller.openSettings = { [weak self] in self?.showSettings() }
        controller.start()
        _ = LoginItem.shared // registers as a login item the first time

        // Opened by hand (Finder, Spotlight, Dock): show the panel so it's clear PromptBack is
        // running. Started as a login item: stay quietly in the menu bar.
        if !openedAtLogin { showPanel() }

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

    /// The PromptBack logo as a template image, so macOS tints it for light and dark menu bars.
    private lazy var menuBarIcon: NSImage? = {
        let image = Bundle.main.image(forResource: "MenuBarIconTemplate")
        image?.isTemplate = true
        image?.size = NSSize(width: 18, height: 18)
        return image
    }()

    private func updateIcon(playing: Bool, queued: Int) {
        statusItem.button?.image = menuBarIcon
            ?? NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: "PromptBack")
        statusItem.button?.title = queued > 0 ? " \(queued)" : ""
        statusItem.button?.imagePosition = .imageLeading
        let state = playing ? "Playing a reply" : "Show PromptBack"
        let description = queued > 0 ? "\(state), \(queued) queued" : state
        statusItem.button?.toolTip = description
        statusItem.button?.setAccessibilityLabel(description)
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Show PromptBack", action: #selector(showPanelAction), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Play / pause", action: #selector(playPause), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Settings...", action: #selector(showSettingsAction), keyEquivalent: ",").target = self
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
    @objc private func showSettingsAction() { showSettings() }

    private func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 760),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "PromptBack Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(controller: controller, settings: controller.settings))
            w.center()
            w.setFrameAutosaveName("PromptBackSettings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true) // menu-bar apps must activate to take key presses
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Opening PromptBack again while it's running (from Applications, Spotlight or the Dock)
    /// shows the panel. Menu-bar apps have no window to bring back by default.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    private func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.player.kokoro.shutdown()
    }
    @objc private func playPause() { controller.hotkeyTap() }

    /// A floating panel that never steals focus from the app you're working in.
    private func buildPanel() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PromptBackDesign.panelWidth, height: 620),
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
        panel.contentMinSize = NSSize(width: PromptBackDesign.panelWidth, height: PromptBackDesign.panelMinHeight)
        panel.setFrameAutosaveName("PromptBackPanel")
        // Older saved frames can predate the reader's minimum width.
        if !panel.setFrameUsingName("PromptBackPanel"), let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: f.maxX - panel.frame.width - 20, y: f.maxY - 20))
        }
        let size = panel.contentLayoutRect.size
        if size.width < panel.contentMinSize.width || size.height < panel.contentMinSize.height {
            panel.setContentSize(NSSize(width: max(size.width, panel.contentMinSize.width),
                                        height: max(size.height, panel.contentMinSize.height)))
        }
    }

    private func showPanel() {
        panel.orderFrontRegardless()
    }
}
