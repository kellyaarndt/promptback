import AppKit
import SwiftUI
import PromptBackCore

/// The read-along view: the reply's text with the current sentence and word highlighted.
/// Click any sentence to jump there and keep listening from it. Scroll to read ahead: the
/// view stops following the voice for a few seconds after you scroll, or until you click.
struct ReaderTextView: NSViewRepresentable {
    let text: String
    let sentences: [Sentence]
    let sentenceIndex: Int
    let wordRange: NSRange?
    let onJump: (Int) -> Void

    final class Coordinator {
        var followedSentence: Int?
        var followedText: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FollowScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let tv = ClickableTextView(frame: .zero)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: PromptBackDesign.Space.medium, height: PromptBackDesign.Space.medium)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? ClickableTextView, let storage = tv.textStorage else { return }
        guard let follow = scroll as? FollowScrollView else { return }
        tv.onClickCharacter = { loc in
            follow.userScrolledAt = nil // clicking resumes following
            if let i = SentenceSplitter.index(containing: loc, in: sentences) { onJump(i) }
        }

        let para = NSMutableParagraphStyle()
        para.lineSpacing = PromptBackDesign.readerLineSpacing
        para.paragraphSpacing = PromptBackDesign.Space.small
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: PromptBackDesign.readerSize),
            .foregroundColor: PromptBackDesign.readingInk,
            .paragraphStyle: para,
        ]

        if storage.string != text {
            storage.setAttributedString(NSAttributedString(string: text, attributes: base))
        }
        let full = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.backgroundColor, range: full)
        storage.addAttribute(.foregroundColor, value: PromptBackDesign.readingMuted, range: full)

        guard sentenceIndex < sentences.count else { return }
        let s = sentences[sentenceIndex].range
        if NSMaxRange(s) <= storage.length {
            storage.addAttribute(.foregroundColor, value: PromptBackDesign.readingInk, range: s)
            storage.addAttribute(.backgroundColor, value: PromptBackDesign.sentence, range: s)
            // Follow the voice only when a new sentence starts, and not while you're reading ahead.
            let c = context.coordinator
            let newText = c.followedText != text
            if newText { follow.userScrolledAt = nil }
            if (newText || c.followedSentence != sentenceIndex) && !follow.isReadingAhead {
                tv.scrollRangeToVisible(s)
                c.followedSentence = sentenceIndex
                c.followedText = text
            }
        }
        if let w = wordRange, NSMaxRange(w) <= storage.length {
            storage.addAttribute(.backgroundColor, value: PromptBackDesign.word, range: w)
        }
    }
}

final class ClickableTextView: NSTextView {
    var onClickCharacter: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        super.mouseDown(with: event)
        // A plain click (not a drag to select) jumps playback to that sentence.
        if selectedRange().length == 0 { onClickCharacter?(index) }
    }
}

/// Notices when you scroll, so the reader can stop following the voice for a while.
final class FollowScrollView: NSScrollView {
    var userScrolledAt: Date?
    private let pauseAfterScroll: TimeInterval = 8

    var isReadingAhead: Bool {
        guard let t = userScrolledAt else { return false }
        return Date().timeIntervalSince(t) < pauseAfterScroll
    }

    override func scrollWheel(with event: NSEvent) {
        userScrolledAt = Date()
        super.scrollWheel(with: event)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Dragging the scroll bar counts too.
        NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: self, queue: .main) { [weak self] _ in
            self?.userScrolledAt = Date()
        }
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }
}
