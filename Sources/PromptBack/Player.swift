import Foundation
import PromptBackCore

/// Something to read aloud: a session's reply or a text selection.
struct Reading: Identifiable, Equatable {
    let id = UUID()
    let sessionId: String?
    let replyKey: String?
    let title: String
    let sourceLabel: String
    let markdown: String      // as received, so the queue can be saved and rebuilt
    let text: String          // cleaned text, also what the panel shows
    let sentences: [Sentence]
    let sectionStarts: [Int]  // sentence indices where sections begin

    init(sessionId: String?, replyKey: String?, title: String, sourceLabel: String, markdown: String) {
        self.sessionId = sessionId
        self.replyKey = replyKey
        self.title = title
        self.sourceLabel = sourceLabel
        self.markdown = markdown
        let cleaned = SpeechText.cleanStructured(markdown)
        self.text = cleaned.text
        self.sentences = SentenceSplitter.split(cleaned.text)
        self.sectionStarts = Sections.starts(text: cleaned.text, headingOffsets: cleaned.headingOffsets, sentences: self.sentences)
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
    @Published private(set) var queue: [Reading] = [] { didSet { saveQueue() } }
    /// Which of its session's replies is playing, when the session has more than one.
    @Published private(set) var replyPosition: (index: Int, count: Int)?

    let apple = AppleSpeechEngine()
    let kokoro = KokoroEngine()
    private let settings = Settings.shared
    weak var store: SessionStore?
    /// Set when Kokoro failed and playback fell back to an Apple voice.
    @Published private(set) var voiceNotice: String?

    /// The engine for the chosen voice. Kokoro voices fall back to Apple when Kokoro isn't set up.
    private var usesKokoro: Bool { settings.voiceId.hasPrefix(KokoroEngine.voicePrefix) && KokoroEngine.isInstalled && !kokoroFailed }
    private var kokoroFailed = false
    private var engine: SpeechEngine { usesKokoro ? kokoro : apple }
    private var voiceForEngine: String { usesKokoro ? settings.voiceId : (settings.voiceId.hasPrefix(KokoroEngine.voicePrefix) ? Settings.bestAppleVoice() : settings.voiceId) }

    init() {
        queue = Self.loadQueue()
        apple.delegate = self
        kokoro.delegate = self
        kokoro.onFailure = { [weak self] message in self?.kokoroFailedWith(message) }
    }

    private func kokoroFailedWith(_ message: String) {
        kokoroFailed = true
        voiceNotice = message + " Using an Apple voice for now."
        if state == .playing { jump(to: sentenceIndex) }
    }

    /// Lets Kokoro be tried again, for example after picking a voice.
    func resetVoiceFallback() {
        kokoroFailed = false
        voiceNotice = nil
    }

    private func speakCurrent(from index: Int) {
        guard let r = current else { return }
        (usesKokoro ? apple as SpeechEngine : kokoro).stop() // only one engine talks at a time
        engine.speak(r.sentences, from: index, voiceId: voiceForEngine, speed: settings.speed)
    }

    func play(_ reading: Reading, from index: Int = 0) {
        saveResumePoint()
        // Going back to an earlier reply keeps the session's newest one waiting in the queue.
        queue.removeAll { $0.sessionId != nil && $0.sessionId == reading.sessionId && $0.replyKey == reading.replyKey }
        current = reading
        replyPosition = nil
        updateReplyPosition(for: reading)
        let start = min(max(index, 0), max(reading.sentences.count - 1, 0))
        sentenceIndex = start
        wordRange = nil
        state = .playing
        speakCurrent(from: start)
    }

    func enqueue(_ reading: Reading) {
        if let sid = reading.sessionId { queue.removeAll { $0.sessionId == sid } }
        queue.append(reading)
    }

    func removeFromQueue(sessionId: String) { queue.removeAll { $0.sessionId == sessionId } }

    /// Plays one queued reply now, ahead of the rest.
    func playQueued(_ id: UUID) {
        guard let r = queue.first(where: { $0.id == id }) else { return }
        queue.removeAll { $0.id == id }
        play(r, from: resumeIndex(for: r))
    }

    func removeQueued(_ id: UUID) { queue.removeAll { $0.id == id } }

    // MARK: saved queue

    /// The queue on disk, so replies waiting to play survive a restart. Each entry keeps
    /// its reply text, since a session's newest reply can change while it waits.
    private struct SavedReading: Codable {
        let sessionId: String?
        let replyKey: String?
        let title: String
        let sourceLabel: String
        let markdown: String
    }

    private static let queueURL = Settings.supportDir.appendingPathComponent("queue.json")

    private static func loadQueue() -> [Reading] {
        guard let data = try? Data(contentsOf: queueURL),
              let saved = try? JSONDecoder().decode([SavedReading].self, from: data) else { return [] }
        return saved.map { Reading(sessionId: $0.sessionId, replyKey: $0.replyKey, title: $0.title,
                                   sourceLabel: $0.sourceLabel, markdown: $0.markdown) }
    }

    private func saveQueue() {
        let saved = queue.map { SavedReading(sessionId: $0.sessionId, replyKey: $0.replyKey, title: $0.title,
                                             sourceLabel: $0.sourceLabel, markdown: $0.markdown) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Self.queueURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.queueURL.path)
    }
    func clearQueue() { queue.removeAll() }

    /// Drops saved queue entries for sessions that are gone (archived while PromptBack was closed).
    func pruneQueue(knownSessions: Set<String>) {
        queue.removeAll { r in r.sessionId.map { !knownSessions.contains($0) } ?? false }
    }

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
        apple.stop()
        kokoro.stop()
        state = .idle
        wordRange = nil
    }

    func jump(to index: Int) {
        guard let r = current, index >= 0, index < r.sentences.count else { return }
        sentenceIndex = index
        wordRange = nil
        state = .playing
        speakCurrent(from: index)
    }

    func skip(_ delta: Int) { jump(to: sentenceIndex + delta) }

    /// Next section, like skipping to the next track. Past the last section it moves on
    /// to the next queued reply, or stops.
    func nextSection() {
        guard let r = current else { return }
        if let next = r.sectionStarts.first(where: { $0 > sentenceIndex }) { return jump(to: next) }
        // Past an earlier reply's last section comes the session's next reply.
        if let newer = neighborReply(of: r, offset: 1) { return play(newer) }
        markHeardIfNewest(r)
        apple.stop()
        kokoro.stop()
        state = .idle
        wordRange = nil
        playNextInQueue()
    }

    /// Like a music player's back button: restart the current section, or go to the
    /// previous one when you're already at its first sentence.
    func previousSection() {
        guard let r = current else { return }
        let currentStart = r.sectionStarts.last(where: { $0 <= sentenceIndex }) ?? 0
        if sentenceIndex > currentStart { return jump(to: currentStart) }
        if currentStart > 0 { return jump(to: r.sectionStarts.last(where: { $0 < currentStart }) ?? 0) }
        // At the start of a reply, back goes to the session's previous reply, from its start.
        if let older = neighborReply(of: r, offset: -1) { return play(older) }
        jump(to: 0)
    }

    /// The reply just before (-1) or after (+1) `r` in its session, if there is one.
    private func neighborReply(of r: Reading, offset: Int) -> Reading? {
        guard let sid = r.sessionId, let key = r.replyKey, let store = store, let s = store.session(sid) else { return nil }
        let list = store.replies(for: sid)
        guard let i = list.lastIndex(where: { $0.key == key }), list.indices.contains(i + offset) else { return nil }
        let reply = list[i + offset]
        return Reading(sessionId: sid, replyKey: reply.key, title: s.title, sourceLabel: s.host.label, markdown: reply.text)
    }

    /// Finds where `r` sits among its session's replies, off the main thread since the
    /// conversation file can be large.
    private func updateReplyPosition(for r: Reading) {
        guard let sid = r.sessionId, let key = r.replyKey, let s = store?.session(sid) else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let keys = SessionStore.replies(of: s).map(\.key)
            DispatchQueue.main.async {
                guard let self = self, self.current == r else { return }
                if keys.count > 1, let i = keys.lastIndex(of: key) { self.replyPosition = (i + 1, keys.count) }
            }
        }
    }

    /// Only the newest reply counts toward "heard"; replaying an older one leaves the flag alone.
    private func markHeardIfNewest(_ r: Reading) {
        guard let sid = r.sessionId, store?.session(sid)?.replyKey == r.replyKey else { return }
        store?.markHeard(sid)
    }

    /// "Claude app · Reply 2 of 4 · Section 1 of 3", for labels under the title.
    func context(for reply: Reading) -> String {
        var parts = [reply.sourceLabel]
        if reply == current, let r = replyPosition {
            parts.append(r.index == r.count ? "Latest reply" : "Reply \(r.index) of \(r.count)")
        }
        if reply == current, let section = sectionPosition { parts.append("Section \(section.index) of \(section.count)") }
        return parts.joined(separator: "  ·  ")
    }

    var sectionPosition: (index: Int, count: Int)? {
        guard let r = current, r.sectionStarts.count > 1 else { return nil }
        let i = r.sectionStarts.lastIndex(where: { $0 <= sentenceIndex }) ?? 0
        return (i + 1, r.sectionStarts.count)
    }

    /// Turning down is immediate; Apple voices pick up a change from the next sentence.
    func volumeChanged() {
        kokoro.volumeChanged()
        if !usesKokoro, state == .playing { jump(to: sentenceIndex) }
    }

    /// Speed and voice changes apply from the current sentence.
    func settingsChanged() {
        if state == .playing { jump(to: sentenceIndex) }
    }

    func sampleVoice() {
        stop()
        engine.sample("Here is how this voice sounds reading back a reply. Signal, then insight, then action.",
                      voiceId: voiceForEngine, speed: settings.speed)
    }

    /// After a pronunciation fix: replays the current sentence with it, or says the word
    /// when nothing is playing.
    func pronunciationChanged(word: String) {
        kokoro.discardClips()
        if current != nil, state != .idle { jump(to: sentenceIndex) } else { sampleText(word) }
    }

    /// Reads a short piece of text with the current voice, for checking a pronunciation.
    func sampleText(_ text: String) {
        stop()
        engine.sample(text, voiceId: voiceForEngine, speed: settings.speed)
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
        if let r = current { markHeardIfNewest(r) }
        if current != nil { ListeningStats.shared.replyFinished() }
        state = .idle
        wordRange = nil
        // Queued replies continue automatically but don't pull focus from the app you're in.
        playNextInQueue()
    }
}
