import AppKit
import SwiftUI
import PromptBackCore

/// The read-along view: the reply's text with the current sentence and word highlighted.
/// Click any sentence to jump there.
struct ReaderTextView: NSViewRepresentable {
    let text: String
    let sentences: [Sentence]
    let sentenceIndex: Int
    let wordRange: NSRange?
    let onJump: (Int) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let tv = ClickableTextView(frame: .zero)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 12, height: 12)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? ClickableTextView, let storage = tv.textStorage else { return }
        tv.onClickCharacter = { loc in
            if let i = SentenceSplitter.index(containing: loc, in: sentences) { onJump(i) }
        }

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 5
        para.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para,
        ]

        if storage.string != text {
            storage.setAttributedString(NSAttributedString(string: text, attributes: base))
        }
        let full = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.backgroundColor, range: full)
        storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: full)

        guard sentenceIndex < sentences.count else { return }
        let s = sentences[sentenceIndex].range
        if NSMaxRange(s) <= storage.length {
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: s)
            storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.22), range: s)
            tv.scrollRangeToVisible(s)
        }
        if let w = wordRange, NSMaxRange(w) <= storage.length {
            storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.55), range: w)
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
