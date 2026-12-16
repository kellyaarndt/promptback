import AppKit
import Combine
import PromptBackCore

/// Wires sources, sessions, the player and the hotkey together.
final class AppController: ObservableObject {
    let settings = Settings.shared
    let store = SessionStore()
    let player = Player()
    let notifier = Notifier()
    let hotkeys = HotkeyMonitor()
    let mic = MicMonitor()
    private var server: LocalServer?

    @Published var serverError: String?
    /// The session you clicked. It follows whatever starts playing; clicking another row
    /// selects it without interrupting, and Play or the hotkey then switches to it.
    @Published var selectedSessionId: String?
    private var followCurrent: AnyCancellable?
    @Published var accessibilityGranted = false
    @Published var kokoroVoices: [String] = KokoroEngine.isInstalled ? KokoroEngine.knownVoices : []
    let models = KokoroModelStore.shared
    private var modelWatch: AnyCancellable?

    /// Set by the app delegate.
    var showPanel: (() -> Void)?
    var togglePanel: (() -> Void)?
    var toggleFold: (() -> Void)?
    var showPronunciationFix: (() -> Void)?
    /// Opens the reply box for a session (the selected or playing one when nil).
    var showReply: ((_ sessionId: String?) -> Void)?
    let sender = SessionSender()
    let codex = CodexWatcher()
    /// The drop-down text box in the player (reply, or fix how a word sounds).
    private(set) lazy var composer = Composer(controller: self)
    var openSettings: (() -> Void)?
    /// Folds the player into a bar (true) or opens it back up.
    var setPlayerCollapsed: ((Bool) -> Void)?
    /// Closes the hub and leaves the player's bar: PromptBack shows one bar at most.
    var foldHub: (() -> Void)?
    var openHub: (() -> Void)?
    var openHubPage: ((HubPage) -> Void)?

    init() {
        player.store = store
        store.onPromptSubmitted = { [weak self] id, prompt in self?.sender.promptSubmitted(sessionId: id, prompt: prompt) }
        player.pruneQueue(knownSessions: Set(store.sessions.map(\.id)))
        followCurrent = player.$current.sink { [weak self] r in self?.selectedSessionId = r?.sessionId }
        store.onWatchedReply = { [weak self] s in self?.watchedReplyArrived(s) }
        store.onRemoved = { [weak self] ids in
            ids.forEach { self?.player.removeFromQueue(sessionId: $0); self?.notifier.clear($0) }
        }
        notifier.onPlay = { [weak self] id in self?.playSession(id: id, bringForward: true) }
        hotkeys.onAction = { [weak self] action in self?.perform(action) }
        hotkeys.onRightCommand = { [weak self] in
            guard let self = self, self.settings.pauseOnMic else { return }
            self.player.pause()
        }
        mic.onMicStarted = { [weak self] in
            guard let self = self, self.settings.pauseOnMic else { return }
            self.player.pause()
        }
    }

    /// A prompt or finished reply in a Codex thread or ChatGPT chat, handled like Claude Code's hooks.
    private func codexUpdate(_ u: CodexWatcher.Update) {
        let id = "codex-" + u.meta.threadId
        let env = HookEnvelope(entrypoint: nil, hostSessionId: u.meta.isDesktop ? u.meta.threadId : nil,
                               termProgram: nil, tty: nil, host: u.meta.isChatGPT ? .chatgpt : .codex)
        switch u.event {
        case .prompt(let text, _):
            store.handle(HookPayload(sessionId: id, hookEventName: "UserPromptSubmit", cwd: u.meta.cwd,
                                     transcriptPath: u.path, prompt: text, sessionTitle: u.title), env)
        case .reply(let text, _):
            store.handle(HookPayload(sessionId: id, hookEventName: "Stop", cwd: u.meta.cwd,
                                     transcriptPath: u.path, sessionTitle: u.title, lastAssistantMessage: text), env)
        }
    }

    func start() {
        modelWatch = models.$state.receive(on: RunLoop.main).sink { [weak self] state in
            guard let self = self, state == .ready else { return }
            self.kokoroVoices = KokoroEngine.knownVoices
            self.player.resetVoiceFallback()
            self.player.kokoro.warmUp(voiceId: self.settings.voiceId)
        }
        notifier.setUp()
        codex.onUpdate = { [weak self] u in self?.codexUpdate(u) }
        codex.start()
        accessibilityGranted = SystemBridge.ensureAccessibility(prompt: true)
        hotkeys.start()
        mic.start()
        do {
            let s = try LocalServer(port: settings.port, token: settings.token)
            s.onRequest = { [weak self] req in self?.handle(req) ?? 500 }
            s.start()
            server = s
        } catch {
            serverError = "Couldn't listen on 127.0.0.1:\(settings.port): \(error.localizedDescription)"
        }
        // Drop sessions archived or deleted in Claude Code.
        store.reconcile()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.store.reconcile() }
        // Listening time for the hub's stats.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if self?.player.state == .playing { ListeningStats.shared.listened(seconds: 1) }
        }

        // Accessibility can be granted while the app runs; re-check now and then.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let granted = SystemBridge.ensureAccessibility(prompt: false)
            if granted != self.accessibilityGranted {
                self.accessibilityGranted = granted
                if granted { self.hotkeys.stop(); self.hotkeys.start() }
            }
        }
    }

    // MARK: sources

    private func handle(_ req: LocalServer.Request) -> Int {
        switch (req.method, req.path) {
        case ("POST", "/hook"):
            guard let payload = try? JSONDecoder().decode(HookPayload.self, from: req.body) else { return 400 }
            let env = HookEnvelope(entrypoint: req.headers["x-pb-entrypoint"],
                                   hostSessionId: req.headers["x-pb-host-session"],
                                   termProgram: req.headers["x-pb-term"],
                                   tty: req.headers["x-pb-tty"])
            store.handle(payload, env)
            return 200
        case ("POST", "/speak"):
            struct Speak: Decodable { let text: String; let title: String? }
            guard let s = try? JSONDecoder().decode(Speak.self, from: req.body) else { return 400 }
            readText(s.text, title: s.title ?? "Text", source: "Sent to PromptBack")
            return 200
        case ("POST", "/reply"):
            // {"session": "<session id>", "text": "..."}: sends text into the session as if typed there.
            struct Reply: Decodable { let session: String; let text: String }
            guard let r = try? JSONDecoder().decode(Reply.self, from: req.body),
                  let s = store.session(r.session) else { return 400 }
            sender.send(r.text, to: s) { outcome in NSLog("PromptBack reply to \(s.id): \(outcome)") }
            return 202
        case ("POST", "/open"):
            // {"page": "home" | "sessions" | "shortcuts" | "voice" | "settings"}
            struct Open: Decodable { let page: String }
            guard let o = try? JSONDecoder().decode(Open.self, from: req.body),
                  let page = HubPage(rawValue: o.page) else { return 400 }
            openHubPage?(page)
            return 200
        case ("POST", "/control"):
            // {"action": "playPause" | "stop" | "nextSection" | ...}, the ShortcutAction names.
            struct Control: Decodable { let action: String }
            guard let c = try? JSONDecoder().decode(Control.self, from: req.body),
                  let action = ShortcutAction(rawValue: c.action) else { return 400 }
            perform(action)
            return 200
        default:
            return 404
        }
    }

    private func watchedReplyArrived(_ s: TrackedSession) {
        guard let reply = s.lastReply else { return }
        let reading = Reading(sessionId: s.id, replyKey: s.replyKey, title: s.title, sourceLabel: s.host.label, markdown: reply)
        player.enqueue(reading)
        notifier.replyReady(s, ding: settings.playDing)
        showPanel?()
        requestSummary(s) // usually ready by the time you look
    }

    /// Starts the TL;DR for a session's newest reply. The prompt that asked for it comes
    /// from the reply history, once that's been read.
    func requestSummary(_ s: TrackedSession, retry: Bool = false) {
        guard let key = s.replyKey, let reply = s.lastReply else { return }
        let prompt = store.history[s.id]?.last(where: { $0.key == key })?.prompt ?? ""
        let assistant = s.host.assistantName
        if retry { SummaryStore.shared.retry(key: key, title: s.title, prompt: prompt, reply: reply, assistant: assistant) }
        else { SummaryStore.shared.request(key: key, title: s.title, prompt: prompt, reply: reply, assistant: assistant) }
    }

    // MARK: actions

    func perform(_ action: ShortcutAction) {
        switch action {
        case .playPause: hotkeyTap()
        case .stop: player.stop()
        case .readSelection: readSelection()
        case .nextSection: player.nextSection()
        case .previousSection: player.previousSection()
        case .nextSentence: player.skip(1)
        case .previousSentence: player.skip(-1)
        case .togglePanel: togglePanel?()
        case .toggleFold: toggleFold?()
        case .fixWord: showPronunciationFix?()
        case .reply: showReply?(nil)
        case .openSettings: openSettings?()
        }
    }

    /// Reads whatever is highlighted in the front app, whatever is playing.
    func readSelection() {
        if let sel = SystemBridge.selectedTextViaAX() { return readText(sel, title: "Selection", source: appName()) }
        SystemBridge.selectedTextViaClipboard { [weak self] text in
            guard let self = self, let t = text else { return }
            self.readText(t, title: "Selection", source: self.appName())
        }
    }

    func playSession(id: String, bringForward: Bool) {
        guard let s = store.session(id), let reply = s.lastReply else { return }
        let reading = Reading(sessionId: s.id, replyKey: s.replyKey, title: s.title, sourceLabel: s.host.label, markdown: reply)
        let start = s.heard ? 0 : (s.resumeSentence ?? 0)
        player.play(reading, from: start)
        notifier.clear(s.id)
        if bringForward && settings.openSessionOnPlay { SystemBridge.open(s) }
    }

    /// Plays one of a session's replies. The newest goes through `playSession`, which
    /// resumes where you stopped; earlier ones start from the top.
    func playReply(sessionId: String, _ item: ReplyItem) {
        guard let s = store.session(sessionId) else { return }
        if item.key == s.replyKey { return playSession(id: sessionId, bringForward: false) }
        player.play(Reading(sessionId: s.id, replyKey: item.key, title: s.title, sourceLabel: s.host.label, markdown: item.text))
    }

    func readText(_ text: String, title: String, source: String) {
        player.play(Reading(sessionId: nil, replyKey: nil, title: title, sourceLabel: source, markdown: text))
    }

    /// Play button and right Option tap. When idle it picks, in order: text you've
    /// highlighted, the session in the app you're looking at, then the queue.
    func hotkeyTap() {
        // A session you clicked while something else was in the reader plays first.
        if let sel = selectedSessionId, sel != player.current?.sessionId, store.session(sel)?.lastReply != nil {
            return playSession(id: sel, bringForward: false)
        }
        switch player.state {
        case .playing: player.pause()
        case .paused: player.resume()
        case .idle: smartPlay()
        }
    }

    func smartPlay() {
        let frontId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if frontId == Bundle.main.bundleIdentifier { return playFromQueueOrRecent() }

        if let sel = SystemBridge.selectedTextViaAX() {
            return readText(sel, title: "Selection", source: appName())
        }
        if let s = sessionInFrontApp(bundleId: frontId) {
            return playSession(id: s.id, bringForward: false)
        }
        SystemBridge.selectedTextViaClipboard { [weak self] text in
            guard let self = self else { return }
            if let t = text { self.readText(t, title: "Selection", source: self.appName()) }
            else { self.playFromQueueOrRecent() }
        }
    }

    func playFromQueueOrRecent() {
        if let r = player.playNextInQueue() {
            if let sid = r.sessionId, let s = store.session(sid), settings.openSessionOnPlay { SystemBridge.open(s) }
            return
        }
        if let s = store.sessions.first(where: { !$0.heard && $0.lastReply != nil }) ?? store.sessions.first(where: { $0.lastReply != nil }) {
            playSession(id: s.id, bringForward: false)
        }
    }

    /// Best guess at which session the front window shows: a window title that contains the
    /// session's title or folder name wins, else the most recent session in that app.
    private func sessionInFrontApp(bundleId: String) -> TrackedSession? {
        let candidates = store.sessions.filter { $0.lastReply != nil && $0.host.bundleIds.contains(bundleId) }
        guard !candidates.isEmpty else { return nil }
        if let title = SystemBridge.frontWindowTitle()?.lowercased(), !title.isEmpty {
            if let hit = candidates.first(where: { title.contains($0.title.lowercased()) }) { return hit }
            if let hit = candidates.first(where: { c in
                guard let folder = (c.cwd as NSString?)?.lastPathComponent.lowercased(), folder.count > 2 else { return false }
                return title.contains(folder)
            }) { return hit }
        }
        return candidates.first
    }

    private func appName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Selection"
    }
}
