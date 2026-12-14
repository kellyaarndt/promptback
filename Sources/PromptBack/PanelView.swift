import SwiftUI
import PromptBackCore

private typealias Design = PromptBackDesign

struct PanelView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: Settings
    @ObservedObject var models: KokoroModelStore = .shared
    @ObservedObject var shortcuts: ShortcutStore = .shared
    @State private var showVolume = false
    @ObservedObject private var summaries = SummaryStore.shared

    private var volumeSymbol: String {
        settings.volume == 0 ? "speaker.slash.fill" : settings.volume < 0.5 ? "speaker.wave.1.fill"
            : settings.volume <= 1 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        if settings.playerCollapsed { bar } else { full }
    }

    private var bar: some View {
        PlayerBar(controller: controller, player: player, store: store) { controller.setPlayerCollapsed?(false) }
    }

    /// Height of the transcript, set by dragging the handle below the controls. The
    /// sessions list gets the rest, so a taller window means a longer sessions list.
    @AppStorage("playerReaderHeight") private var readerHeight: Double = 200
    @State private var dragStartHeight: Double?

    private var full: some View {
        GeometryReader { geo in
            // Room the transcript can take while the sessions list keeps at least two rows:
            // the window minus the header, controls, handle, list header, two rows and spacing.
            let maxReader = max(Double(geo.size.height) - 360, 145)
            VStack(spacing: Design.Space.medium) {
                header
                reader
                    .frame(height: CGFloat(min(max(readerHeight, 145), maxReader)))
                controls
                splitHandle(maxReader: maxReader)
                sessionsAndNotices
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, Design.Space.large)
        .padding(.top, Design.Space.xxLarge)
        .padding(.bottom, Design.Space.large)
        .frame(minWidth: Design.panelWidth, minHeight: Design.panelMinHeight)
        .background(Design.canvas)
        .foregroundStyle(Design.text)
        .tint(Design.action)
        .font(Design.body)
    }

    /// Drag up for a longer sessions list, down for a longer transcript. Double-click
    /// goes back to the default split.
    private func splitHandle(maxReader: Double) -> some View {
        Capsule()
            .fill(Design.border)
            .frame(width: 44, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: 12)
            .contentShape(Rectangle())
            .onHover { inside in inside ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .gesture(
                // Measured against the screen: the handle moves as the transcript resizes, and
                // measuring against the handle itself made it shake.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let start = dragStartHeight ?? min(max(readerHeight, 145), maxReader)
                        dragStartHeight = start
                        readerHeight = min(max(start + Double(g.translation.height), 145), maxReader)
                    }
                    .onEnded { _ in dragStartHeight = nil }
            )
            .onTapGesture(count: 2) { readerHeight = 200 }
            .padding(.vertical, -Design.Space.xSmall)
            .help("Drag to make the sessions list or the transcript longer")
            .accessibilityLabel("Resize sessions list")
    }

    private var header: some View {
        HStack(spacing: Design.Space.small) {
            PromptBackBrandMark()
            Text("PromptBack").font(Design.display)
            Spacer()
            QueueMenu(player: player)
            PromptBackIconButton(symbol: "gearshape", title: "Settings", kind: .secondary, size: 32) {
                controller.openSettings?()
            }
            PromptBackIconButton(symbol: "chevron.up", title: "Collapse to a bar", kind: .secondary, size: 32) {
                controller.setPlayerCollapsed?(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture()) // the header moves the window
    }

    @ViewBuilder private var reader: some View {
        if let reply = player.current {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Design.Space.xSmall) {
                    HStack(spacing: Design.Space.small) {
                        Image(systemName: playback.symbol)
                            .foregroundStyle(Design.muted)
                            .accessibilityHidden(true)
                        Text(playback.label).font(Design.detail.weight(.semibold)).foregroundStyle(Design.muted)
                        Spacer(minLength: Design.Space.xSmall)
                        if !reply.sentences.isEmpty {
                            Text("Sentence \(player.sentenceIndex + 1) of \(reply.sentences.count)")
                                .font(Design.detail.monospacedDigit())
                                .foregroundStyle(Design.muted)
                        }
                    }
                    SessionPicker(controller: controller, player: player, store: store, font: Design.section, lineLimit: 2)
                    Text(readerContext(reply)).font(Design.detail).foregroundStyle(Design.muted)
                }
                .padding(Design.Space.medium)
                Rectangle().fill(Design.border).frame(height: 1)
                ReaderTextView(text: reply.text, sentences: reply.sentences, sentenceIndex: player.sentenceIndex,
                               wordRange: player.wordRange, onJump: { player.jump(to: $0) })
                    .accessibilityLabel("Reply text")
            }
            .frame(minHeight: 145, maxHeight: .infinity)
            .background(Design.surface, in: RoundedRectangle(cornerRadius: Design.Radius.card))
            .clipShape(RoundedRectangle(cornerRadius: Design.Radius.card))
            .modifier(PromptBackCard(fill: Design.surface))
        } else {
            VStack(spacing: Design.Space.small) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 42, height: 42)
                    .background(Design.inset, in: RoundedRectangle(cornerRadius: Design.Radius.control))
                    .accessibilityHidden(true)
                Text("Nothing playing").font(.system(size: 21, weight: .semibold, design: .serif))
                Text(emptyReaderHint)
                    .font(Design.body)
                    .foregroundStyle(Design.muted)
                    .multilineTextAlignment(.center)
                SessionPicker(controller: controller, player: player, store: store)
            }
            .padding(Design.Space.large)
            .frame(maxWidth: .infinity, minHeight: 145, maxHeight: .infinity)
            .modifier(PromptBackCard(fill: Design.surface))
        }
    }

    private var playback: (label: String, symbol: String) {
        switch player.state {
        case .playing: return ("Playing", "waveform")
        case .paused: return ("Paused", "pause.fill")
        case .idle: return ("Last reply", "text.alignleft")
        }
    }

    private var emptyReaderHint: String {
        if let shortcut = shortcuts.shortcuts(for: .playPause).first {
            let label = shortcut.chips.joined(separator: " + ")
            let action = shortcut.kind == .doubleTap ? "Double-tap" : "Press"
            return "\(action) \(label) or choose a session below."
        }
        return "Use Play below to listen to a reply or highlighted text."
    }

    private func readerContext(_ reply: Reading) -> String { player.context(for: reply) }

    private var controls: some View {
        HStack(spacing: Design.Space.xSmall) {
            PromptBackIconButton(symbol: "backward.end.fill", title: "Start of section or previous reply") {
                player.previousSection()
            }.disabled(player.current == nil)
            PromptBackIconButton(symbol: "backward.fill", title: "Previous sentence") {
                player.skip(-1)
            }.disabled(player.current == nil || player.sentenceIndex == 0)
            PromptBackIconButton(symbol: player.state == .playing ? "pause.fill" : "play.fill",
                                 title: player.state == .playing ? "Pause" : "Play",
                                 kind: .primary, size: 38) {
                controller.hotkeyTap()
            }
            PromptBackIconButton(symbol: "forward.fill", title: "Next sentence") {
                player.skip(1)
            }.disabled(player.sentenceIndex + 1 >= (player.current?.sentences.count ?? 0))
            PromptBackIconButton(symbol: "forward.end.fill", title: "Next section or reply") {
                player.nextSection()
            }.disabled(player.current == nil)
            PromptBackIconButton(symbol: "stop.fill", title: "Stop") {
                player.stop()
            }.disabled(player.state == .idle)
            Spacer(minLength: Design.Space.small)
            PronunciationFixButton(player: player, openList: { controller.openHubPage?(.voice) })
            PromptBackIconButton(symbol: volumeSymbol, title: "Volume \(Int((settings.volume * 100).rounded()))%") {
                showVolume.toggle()
            }
            .popover(isPresented: $showVolume, arrowEdge: .bottom) {
                VolumeSlider(settings: settings, player: player)
                    .frame(width: 260)
                    .padding(Design.Space.medium)
            }
            Slider(value: $settings.speed, in: 1.0...2.0, step: 0.1) { editing in
                if !editing { player.settingsChanged() }
            }
            .accessibilityLabel("Playback speed")
            .frame(width: 76)
            Text(settings.speed.formatted(.number.precision(.fractionLength(1))) + "×")
                .font(Design.detail.monospacedDigit().weight(.semibold))
                .frame(minWidth: 32, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(Design.Space.small)
        .modifier(PromptBackCard(fill: Design.surface))
    }

    private var visibleSessions: [TrackedSession] {
        store.sessions.filter { $0.status != .ended || $0.lastReply != nil }
    }

    private var sessionsAndNotices: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            HStack {
                Text("Sessions").font(Design.section)
                Spacer()
                if !visibleSessions.isEmpty {
                    Text("Bell or #listen to mark a session").font(Design.detail).foregroundStyle(Design.muted)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.small) {
                    if visibleSessions.isEmpty {
                        Text("No sessions yet. Install the Claude Code hook, then send a prompt.")
                            .font(Design.body)
                            .foregroundStyle(Design.muted)
                            .padding(Design.Space.medium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(PromptBackCard(fill: Design.surface))
                    } else {
                        LazyVStack(spacing: Design.Space.xSmall) {
                            ForEach(visibleSessions) { session in
                                sessionRow(session)
                            }
                        }
                    }
                    modelBanner
                    warnings
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func sessionRow(_ session: TrackedSession) -> some View {
        SessionRow(session: session, isCurrent: player.current?.sessionId == session.id,
                   isSelected: controller.selectedSessionId == session.id,
                   onSelect: { controller.selectedSessionId = session.id },
                   summary: summaries.state(for: session.replyKey),
                   onSummary: { controller.requestSummary(session, retry: $0) },
                   chapters: store.history[session.id] ?? [],
                   playingKey: player.current?.sessionId == session.id ? player.current?.replyKey : nil,
                   onPlayChapter: { controller.playReply(sessionId: session.id, $0) },
                   isQueued: player.queue.contains { $0.sessionId == session.id },
                   onPlay: { controller.playSession(id: session.id, bringForward: true) },
                   onOpen: { SystemBridge.open(session) },
                   onWatch: { store.setWatched(session.id, !session.watched) },
                   onRemove: {
                       if player.current?.sessionId == session.id { player.stop() }
                       store.remove(session.id)
                       player.removeFromQueue(sessionId: session.id)
                       controller.notifier.clear(session.id)
                   })
    }

    @ViewBuilder private var modelBanner: some View {
        switch models.state {
        case .ready:
            EmptyView()
        case .missing:
            PromptBackNotice(symbol: "arrow.down.circle", title: "Natural voices",
                             detail: "Download \(KokoroModelStore.downloadSizeText) once. Until then, PromptBack uses a Mac voice.") {
                Button("Download") { models.download() }.controlSize(.small)
            }
        case .downloading(let fraction):
            PromptBackNotice(symbol: "arrow.down.circle", title: "Downloading natural voices",
                             detail: KokoroModelStore.downloadSizeText) {
                ProgressView(value: fraction)
                    .accessibilityLabel("Natural voice download progress")
            }
        case .failed(let message):
            PromptBackNotice(symbol: "exclamationmark.circle", title: "Voice download failed",
                             detail: message, tone: Design.danger) {
                Button("Retry") { models.download() }.controlSize(.small)
            }
        }
    }

    @ViewBuilder private var warnings: some View {
        if let notice = player.voiceNotice {
            PromptBackNotice(symbol: "speaker.wave.2", title: "Using a Mac voice", detail: notice, tone: Design.attention) {
                EmptyView()
            }
        }
        if let error = controller.serverError {
            PromptBackNotice(symbol: "exclamationmark.circle", title: "Session connection unavailable",
                             detail: error, tone: Design.danger) { EmptyView() }
        }
        if !controller.accessibilityGranted {
            PromptBackNotice(symbol: "keyboard", title: "Accessibility permission",
                             detail: "Allow access to use modifier shortcuts and read highlighted text.", tone: Design.attention) {
                Button("Open accessibility settings") { SystemBridge.openAccessibilitySettings() }.controlSize(.small)
            }
        }
    }
}

struct SessionRow: View {
    let session: TrackedSession
    let isCurrent: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let summary: SummaryStore.State?
    let onSummary: (_ retry: Bool) -> Void
    let chapters: [ReplyItem]
    let playingKey: String?
    let onPlayChapter: (ReplyItem) -> Void
    let isQueued: Bool
    let onPlay: () -> Void
    let onOpen: () -> Void
    let onWatch: () -> Void
    let onRemove: () -> Void

    @State private var showSummary = false
    @State private var showPrompts = false

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            row
            if showSummary || showPrompts {
                SessionDetails(showSummary: showSummary, showPrompts: showPrompts, summary: summary, chapters: chapters, playingKey: playingKey,
                               onRetrySummary: { onSummary(true) }, onPlay: onPlayChapter, maxChapterHeight: 160)
                    .padding(.leading, 24)
            }
        }
        .padding(Design.Space.small)
        .modifier(PromptBackCard(fill: isSelected || isCurrent ? Design.inset : Design.surface))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Design.Radius.card).strokeBorder(Design.action, lineWidth: 2)
                    .allowsHitTesting(false)
            } else if isNew {
                RoundedRectangle(cornerRadius: Design.Radius.card).strokeBorder(Design.newReply.opacity(0.55), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Design.Radius.card))
        // Selects and opens the TL;DR and chapters; Play or the hotkey starts it.
        .onTapGesture {
            let opening = !(showSummary && showPrompts)
            onSelect()
            showSummary = opening
            showPrompts = opening
            if opening { onSummary(false) }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { Button("Archive", action: onRemove) }
    }

    private var row: some View {
        HStack(spacing: Design.Space.xSmall) {
            ZStack {
                if isNew { NewReplyDot(size: 10) } else {
                    Image(systemName: status.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.color)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Design.Space.xSmall) {
                    Text(session.title)
                        .lineLimit(1)
                        .font(Design.body.weight(isNew ? .bold : .regular))
                    if isNew { NewReplyPill() }
                }
                HStack(spacing: Design.Space.xSmall) {
                    if session.lastReply != nil {
                        DetailToggle(title: "Summary", symbol: "text.badge.star", expanded: $showSummary) { onSummary(false) }
                        DetailToggle(title: "Prompts", symbol: "list.number", expanded: $showPrompts)
                    }
                    Text(detail)
                        .font(Design.detail)
                        .foregroundStyle(Design.muted)
                        .lineLimit(1)
                        .help(detail)
                }
            }
            Spacer(minLength: Design.Space.xSmall)
            PromptBackIconButton(symbol: session.watched ? "bell.fill" : "bell",
                                 title: session.watched ? "Unmark session" : "Mark session to ding",
                                 kind: session.watched ? .secondary : .quiet, size: 27, action: onWatch)
            PromptBackIconButton(symbol: "arrow.up.forward.app", title: "Open in \(session.host.label)", size: 27, action: onOpen)
            PromptBackIconButton(symbol: "play.fill", title: "Play session", size: 27, action: onPlay)
                .disabled(session.lastReply == nil)
            PromptBackIconButton(symbol: "archivebox", title: "Archive session", size: 27, action: onRemove)
        }
    }

    private var isNew: Bool { !session.heard && session.lastReply != nil }

    private var detail: String {
        var parts = [session.host.label, status.label]
        if isCurrent { parts.append("In reader") }
        if isQueued { parts.append("Queued") }
        return parts.joined(separator: " · ")
    }

    private var status: (label: String, symbol: String, color: Color) {
        switch session.status {
        case .running: return ("Working", "ellipsis.circle", Design.attention)
        case .done: return ("Finished", "checkmark.circle", session.heard ? Design.muted : Design.success)
        case .needsInput: return ("Needs input", "exclamationmark.circle", Design.attention)
        case .idle: return ("Idle", "circle", Design.muted)
        case .ended: return ("Ended", "minus.circle", Design.muted)
        }
    }
}

/// A window folded into one line: what's playing, back, play or pause, forward, and a
/// chevron to open it back up. The player and the hub both fold into this.
struct PlayerBar: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    let onExpand: () -> Void

    var body: some View {
        HStack(spacing: Design.Space.small) {
            PromptBackBrandMark()
            VStack(alignment: .leading, spacing: 1) {
                SessionPicker(controller: controller, player: player, store: store)
                Text(player.current.map { "\(stateLabel)  ·  \(player.context(for: $0))" } ?? "PromptBack")
                    .font(Design.detail).foregroundStyle(Design.muted).lineLimit(1)
            }
            Spacer(minLength: Design.Space.xSmall)
            QueueMenu(player: player, compact: true)
            PronunciationFixButton(player: player, openList: { controller.openHubPage?(.voice) })
            PromptBackIconButton(symbol: "backward.end.fill", title: "Start of section or previous reply") {
                player.previousSection()
            }.disabled(player.current == nil)
            PromptBackIconButton(symbol: player.state == .playing ? "pause.fill" : "play.fill",
                                 title: player.state == .playing ? "Pause" : "Play", kind: .primary, size: 34) {
                controller.hotkeyTap()
            }
            PromptBackIconButton(symbol: "forward.end.fill", title: "Next section or reply") {
                player.nextSection()
            }.disabled(player.current == nil)
            PromptBackIconButton(symbol: "chevron.down", title: "Expand", kind: .secondary, size: 30, action: onExpand)
        }
        .padding(.horizontal, Design.Space.medium)
        .frame(minWidth: Design.panelWidth, maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.canvas)
        .ignoresSafeArea()
        .foregroundStyle(Design.text)
        .tint(Design.action)
        .font(Design.body)
    }

    /// "2:14 PM" today, "Yesterday 2:14 PM", then "Dec 12, 2:14 PM".
    static func replyTime(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return time }
        if cal.isDateInYesterday(date) { return "Yesterday \(time)" }
        return date.formatted(.dateTime.month(.abbreviated).day()) + ", " + time
    }

    private var stateLabel: String {
        switch player.state {
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .idle: return "Last reply"
        }
    }
}

/// "N queued": replies waiting to play after the current one. A menu to play one now,
/// remove it, or clear the queue. Hidden when nothing is queued. `compact` shows just
/// the count, for the bar.
struct QueueMenu: View {
    @ObservedObject var player: Player
    var compact = false

    var body: some View {
        if !player.queue.isEmpty {
            Menu {
                Section("Up next") {
                    ForEach(Array(player.queue.enumerated()), id: \.element.id) { i, r in
                        Menu("\(i + 1). \(r.title)") {
                            Button("Play now") { player.playQueued(r.id) }
                            Button("Remove from queue") { player.removeQueued(r.id) }
                        } primaryAction: {
                            player.playQueued(r.id)
                        }
                    }
                }
                Divider()
                Button("Clear queue") { player.clearQueue() }
            } label: {
                if compact {
                    HStack(spacing: 3) {
                        Image(systemName: "list.bullet").font(.system(size: 10, weight: .semibold))
                        Text("\(player.queue.count)").font(Design.detail.monospacedDigit().weight(.bold))
                    }
                    .foregroundStyle(Design.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Design.inset, in: Capsule())
                } else {
                    Label("\(player.queue.count) queued", systemImage: "list.bullet")
                        .font(Design.detail.weight(.semibold))
                        .foregroundStyle(Design.muted)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(compact ? .hidden : .visible)
            .fixedSize()
            .help("\(player.queue.count) queued: replies waiting to play next")
            .accessibilityLabel("\(player.queue.count) queued")
        }
    }
}

/// A session's title that doubles as a picker: each session opens its replies, newest
/// first, with times and the prompts that asked for them. Used on the bars and in the
/// open player's reader.
struct SessionPicker: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    var font: Font = Design.body.weight(.semibold)
    var lineLimit = 1

    var body: some View {
        let sessions = store.sessions.filter { $0.lastReply != nil }
        return Menu {
            if sessions.isEmpty { Text("No replies yet") }
            ForEach(sessions) { s in
                Menu {
                    replyItems(s)
                } label: {
                    if s.id == player.current?.sessionId {
                        Label(s.title, systemImage: "checkmark")
                    } else if !s.heard {
                        Label(s.title + "  (new reply)", systemImage: "circle.fill")
                    } else {
                        Text(s.title)
                    }
                } primaryAction: {
                    controller.playSession(id: s.id, bringForward: false)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(player.current?.title ?? "Choose a session").font(font).lineLimit(lineLimit).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Design.muted)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Choose a session to play")
    }

    /// A session's replies, newest first. Before the background read finishes, only the
    /// newest (always known) is listed.
    @ViewBuilder private func replyItems(_ s: TrackedSession) -> some View {
        let items = store.history[s.id] ?? []
        let newestFirst = Array(items.reversed().prefix(20))
        if newestFirst.isEmpty {
            Button("Latest reply") { controller.playSession(id: s.id, bringForward: false) }
        }
        ForEach(Array(newestFirst.enumerated()), id: \.element.id) { i, item in
            let playing = player.current?.sessionId == s.id && player.current?.replyKey == item.key
            let when = item.date.map(PlayerBar.replyTime) ?? (i == 0 ? "Latest" : "Reply \(items.count - i)")
            let name = "\(when)  ·  \(item.preview)"
            Button {
                controller.playReply(sessionId: s.id, item)
            } label: {
                // A second Text becomes the menu item's subtitle: the prompt that asked for it.
                if playing { Image(systemName: "checkmark") }
                Text(name)
                if !item.prompt.isEmpty { Text("You: \(item.prompt)") }
            }
            if i == 0 && newestFirst.count > 1 { Divider() }
        }
        if items.count > 20 {
            Text("Older replies: press back at the start of a reply")
        }
    }

}

/// "Fix a word": type "ElevenLabs as 11 Labs" while listening. It's added to the
/// pronunciation list and the current sentence replays with it.
struct PronunciationFixButton: View {
    let player: Player
    let openList: () -> Void
    @State private var open = false
    @State private var text = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    var body: some View {
        PromptBackIconButton(symbol: "character.bubble", title: "Fix how a word sounds") {
            // The player never takes focus on its own; typing here needs it.
            if !open { NSApp.activate(ignoringOtherApps: true) }
            open.toggle()
        }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: Design.Space.small) {
                    Text("Fix how a word sounds").font(Design.body.weight(.semibold))
                    TextField("ElevenLabs as 11 Labs", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(save)
                    Text(message ?? "Type the word, then how to say it: \"KelOS as Kell oh ess\". Press Return to hear it.")
                        .font(Design.detail)
                        .foregroundStyle(Design.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("All words…") { open = false; openList() }
                        .buttonStyle(.link)
                        .font(Design.detail)
                }
                .padding(Design.Space.medium)
                .frame(width: 300)
                .onAppear { focused = true; message = nil }
            }
    }

    private func save() {
        guard let fix = PronunciationCommand.parse(text) else {
            message = "Write it as \"word as how to say it\", for example \"ElevenLabs as 11 Labs\"."
            return
        }
        PronunciationStore.shared.set(fix.word, sayAs: fix.sayAs)
        message = "Saved: \(fix.word) is now said as \"\(fix.sayAs)\". Replaying."
        text = ""
        player.pronunciationChanged(word: fix.word)
    }
}
