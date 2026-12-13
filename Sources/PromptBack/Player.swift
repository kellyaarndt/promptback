import Foundation
import PromptBackCore

/// Something to read aloud: a session's reply or a text selection.
struct Reading: Identifiable, Equatable {
    let id = UUID()
    let sessionId: String?
    let replyKey: String?
    let title: String
    let sourceLabel: String
    let text: String          // cleaned text, also what the panel shows
    let sentences: [Sentence]

    init(sessionId: String?, replyKey: String?, title: String, sourceLabel: String, markdown: String) {
        self.sessionId = sessionId
        self.replyKey = replyKey
        self.title = title
        self.sourceLabel = sourceLabel
        self.text = SpeechText.clean(markdown)
        self.sentences = SentenceSplitter.split(self.text)
    }

    static func == (a: Reading, b: Reading) -> Bool { a.id == b.id }
}

/// Owns playback state, the queue and the read-along position.
final class Player: ObservableObject, SpeechEngineDelegate {
    enum State { case idle, playing, paused }

    @Published private(set) var state: State = .idle
    @Published private(set) var current: Reading?
    @Published private(set) var sentenceIndex = 0
    @Published private(set) var wordRange: NSRange?
    @Published private(set) var queue: [Reading] = []

    private let engine: SpeechEngine
    private let settings = Settings.shared
    weak var store: SessionStore?

    init(engine: SpeechEngine = AppleSpeechEngine()) {
        self.engine = engine
        engine.delegate = self
    }

    func play(_ reading: Reading, from index: Int = 0) {
        saveResumePoint()
        queue.removeAll { $0.sessionId != nil && $0.sessionId == reading.sessionId }
        current = reading
        let start = min(max(index, 0), max(reading.sentences.count - 1, 0))
        sentenceIndex = start
        wordRange = nil
        state = .playing
        engine.speak(reading.sentences, from: start, voiceId: settings.voiceId, speed: settings.speed)
    }

    func enqueue(_ reading: Reading) {
        if let sid = reading.sessionId { queue.removeAll { $0.sessionId == sid } }
        queue.append(reading)
    }

    func removeFromQueue(sessionId: String) { queue.removeAll { $0.sessionId == sessionId } }

    /// Plays the next queued reading. Returns it so the caller can open its session.
    @discardableResult
    func playNextInQueue() -> Reading? {
        guard !queue.isEmpty else { return nil }
        let next = queue.removeFirst()
        play(next, from: resumeIndex(for: next))
        return next
    }

    func pause() {
        guard state == .playing else { return }
        engine.pause()
        state = .paused
        saveResumePoint()
    }

    func resume() {
        guard state == .paused else { return }
        engine.resume()
        state = .playing
    }

    func stop() {
        saveResumePoint()
        engine.stop()
        state = .idle
        wordRange = nil
    }

    func jump(to index: Int) {
        guard let r = current, index >= 0, index < r.sentences.count else { return }
        sentenceIndex = index
        wordRange = nil
        state = .playing
        engine.speak(r.sentences, from: index, voiceId: settings.voiceId, speed: settings.speed)
    }

    func skip(_ delta: Int) { jump(to: sentenceIndex + delta) }

    /// Speed and voice changes apply from the current sentence.
    func settingsChanged() {
        if state == .playing { jump(to: sentenceIndex) }
    }

    func sampleVoice() {
        stop()
        engine.sample("Here is how this voice sounds reading back a reply. Signal, then insight, then action.",
                      voiceId: settings.voiceId, speed: settings.speed)
    }

    private func resumeIndex(for r: Reading) -> Int {
        guard let sid = r.sessionId, let s = store?.session(sid), s.replyKey == r.replyKey else { return 0 }
        return s.resumeSentence ?? 0
    }

    private func saveResumePoint() {
        guard let r = current, let sid = r.sessionId, let key = r.replyKey, state != .idle else { return }
        store?.setResume(sid, replyKey: key, sentence: sentenceIndex)
    }

    // MARK: SpeechEngineDelegate

    func speechDidStartSentence(_ index: Int) {
        sentenceIndex = index
        wordRange = nil
    }

    func speechWillSpeakWord(_ range: NSRange) { wordRange = range }

    func speechDidFinishAll() {
        if let sid = current?.sessionId { store?.markHeard(sid) }
        state = .idle
        wordRange = nil
        // Queued replies continue automatically but don't pull focus from the app you're in.
        playNextInQueue()
    }
}
