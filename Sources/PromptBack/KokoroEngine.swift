import AVFoundation
import Foundation
import KokoroCoreML
import PromptBackCore

/// Kokoro voices: natural-sounding speech generated on this Mac with CoreML (see
/// Sources/KokoroCoreML). Text never leaves the Mac. Sentences are generated a few ahead
/// of playback on a background queue, so the next one is usually ready before the current
/// one ends.
final class KokoroEngine: NSObject, SpeechEngine, AVAudioPlayerDelegate {
    static let voicePrefix = "kokoro:"

    weak var delegate: SpeechEngineDelegate?
    /// Called on the main thread when Kokoro can't speak, so the player can fall back.
    var onFailure: ((String) -> Void)?

    static let knownVoices = ["bf_alice", "bf_emma", "bf_isabella", "bf_lily", "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
                              "af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore", "af_nicole", "af_nova",
                              "af_river", "af_sarah", "af_sky", "am_adam", "am_echo", "am_eric", "am_liam", "am_michael", "am_onyx"]

    static var isInstalled: Bool { KokoroModelStore.shared.isReady }

    static func displayName(_ voice: String) -> String {
        let parts = voice.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, let code = parts.first, code.count == 2 else { return voice }
        let accent = code.first == "b" ? "British" : "American"
        return "\(parts[1].capitalized), \(accent)"
    }

    // MARK: model

    private let queue = DispatchQueue(label: "promptback.kokoro", qos: .userInitiated)
    private var model: KokoroVoices?          // touched only on `queue`

    private func loadedModel() throws -> KokoroVoices {
        if let m = model { return m }
        let m = try KokoroVoices(directory: KokoroModelStore.shared.directory)
        model = m
        return m
    }

    /// Loads the model and the voice's accent early so the first Play starts quickly.
    func warmUp(voiceId: String) {
        let voice = Self.bareVoice(voiceId)
        queue.async { [weak self] in
            guard let self = self, Self.isInstalled else { return }
            do { try self.loadedModel().warmUp(voice: voice) } catch {
                NSLog("PromptBack Kokoro warm-up failed: \(error.localizedDescription)")
            }
        }
    }

    private static func bareVoice(_ id: String) -> String {
        id.hasPrefix(voicePrefix) ? String(id.dropFirst(voicePrefix.count)) : id
    }

    // MARK: playback state (main thread)

    /// Raw samples, so the volume boost is applied when a sentence starts playing.
    private struct Clip { let samples: [Float]?; let duration: Double }

    private var generation = 0               // changes when the text, voice or speed changes
    // What the background queue should still generate: sentences from `wantFrom` up to the
    // lookahead, for the current generation. Read from the queue, so it's lock-protected.
    private let wantLock = NSLock()
    private var wantGeneration = 0
    private var wantFrom = 0
    private var clips: [Int: Clip] = [:]
    private var requested = Set<Int>()
    private var sentences: [Sentence] = []
    private var voice = "bf_emma"
    private var speed = 1.0
    private var waitingFor: Int?
    private var playingIndex: Int?
    private var wordStarts: [Double] = []
    private var wordRanges: [NSRange] = []
    private var lastWord = -1
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var paused = false
    private var silent = false               // voice samples don't drive the read-along
    private let lookahead = 3

    func speak(_ sentences: [Sentence], from index: Int, voiceId: String, speed: Double) {
        start(sentences, from: index, voiceId: voiceId, speed: speed, silent: false)
    }

    func sample(_ text: String, voiceId: String, speed: Double) {
        let s = Sentence(range: NSRange(location: 0, length: (text as NSString).length), text: text)
        start([s], from: 0, voiceId: voiceId, speed: speed, silent: true)
    }

    private func start(_ sentences: [Sentence], from index: Int, voiceId: String, speed: Double, silent: Bool) {
        let voice = Self.bareVoice(voiceId)
        // Skipping around the same reply keeps the sentences already generated.
        let sameContent = !silent && !self.silent && sentences == self.sentences && voice == self.voice && speed == self.speed
        stopPlayback(keepClips: sameContent)
        if !sameContent {
            generation += 1
            clips = [:]
            requested = []
        }
        self.sentences = sentences
        self.voice = voice
        self.speed = speed
        self.silent = silent
        paused = false
        guard index < sentences.count else { if !silent { delegate?.speechDidFinishAll() }; return }
        guard Self.isInstalled else { onFailure?("Kokoro voices aren't downloaded yet."); return }
        setWanted(from: index)
        if clips[index] != nil { playClip(index) } else { waitingFor = index; requestAhead(from: index) }
    }

    private func setWanted(from index: Int) {
        wantLock.lock()
        wantGeneration = generation
        wantFrom = index
        wantLock.unlock()
    }

    private func isWanted(_ index: Int, generation gen: Int) -> Bool {
        wantLock.lock(); defer { wantLock.unlock() }
        return gen == wantGeneration && index >= wantFrom && index <= wantFrom + lookahead
    }

    private func requestAhead(from index: Int) {
        guard index < sentences.count else { return }
        for i in index..<min(index + lookahead, sentences.count) where !requested.contains(i) {
            requested.insert(i)
            let gen = generation, voice = voice, speed = Float(speed)
            // Kokoro can't read digits or your listed words as written; the screen keeps the original.
            let text = SpokenNumbers.expand(PronunciationStore.shared.apply(sentences[i].text))
            queue.async { [weak self] in
                guard let self = self else { return }
                guard self.isWanted(i, generation: gen) else {
                    // Skipped past or replaced before its turn: don't make the next sentence wait.
                    DispatchQueue.main.async {
                        guard gen == self.generation else { return }
                        self.requested.remove(i)
                        if self.waitingFor == i { self.requestAhead(from: i) } // skipped back to it meanwhile
                    }
                    return
                }
                let result: Result<[Float], Error> = Result { try self.loadedModel().synthesize(text, voice: voice, speed: speed) }
                DispatchQueue.main.async { self.received(result, index: i, generation: gen) }
            }
        }
    }

    private func received(_ result: Result<[Float], Error>, index: Int, generation gen: Int) {
        guard gen == generation else { return } // playback moved on
        switch result {
        case .success(let samples):
            let duration = Double(samples.count) / Double(KokoroVoices.sampleRate)
            clips[index] = Clip(samples: samples, duration: duration)
        case .failure(let error):
            NSLog("PromptBack Kokoro error: \(error.localizedDescription)")
            if index == waitingFor, clips.isEmpty, playingIndex == nil {
                // Nothing has played yet, so treat it as Kokoro not working.
                onFailure?("Kokoro couldn't speak: \(error.localizedDescription).")
                return
            }
            clips[index] = Clip(samples: nil, duration: 0) // skip this sentence
        }
        if waitingFor == index { playClip(index) }
    }

    private func playClip(_ index: Int) {
        waitingFor = nil
        guard let clip = clips[index] else { waitingFor = index; return }
        let volume = Settings.shared.volume
        guard let samples = clip.samples,
              let p = try? AVAudioPlayer(data: Self.wav(Loudness.boost(samples, gain: Float(max(volume, 1))),
                                                        sampleRate: KokoroVoices.sampleRate))
        else { return advance(after: index) }
        p.volume = Float(min(volume, 1))
        player = p
        p.delegate = self
        playingIndex = index
        setWanted(from: index)
        wordRanges = WordTiming.wordRanges(sentences[index].text)
        wordStarts = WordTiming.estimatedStarts(wordRanges: wordRanges, duration: clip.duration)
        lastWord = -1
        if !silent { delegate?.speechDidStartSentence(index) }
        requestAhead(from: index + 1)
        if !paused { p.play() }
        startTimer()
    }

    private func advance(after index: Int) {
        // Keep the last few sentences so skipping back is instant.
        for k in clips.keys where k < index - 3 {
            clips[k] = nil
            requested.remove(k)
        }
        let next = index + 1
        guard next < sentences.count else {
            playingIndex = nil
            stopTimer()
            if !silent { delegate?.speechDidFinishAll() }
            return
        }
        if clips[next] != nil { playClip(next) } else { waitingFor = next; requestAhead(from: next) }
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        guard p === player, let i = playingIndex else { return }
        advance(after: i)
    }

    func pause() {
        paused = true
        player?.pause()
    }

    func resume() {
        paused = false
        if let p = player, playingIndex != nil, !p.isPlaying { p.play() }
    }

    func stop() {
        stopPlayback(keepClips: false)
        generation += 1
        clips = [:]
        requested = []
        setWanted(from: 0)
    }

    private func stopPlayback(keepClips: Bool) {
        player?.stop()
        player = nil
        stopTimer()
        playingIndex = nil
        waitingFor = nil
        if !keepClips { clips = [:] }
    }

    // MARK: read-along

    private func startTimer() {
        stopTimer()
        guard !silent else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard let p = player, let i = playingIndex, !wordStarts.isEmpty else { return }
        guard let w = wordStarts.lastIndex(where: { $0 <= p.currentTime }), w != lastWord else { return }
        lastWord = w
        let local = wordRanges[w]
        delegate?.speechWillSpeakWord(NSRange(location: sentences[i].range.location + local.location, length: local.length))
    }

    func shutdown() { stop() }

    /// Forgets generated audio, so the next play regenerates it (after a pronunciation fix).
    func discardClips() {
        generation += 1
        clips = [:]
        requested = []
    }

    /// Turning down applies at once; a boost above 100% applies from the next sentence.
    func volumeChanged() { player?.volume = Float(min(Settings.shared.volume, 1)) }

    // MARK: audio

    /// 16-bit mono WAV in memory, so AVAudioPlayer can play it and report its position.
    static func wav(_ samples: [Float], sampleRate: Int) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(sampleRate)); put(UInt32(sampleRate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for s in samples { put(Int16(max(-1, min(1, s)) * 32767)) }
        return data
    }
}
