import SwiftUI
import PromptBackCore

private typealias Design = PromptBackDesign

/// What opens under a session you click: the TL;DR of its newest reply, then its prompts
/// as chapters. Picking a chapter plays the reply to that prompt.
struct SessionDetails: View {
    var showSummary = true
    var showPrompts = true
    let summary: SummaryStore.State?
    let chapters: [ReplyItem]        // oldest first, from the session's history
    let playingKey: String?
    let onRetrySummary: () -> Void
    let onPlay: (ReplyItem) -> Void
    var maxChapterHeight: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.small) {
            if showSummary {
                Text("TL;DR").font(Design.detail.weight(.bold)).foregroundStyle(Design.muted)
                SummaryPanel(state: summary, retry: onRetrySummary)
            }
            if showPrompts && chapters.isEmpty {
                Text("No earlier prompts found for this session.").font(Design.detail).foregroundStyle(Design.muted)
            }
            if showPrompts && !chapters.isEmpty {
                Text("Prompts").font(Design.detail.weight(.bold)).foregroundStyle(Design.muted)
                    .padding(.top, showSummary ? Design.Space.xSmall : 0)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(chapters.enumerated()), id: \.element.id) { i, item in
                                ChapterRow(number: i + 1, item: item, playing: item.key == playingKey) { onPlay(item) }
                                    .id(item.id)
                            }
                        }
                    }
                    .frame(maxHeight: maxChapterHeight)
                    .fixedSize(horizontal: false, vertical: chapters.count <= 4)
                    // Open at the newest chapter; scroll up for earlier ones.
                    .onAppear { if let last = chapters.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
    }
}

private struct ChapterRow: View {
    let number: Int
    let item: ReplyItem
    let playing: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.small) {
                Text("\(number)").font(Design.detail.monospacedDigit()).foregroundStyle(Design.muted)
                    .frame(width: 22, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.prompt.isEmpty ? item.preview : item.prompt)
                        .font(.system(size: 13, weight: playing ? .semibold : .regular))
                        .lineLimit(2)
                    if let date = item.date {
                        Text(PlayerBar.replyTime(date)).font(Design.detail).foregroundStyle(Design.muted)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: playing ? "speaker.wave.2.fill" : "play.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(playing ? Design.text : Design.muted)
                    .opacity(playing || hovered ? 1 : 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(playing ? Design.inset : hovered ? Design.inset.opacity(0.6) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("Chapter \(number): \(item.prompt.isEmpty ? item.preview : item.prompt)")
        .accessibilityHint("Plays Claude's reply to this prompt")
    }
}
