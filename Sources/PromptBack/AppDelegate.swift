import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let controller = AppController()
    private var statusItem: NSStatusItem!
    private var panel: NSPanel!
    private var hubWindow: NSWindow?
    private let hubNav = HubNavigation()
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.settings.theme.apply()
        buildMainMenu()
        buildPanel()
        buildStatusItem()
        controller.showPanel = { [weak self] in self?.showPanel() }
        controller.toggleFold = { [weak self] in self?.toggleFold() }
        controller.foldHub = { [weak self] in self?.foldHub() }
        controller.showReply = { [weak self] id in
            guard let self = self else { return }
            let c = self.controller
            // The session you asked for, else the one you selected, the one playing, or the newest.
            let target = id ?? c.selectedSessionId ?? c.player.current?.sessionId
                ?? c.store.sessions.first(where: { $0.lastReply != nil })?.id
            guard let sid = target, c.store.session(sid) != nil else { return NSSound.beep() }
            c.composer.openReply(sessionId: sid)
        }
        controller.showPronunciationFix = { [weak self] in self?.controller.composer.openFixWord() }
        controller.composer.onOpenChange = { [weak self] open in self?.composerChanged(open: open) }
        controller.togglePanel = { [weak self] in
            guard let self = self else { return }
            self.panel.isVisible ? self.panel.orderOut(nil) : self.showPanel()
        }
        controller.openSettings = { [weak self] in self?.showHub(.settings) }
        controller.openHub = { [weak self] in self?.showHub(.home) }
        controller.openHubPage = { [weak self] page in self?.showHub(page) }
        controller.start()
        _ = LoginItem.shared // registers as a login item the first time

        // Opened by hand (Finder, Spotlight, Dock): show the hub. Started as a login item: stay
        // quietly in the menu bar.
        // PromptBack starts as the player's bar; the hub opens from the bar's gear or the menu bar.
        showPanel()

        // The Dock icon (shown while the hub is open) carries the number of new replies.
        controller.store.$sessions
            .receive(on: RunLoop.main)
            .sink { sessions in
                let n = sessions.filter { !$0.heard && $0.lastReply != nil }.count
                NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
            }
            .store(in: &cancellables)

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
            menu.addItem(withTitle: "Open PromptBack", action: #selector(showHubAction), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Show player", action: #selector(showPanelAction), keyEquivalent: "").target = self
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

    /// Room the drop-down text box takes under the bar.
    private static let composerHeight: CGFloat = 158

    /// The drop-down box opened or closed. Opening makes PromptBack active and the player
    /// the key window, so typing and Wispr Flow reach the box; on the bar, the window
    /// grows downward to fit it.
    private func composerChanged(open: Bool) {
        if open {
            if !panel.isVisible { showPanel() }
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        }
        guard controller.settings.playerCollapsed else { return }
        let titlebar = max(panel.frame.height - panel.contentLayoutRect.height, 0)
        let height = PromptBackDesign.panelBarHeight + (open ? Self.composerHeight : 0)
        let content = max(height - titlebar, 1)
        panel.contentMinSize = NSSize(width: PromptBackDesign.panelWidth, height: content)
        panel.contentMaxSize = NSSize(width: 10_000, height: content)
        var f = panel.frame
        let top = f.maxY
        f.size.height = height
        f.origin.y = top - height
        panel.setFrame(f, display: true, animate: true)
    }

    /// PromptBack lives in the menu bar and never shows a menu bar of its own, but text boxes
    /// only get ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z through an Edit menu, so it has a hidden one.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit PromptBack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    /// One bar, the player's: folds the open player and closes the hub, leaving the bar;
    /// from the bar (or nothing on screen), opens the player.
    private func toggleFold() {
        let s = controller.settings
        let hubShown = hubWindow?.isVisible == true
        let playerOpen = panel.isVisible && !s.playerCollapsed
        if hubShown || playerOpen {
            if hubShown { foldHub() } else { controller.setPlayerCollapsed?(true) }
        } else {
            if s.playerCollapsed { controller.setPlayerCollapsed?(false) }
            showPanel()
        }
    }

    /// Closes the hub and shows the player as a bar in its place.
    private func foldHub() {
        hubWindow?.close()
        if !controller.settings.playerCollapsed { controller.setPlayerCollapsed?(true) }
        showPanel()
    }

    @objc private func showSettingsAction() { showHub(.settings) }
    @objc private func showHubAction() { showHub(.home) }

    /// The main window, laid out like Wispr Flow's hub. PromptBack shows a Dock icon only
    /// while it's open, and goes back to living in the menu bar when it closes.
    private func showHub(_ page: HubPage) {
        hubNav.page = page
        if hubWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "PromptBack"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: HubView(controller: controller, player: controller.player,
                                                           store: controller.store, settings: controller.settings, nav: hubNav))
            w.setFrameAutosaveName("PromptBackHub")
            if !w.setFrameUsingName("PromptBackHub") { w.center() }
            // A frame saved while the hub could fold into a bar is too small; use its full size.
            if w.frame.height < 600 {
                let full = UserDefaults.standard.string(forKey: "hubExpandedFrame").map(NSRectFromString) ?? .zero
                if full.height >= 600 { w.setFrame(full, display: false) }
                else { w.setContentSize(NSSize(width: 1120, height: 760)); w.center() }
            }
            hubWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        hubWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === hubWindow else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Opening PromptBack again while it's running brings up the player (its bar when
    /// folded). The Dock icon only exists while the hub is open, so clicking it shows the hub.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if hubWindow?.isVisible == true { showHub(hubNav.page) } else { showPanel() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        ListeningStats.shared.flush()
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
        panel.isMovableByWindowBackground = controller.settings.playerCollapsed
        panel.contentView = NSHostingView(rootView: PanelView(controller: controller, player: controller.player,
                                                             store: controller.store, settings: controller.settings))
        panel.contentMinSize = NSSize(width: PromptBackDesign.panelWidth, height: PromptBackDesign.panelMinHeight)
        panel.setFrameAutosaveName("PromptBackPanel")
        // Older saved frames can predate the reader's minimum width.
        if !panel.setFrameUsingName("PromptBackPanel"), let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: f.maxX - panel.frame.width - 20, y: f.maxY - 20))
        }
        controller.setPlayerCollapsed = collapseHandler({ [weak self] in self?.panel }, setting: \.playerCollapsed) { [weak self] w, c in
            self?.applyPanelCollapse(w, c, toCorner: c)
        }
        if controller.settings.playerCollapsed {
            // A bar you resized before quitting keeps that width.
            if panel.frame.height <= PromptBackDesign.panelBarHeight + 40 {
                UserDefaults.standard.set(Double(panel.frame.width), forKey: "playerBarWidth")
            }
            applyPanelCollapse(panel, true, animate: false)
            return
        }
        let size = panel.contentLayoutRect.size
        if size.width < panel.contentMinSize.width || size.height < panel.contentMinSize.height {
            panel.setContentSize(NSSize(width: max(size.width, panel.contentMinSize.width),
                                        height: max(size.height, panel.contentMinSize.height)))
        }
    }

    private func applyPanelCollapse(_ w: NSWindow, _ collapsed: Bool, toCorner: Bool = false, animate: Bool = true) {
        applyCollapse(w, collapsed: collapsed, key: "panelExpandedFrame",
                      fullMin: NSSize(width: PromptBackDesign.panelWidth, height: PromptBackDesign.panelMinHeight),
                      toCorner: toCorner, animate: animate)
    }

    /// Folds the player into its bar or opens it back up. Folding with `toCorner` (when
    /// you press the chevron or the shortcut) sends the bar to the screen's top-right
    /// corner; otherwise it keeps the window's top edge, as opening does. Both keep the
    /// right edge. The open size is remembered under `key`, the bar's width separately.
    private func applyCollapse(_ w: NSWindow, collapsed: Bool, key: String, fullMin: NSSize,
                               toCorner: Bool = false, animate: Bool = true) {
        let d = PromptBackDesign.self
        // The open player moves by its header only, so dragging its split handle or clicking
        // a session row isn't taken as moving the window. A bar moves from anywhere.
        w.isMovableByWindowBackground = collapsed
        for b: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            w.standardWindowButton(b)?.isHidden = collapsed
        }
        var f = w.frame
        let top = f.maxY, right = f.maxX
        let barWidthKey = "playerBarWidth"
        if collapsed {
            if f.height > d.panelBarHeight + 40 { UserDefaults.standard.set(NSStringFromRect(f), forKey: key) }
            // The bar keeps its own width (you can resize it), narrower than the open player by default.
            let barWidth = UserDefaults.standard.double(forKey: barWidthKey)
            f.size.width = max(barWidth > 0 ? barWidth : 584, d.panelWidth)
            f.origin.x = right - f.width
            // Content sizes exclude the hidden title bar; the bar draws under it.
            let titlebar = max(w.frame.height - w.contentLayoutRect.height, 0)
            let barHeight = d.panelBarHeight + (controller.composer.isOpen ? Self.composerHeight : 0)
            let content = max(barHeight - titlebar, 1)
            w.contentMinSize = NSSize(width: d.panelWidth, height: content)
            w.contentMaxSize = NSSize(width: 10_000, height: content)
            f.size.height = barHeight
        } else {
            if f.height <= d.panelBarHeight + 40 { UserDefaults.standard.set(Double(f.width), forKey: barWidthKey) }
            w.contentMaxSize = NSSize(width: 10_000, height: 10_000)
            w.contentMinSize = fullMin
            let saved = UserDefaults.standard.string(forKey: key).map(NSRectFromString) ?? .zero
            f.size.height = max(saved.height > 0 ? saved.height : 620, fullMin.height)
            f.size.width = max(saved.width > 0 ? saved.width : 520, fullMin.width)
            f.origin.x = right - f.width // grow leftward, so a bar in the corner opens on screen
        }
        f.origin.y = top - f.height
        if collapsed, toCorner, let screen = (w.screen ?? NSScreen.main)?.visibleFrame {
            let margin: CGFloat = 12
            f.origin = NSPoint(x: screen.maxX - f.width - margin, y: screen.maxY - f.height - margin)
        }
        if let screen = (w.screen ?? NSScreen.main)?.visibleFrame {
            f.origin.y = max(f.origin.y, screen.minY)
            f.origin.x = min(max(f.origin.x, screen.minX), screen.maxX - f.width)
        }
        w.setFrame(f, display: true, animate: animate && w.isVisible)
    }

    /// Wires a window's collapse chevron: flip the setting, then resize. Shrinking waits a
    /// turn so SwiftUI swaps in the bar first and the full layout's minimum size lets go.
    private func collapseHandler(_ window: @escaping () -> NSWindow?, setting: ReferenceWritableKeyPath<Settings, Bool>,
                                 apply: @escaping (NSWindow, Bool) -> Void) -> (Bool) -> Void {
        { [weak self] collapsed in
            guard let self = self, let w = window() else { return }
            if collapsed {
                self.controller.settings[keyPath: setting] = true
                DispatchQueue.main.async { apply(w, true) }
            } else {
                apply(w, false)
                self.controller.settings[keyPath: setting] = false
            }
        }
    }

    private func showPanel() {
        panel.orderFrontRegardless()
    }
}
