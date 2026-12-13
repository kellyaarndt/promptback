import SwiftUI
import AVFoundation
import PromptBackCore

struct PanelView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: Settings
    @ObservedObject var models: KokoroModelStore = .shared
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            reader
            controls
            modelBanner
            Divider()
            sessionList
            if showSettings { Divider(); settingsView }
            warnings
        }
        .frame(width: 420)
        .frame(minHeight: 480)
    }

    // MARK: header and reader

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "PromptBack").font(.headline).lineLimit(1)
                Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless).help("Settings")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var subtitle: String {
        guard let r = player.current else { return "Tap right Option to play. Mark sessions with the bell." }
        var pos = r.sentences.isEmpty ? "" : "  ·  sentence \(player.sentenceIndex + 1) of \(r.sentences.count)"
        if let sec = player.sectionPosition { pos = "  ·  section \(sec.index) of \(sec.count)" + pos }
        let q = player.queue.isEmpty ? "" : "  ·  \(player.queue.count) queued"
        return r.sourceLabel + pos + q
    }

    @ViewBuilder private var reader: some View {
        if let r = player.current {
            ReaderTextView(text: r.text, sentences: r.sentences, sentenceIndex: player.sentenceIndex,
                           wordRange: player.wordRange, onJump: { player.jump(to: $0) })
                .frame(minHeight: 160, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "waveform").font(.system(size: 28)).foregroundColor(.secondary)
                Text("Nothing playing").foregroundColor(.secondary)
                Text("Finished replies from sessions you mark show up below.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { player.previousSection() } label: { Image(systemName: "backward.end.fill") }.help("Start of section, or previous section")
            Button { player.skip(-1) } label: { Image(systemName: "backward.fill") }.help("Previous sentence")
            Button { controller.hotkeyTap() } label: {
                Image(systemName: player.state == .playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 30))
            }.help("Play or pause (right Option)")
            Button { player.skip(1) } label: { Image(systemName: "forward.fill") }.help("Next sentence")
            Button { player.nextSection() } label: { Image(systemName: "forward.end.fill") }.help("Next section")
            Button { player.stop() } label: { Image(systemName: "stop.fill") }.help("Stop (double-tap right Option)")
            Spacer()
            Text(String(format: "%.1fx", settings.speed)).font(.system(.body, design: .monospaced)).frame(width: 40)
            Slider(value: $settings.speed, in: 1.0...2.0, step: 0.1) { editing in
                if !editing { player.settingsChanged() }
            }.frame(width: 90)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: sessions

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Sessions").font(.subheadline.bold())
                Spacer()
                Text("Bell = ding when done. Or add #listen to a prompt.").font(.caption2).foregroundColor(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)

            if store.sessions.isEmpty {
                Text("No sessions yet. Install the Claude Code hook from Settings, then send a prompt.")
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.sessions.filter { $0.status != .ended || $0.lastReply != nil }) { s in
                            SessionRow(session: s, isCurrent: player.current?.sessionId == s.id,
                                       isQueued: player.queue.contains { $0.sessionId == s.id },
                                       onPlay: { controller.playSession(id: s.id, bringForward: true) },
                                       onOpen: { SystemBridge.open(s) },
                                       onWatch: { store.setWatched(s.id, !s.watched) },
                                       onRemove: {
                                           if player.current?.sessionId == s.id { player.stop() }
                                           store.remove(s.id)
                                           player.removeFromQueue(sessionId: s.id)
                                           controller.notifier.clear(s.id)
                                       })
                        }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
    }

    // MARK: settings

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.kokoroVoices.isEmpty {
                Text("Pick a voice after the natural voices finish downloading.")
                    .font(.caption2).foregroundColor(.secondary)
            } else {
                HStack {
                    Picker("Voice", selection: $settings.voiceId) {
                        ForEach(controller.kokoroVoices.sorted(by: kokoroOrder), id: \.self) { v in
                            Text(KokoroEngine.displayName(v)).tag(KokoroEngine.voicePrefix + v)
                        }
                    }
                    .onChange(of: settings.voiceId) { _, id in
                        player.resetVoiceFallback()
                        player.kokoro.warmUp(voiceId: id)
                        player.settingsChanged()
                    }
                    Button("Sample") { player.sampleVoice() }
                }
            }
            Toggle("Ding for every new session (not only marked ones)", isOn: $settings.watchAllNew)
            Toggle("Bring the session forward when I press Play", isOn: $settings.openSessionOnPlay)
            Toggle("Pause when the mic turns on or right Command is pressed", isOn: $settings.pauseOnMic)
            Toggle("Play a ding", isOn: $settings.playDing)
            HStack {
                Button("Quit PromptBack") { NSApp.terminate(nil) }
            }
        }
        .font(.callout)
        .padding(14)
    }

    /// British voices first, then American; women before men within each.
    private func kokoroOrder(_ a: String, _ b: String) -> Bool {
        func rank(_ v: String) -> Int { ["bf", "bm", "af", "am"].firstIndex(of: String(v.prefix(2))) ?? 9 }
        return rank(a) != rank(b) ? rank(a) < rank(b) : a < b
    }

    /// One-time download of the natural voices, shown until they're ready.
    @ViewBuilder private var modelBanner: some View {
        switch models.state {
        case .ready:
            EmptyView()
        case .missing:
            HStack {
                Text("Natural voices need a one-time \(KokoroModelStore.downloadSizeText) download. Until then a basic Mac voice reads.")
                    .font(.caption)
                Spacer()
                Button("Download") { models.download() }
            }
            .padding(10).background(Color.accentColor.opacity(0.1))
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloading natural voices (\(KokoroModelStore.downloadSizeText))...").font(.caption)
                ProgressView(value: fraction)
            }
            .padding(10).background(Color.accentColor.opacity(0.1))
        case .failed(let message):
            HStack {
                Text("Download failed: \(message)").font(.caption).foregroundColor(.red)
                Spacer()
                Button("Retry") { models.download() }
            }
            .padding(10)
        }
    }

    @ViewBuilder private var warnings: some View {
        if let notice = player.voiceNotice {
            Text(notice).font(.caption).foregroundColor(.orange).padding(8)
        }
        if let err = controller.serverError {
            Text(err).font(.caption).foregroundColor(.red).padding(8)
        }
        if !controller.accessibilityGranted {
            HStack {
                Text("Hotkey and highlight-to-read need Accessibility permission.").font(.caption)
                Button("Open settings") { SystemBridge.openAccessibilitySettings() }.font(.caption)
            }
            .padding(8)
        }
    }
}

struct SessionRow: View {
    let session: TrackedSession
    let isCurrent: Bool
    let isQueued: Bool
    let onPlay: () -> Void
    let onOpen: () -> Void
    let onWatch: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(statusColor).frame(width: 8, height: 8).help(statusHelp)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).lineLimit(1).fontWeight(session.heard || session.lastReply == nil ? .regular : .semibold)
                Text(detail).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: onWatch) { Image(systemName: session.watched ? "bell.fill" : "bell") }
                .help(session.watched ? "Marked: dings when done" : "Mark to ding when done")
            Button(action: onOpen) { Image(systemName: "arrow.up.forward.app") }.help("Open in \(session.host.label)")
            Button(action: onPlay) { Image(systemName: "play.fill") }.disabled(session.lastReply == nil).help("Play and open")
            Button(action: onRemove) { Image(systemName: "archivebox") }.help("Archive: remove from this list")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(isCurrent ? Color.accentColor.opacity(0.12) : Color.clear)
        .contextMenu { Button("Archive", action: onRemove) }
    }

    private var detail: String {
        var parts = [session.host.label]
        if isQueued { parts.append("queued") }
        if session.lastReply != nil && !session.heard { parts.append("unheard") }
        return parts.joined(separator: " · ")
    }

    private var statusColor: Color {
        switch session.status {
        case .running: return .orange
        case .done: return session.heard ? .gray : .green
        case .needsInput: return .yellow
        case .idle, .ended: return .gray.opacity(0.5)
        }
    }

    private var statusHelp: String {
        switch session.status {
        case .running: return "Working"
        case .done: return "Finished"
        case .needsInput: return "Waiting for you"
        case .idle: return "Idle"
        case .ended: return "Ended"
        }
    }
}
