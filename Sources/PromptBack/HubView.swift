import AppKit
import SwiftUI
import PromptBackCore

private typealias Design = PromptBackDesign

/// Pages of the PromptBack hub window.
enum HubPage: String, CaseIterable, Identifiable {
    case home, sessions, shortcuts, voice, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .sessions: return "Sessions"
        case .shortcuts: return "Shortcuts"
        case .voice: return "Voice"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .sessions: return "text.bubble"
        case .shortcuts: return "command"
        case .voice: return "waveform"
        case .settings: return "gearshape"
        }
    }
}

final class HubNavigation: ObservableObject {
    @Published var page: HubPage = .home
}

/// The main window, laid out like Wispr Flow's hub: a sidebar, then the page on a large card.
struct HubView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: Settings
    @ObservedObject var nav: HubNavigation

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Design.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(Design.border).allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    // There's one bar: the player's. Folding the hub closes it and leaves that bar.
                    PromptBackIconButton(symbol: "chevron.up", title: "Fold into the player bar", kind: .secondary, size: 32) {
                        controller.foldHub?()
                    }
                    .padding(Design.Space.medium)
                }
                .padding([.top, .bottom, .trailing], Design.Space.medium)
        }
        .frame(minWidth: 940, minHeight: 620)
        .background(Design.canvas)
        .foregroundStyle(Design.text)
        .tint(Design.action)
        .font(Design.body)
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: Design.Space.xSmall) {
            HStack(spacing: Design.Space.small) {
                PromptBackBrandMark()
                Text("PromptBack").font(.system(size: 21, weight: .semibold))
            }
            .padding(.leading, Design.Space.small)
            .padding(.top, 44) // clear of the window buttons
            .padding(.bottom, Design.Space.large)

            ForEach([HubPage.home, .sessions, .shortcuts, .voice]) { navItem($0) }
            Spacer()
            Divider().padding(.vertical, Design.Space.small)
            navItem(.settings)
            sidebarButton("Help", symbol: "questionmark.circle") {
                if let url = URL(string: "https://github.com/kellyaarndt/promptback#readme") { NSWorkspace.shared.open(url) }
            }
        }
        .padding(.horizontal, Design.Space.medium)
        .padding(.bottom, Design.Space.large)
        .frame(width: 232)
    }

    private func navItem(_ p: HubPage) -> some View {
        sidebarButton(p.title, symbol: p.symbol, selected: nav.page == p,
                      badge: p == .sessions ? unheardCount : 0) { nav.page = p }
    }

    private var unheardCount: Int { store.sessions.filter { !$0.heard && $0.lastReply != nil }.count }

    private func sidebarButton(_ title: String, symbol: String, selected: Bool = false, badge: Int = 0,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Design.Space.medium) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 22)
                Text(title).font(.system(size: 15))
                Spacer()
                if badge > 0 { CountBadge(count: badge) }
            }
            .padding(.horizontal, Design.Space.medium)
            .padding(.vertical, 9)
            .background(selected ? Design.inset : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: pages

    @ViewBuilder private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xLarge) {
                switch nav.page {
                case .home:
                    HomePage(controller: controller, player: player, store: store, nav: nav)
                case .sessions:
                    pageTitle("Sessions")
                    SessionsPage(controller: controller, player: player, store: store, limit: nil)
                case .shortcuts:
                    pageTitle("Shortcuts")
                    ShortcutsPage()
                case .voice:
                    pageTitle("Voice")
                    VoicePage(controller: controller, settings: settings)
                case .settings:
                    pageTitle("Settings")
                    GeneralSettingsPage(settings: settings)
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .frame(maxWidth: 1100, alignment: .leading)
        }
    }

    private func pageTitle(_ s: String) -> some View {
        Text(s).font(.system(size: 30, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }
}

// MARK: home

struct HomePage: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    @ObservedObject var nav: HubNavigation
    @ObservedObject private var stats = ListeningStats.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xLarge) {
            Text(greeting).font(.system(size: 30, weight: .semibold)).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: Design.Space.xLarge) {
                VStack(alignment: .leading, spacing: Design.Space.xLarge) {
                    NowPlayingCard(controller: controller, player: player)
                    SessionsPage(controller: controller, player: player, store: store, limit: 8)
                    if store.sessions.count > 8 {
                        Button("See all") { nav.page = .sessions }.buttonStyle(.plain).foregroundStyle(Design.muted)
                    }
                }
                statsColumn.frame(width: 230)
            }
        }
    }

    private var greeting: String {
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Welcome back" : "Welcome back, \(first)"
    }

    private var statsColumn: some View {
        VStack(alignment: .leading, spacing: Design.Space.large) {
            stat("\(stats.repliesHeard)", stats.repliesHeard == 1 ? "reply heard" : "replies heard")
            stat("\(stats.minutesListened)", stats.minutesListened == 1 ? "minute" : "minutes")
            stat("\(stats.streak)", "day streak")
            Divider()
            VStack(alignment: .leading, spacing: Design.Space.xSmall) {
                Text("Waiting for you").font(Design.body.weight(.semibold))
                Text(unheardText)
                    .font(Design.detail).foregroundStyle(Design.muted)
            }
        }
        .padding(Design.Space.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PromptBackCard(fill: Design.surface))
    }

    private var unheardText: String {
        let n = store.sessions.filter { !$0.heard && $0.lastReply != nil }.count
        return n == 1 ? "1 unheard reply" : "\(n) unheard replies"
    }

    private func stat(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.small) {
            Text(value).font(.system(size: 32, weight: .regular, design: .serif))
            Text(label).font(.system(size: 15)).foregroundStyle(Design.text)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The black hero card: what's playing with its controls, or how to start.
struct NowPlayingCard: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.medium) {
            if let r = player.current {
                Text(player.state == .playing ? "NOW PLAYING" : "PAUSED")
                    .font(.system(size: 11, weight: .semibold)).tracking(1.4).opacity(0.7)
                Text(r.title).font(.system(size: 26, weight: .regular, design: .serif)).lineLimit(1)
                if player.sentenceIndex < r.sentences.count {
                    Text(r.sentences[player.sentenceIndex].text).font(.system(size: 15)).opacity(0.85).lineLimit(2)
                }
                HStack(spacing: Design.Space.small) {
                    heroButton("backward.end.fill", "Previous section") { player.previousSection() }
                    heroButton(player.state == .playing ? "pause.fill" : "play.fill", "Play or pause", big: true) { controller.hotkeyTap() }
                    heroButton("forward.end.fill", "Next section") { player.nextSection() }
                    heroButton("stop.fill", "Stop") { player.stop() }
                    Spacer()
                    Button("Open player") { controller.showPanel?() }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Design.heroInk, in: Capsule())
                        .foregroundStyle(Design.heroFill)
                }
            } else {
                Text("Listen to your AI replies").font(.system(size: 28, weight: .regular, design: .serif))
                Text("Follow a session (the bell, or #listen in a prompt) and PromptBack tells you when Claude replies. \(shortcutHint)")
                    .font(.system(size: 15)).opacity(0.85)
                HStack {
                    Spacer()
                    Button("Open player") { controller.showPanel?() }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Design.heroInk, in: Capsule())
                        .foregroundStyle(Design.heroFill)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Design.heroInk)
        // Charcoal in both themes, like Wispr Flow's dark hero card; a hairline keeps it distinct in dark.
        .background(Design.heroFill, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Design.heroInk.opacity(0.08)).allowsHitTesting(false) }
    }

    private var shortcutHint: String {
        guard let s = ShortcutStore.shared.shortcuts(for: .playPause).first else { return "" }
        let keys = ([s.prefix].compactMap { $0 } + s.chips).joined(separator: " ")
        return "Press \(keys) to play or pause."
    }

    private func heroButton(_ symbol: String, _ title: String, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: big ? 16 : 13, weight: .semibold))
                .frame(width: big ? 44 : 34, height: big ? 44 : 34)
                .background(Design.heroInk.opacity(big ? 1 : 0.14), in: Circle())
                .foregroundStyle(big ? Design.heroFill : Design.heroInk)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: sessions list

/// Replies grouped by day, like Wispr Flow's dictation history: a time column, the session
/// and a preview of its reply, with actions that appear on hover.
struct SessionsPage: View {
    @ObservedObject var controller: AppController
    @ObservedObject var player: Player
    @ObservedObject var store: SessionStore
    let limit: Int?
    @State private var showAll = false
    @ObservedObject private var summaries = SummaryStore.shared

    private var filtered: [TrackedSession] {
        let base = store.sessions.filter { $0.status != .ended || $0.lastReply != nil }
        let shown = showAll ? base : base.filter { !$0.heard && $0.lastReply != nil || $0.status == .running || $0.status == .needsInput }
        return limit.map { Array(shown.prefix($0)) } ?? shown
    }

    private var groups: [(day: Date, sessions: [TrackedSession])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.updatedAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!.sorted { $0.updatedAt > $1.updatedAt }) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.large) {
            PillTabs(options: ["Unheard", "All"],
                     counts: [store.sessions.filter { !$0.heard && $0.lastReply != nil }.count],
                     selection: Binding(get: { showAll ? 1 : 0 }, set: { showAll = $0 == 1 }))
            if filtered.isEmpty {
                Text(showAll ? "No sessions yet. Install the Claude Code hook, then send a prompt."
                             : "Nothing waiting. Finished replies you haven't heard show up here.")
                    .foregroundStyle(Design.muted)
                    .padding(Design.Space.large)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(PromptBackCard(fill: Design.surface))
            }
            ForEach(groups, id: \.day) { group in
                VStack(alignment: .leading, spacing: Design.Space.small) {
                    Text(dayLabel(group.day))
                        .font(.system(size: 12, weight: .semibold)).tracking(1.6)
                        .foregroundStyle(Design.muted)
                    VStack(spacing: 0) {
                        ForEach(Array(group.sessions.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { Divider() }
                            HistoryRow(session: s, isCurrent: player.current?.sessionId == s.id,
                                       isSelected: controller.selectedSessionId == s.id,
                                       onSelect: { controller.selectedSessionId = s.id },
                                       summary: summaries.state(for: s.replyKey),
                                       onSummary: { controller.requestSummary(s, retry: $0) },
                                       chapters: store.history[s.id] ?? [],
                                       playingKey: player.current?.sessionId == s.id ? player.current?.replyKey : nil,
                                       onPlayChapter: { controller.playReply(sessionId: s.id, $0) },
                                       onPlay: { controller.playSession(id: s.id, bringForward: true) },
                                       onReply: { controller.showReply?(s.id) },
                                       onOpen: { SystemBridge.open(s) },
                                       onWatch: { store.setWatched(s.id, !s.watched) },
                                       onArchive: {
                                           if player.current?.sessionId == s.id { player.stop() }
                                           store.remove(s.id)
                                           player.removeFromQueue(sessionId: s.id)
                                           controller.notifier.clear(s.id)
                                       })
                        }
                    }
                    .modifier(PromptBackCard(fill: Design.surface))
                }
            }
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "TODAY" }
        if cal.isDateInYesterday(day) { return "YESTERDAY" }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f.string(from: day).uppercased()
    }
}

struct HistoryRow: View {
    let session: TrackedSession
    let isCurrent: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let summary: SummaryStore.State?
    let onSummary: (_ retry: Bool) -> Void
    let chapters: [ReplyItem]
    let playingKey: String?
    let onPlayChapter: (ReplyItem) -> Void
    let onPlay: () -> Void
    let onReply: () -> Void
    let onOpen: () -> Void
    let onWatch: () -> Void
    let onArchive: () -> Void
    @State private var hovered = false
    @State private var showSummary = false
    @State private var showPrompts = false

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mma"
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f
    }()

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.large) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.small) {
                NewReplyDot().opacity(isNew ? 1 : 0).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.time.string(from: session.updatedAt)).foregroundStyle(isNew ? Design.text : Design.muted)
                    if let badge, !isNew { Text(badge.0).font(Design.detail.weight(.medium)).foregroundStyle(badge.1) }
                }
            }
            .frame(width: 96, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Design.Space.small) {
                    Text(session.title).font(Design.body.weight(isNew ? .bold : .semibold)).lineLimit(1)
                    if isNew { NewReplyPill() }
                }
                if session.lastReply != nil {
                    HStack(spacing: Design.Space.xSmall) {
                        DetailToggle(title: "Summary", symbol: "text.badge.star", expanded: $showSummary) { onSummary(false) }
                        DetailToggle(title: "Prompts", symbol: "list.number", expanded: $showPrompts)
                    }
                }
                if showSummary || showPrompts {
                    SessionDetails(showSummary: showSummary, showPrompts: showPrompts, summary: summary, chapters: chapters, playingKey: playingKey,
                                   onRetrySummary: { onSummary(true) }, onPlay: onPlayChapter)
                        .padding(.vertical, Design.Space.xSmall)
                }
                Text(preview).font(.system(size: 14)).lineLimit(showSummary ? 2 : 3).foregroundStyle(session.lastReply == nil ? Design.muted : Design.text)
                Text(session.host.label).font(Design.detail).foregroundStyle(Design.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Actions float over the row's right edge on hover, so titles get the full width.
        .overlay(alignment: .topTrailing) {
            if hovered || isCurrent || isSelected {
                HStack(spacing: 2) {
                    PromptBackIconButton(symbol: "play.fill", title: "Play", size: 30, action: onPlay)
                        .disabled(session.lastReply == nil)
                    PromptBackIconButton(symbol: "arrowshape.turn.up.left", title: "Reply to this session", size: 30, action: onReply)
                    PromptBackIconButton(symbol: "arrow.up.forward.app", title: "Open in \(session.host.label)", size: 30, action: onOpen)
                    PromptBackIconButton(symbol: session.watched ? "bell.fill" : "bell",
                                         title: session.watched ? "Unfollow session" : "Follow session", size: 30, action: onWatch)
                    PromptBackIconButton(symbol: "archivebox", title: "Archive", size: 30, action: onArchive)
                }
                .padding(3)
                .background(Design.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Design.border).allowsHitTesting(false) }
                .offset(y: -4)
            }
        }
        .padding(.horizontal, Design.Space.large)
        .padding(.vertical, Design.Space.large)
        .background(isSelected ? Design.inset : hovered || isCurrent ? Design.canvas : isNew ? Design.newReply.opacity(0.06) : .clear)
        .overlay(alignment: .leading) {
            if isSelected { Rectangle().fill(Design.action).frame(width: 3).allowsHitTesting(false) }
        }
        .contentShape(Rectangle())
        // Selects and opens the TL;DR and chapters; Play or the hotkey starts it.
        .onTapGesture {
            let opening = !(showSummary && showPrompts)
            onSelect()
            showSummary = opening
            showPrompts = opening
            if opening { onSummary(false) }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Play", action: onPlay).disabled(session.lastReply == nil)
            Button("Reply…", action: onReply)
            Button("Open in \(session.host.label)", action: onOpen)
            Button(session.watched ? "Unfollow" : "Follow", action: onWatch)
            Button("Archive", action: onArchive)
        }
    }

    private var preview: String {
        guard let reply = session.lastReply else {
            return session.status == .running ? "Working..." : "No reply yet."
        }
        let text = SpeechText.clean(reply).replacingOccurrences(of: "\n", with: " ")
        return text.count > 320 ? String(text.prefix(317)) + "..." : text
    }

    private var isNew: Bool { !session.heard && session.lastReply != nil }

    private var badge: (String, Color)? {
        switch session.status {
        case .running: return ("Working", Design.attention)
        case .needsInput: return ("Needs you", Design.attention)
        case .done where !session.heard && session.lastReply != nil: return ("Unheard", Design.success)
        default: return nil
        }
    }
}

/// Two or more pill tabs on a gray track, like Wispr Flow's Upcoming / Past.
struct PillTabs: View {
    let options: [String]
    var counts: [Int] = []
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, title in
                Button { selection = i } label: {
                    HStack(spacing: 6) {
                        Text(title)
                        if i < counts.count, counts[i] > 0 { CountBadge(count: counts[i]) }
                    }
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(selection == i ? Design.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .shadow(color: .black.opacity(selection == i ? 0.06 : 0), radius: 1, y: 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == i ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Design.inset, in: RoundedRectangle(cornerRadius: 10))
    }
}
