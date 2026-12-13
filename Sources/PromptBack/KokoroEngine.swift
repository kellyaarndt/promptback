import Foundation
import AVFoundation
import PromptBackCore

/// Kokoro voices: natural-sounding speech generated on this Mac by a small Python helper
/// (kokoro/promptback_kokoro.py) that PromptBack runs as a child process. Text never leaves
/// the Mac. Sentences are generated a few ahead of playback, so the next one is usually
/// ready before the current one ends.
final class KokoroEngine: NSObject, SpeechEngine, AVAudioPlayerDelegate {
    static let voicePrefix = "kokoro:"

    weak var delegate: SpeechEngineDelegate?
    /// Called on the main thread when Kokoro can't speak, so the player can fall back.
    var onFailure: ((String) -> Void)?
    /// Voices the helper reported, once it has started.
    private(set) var voices: [String] = KokoroEngine.knownVoices
    var onVoices: (([String]) -> Void)?

    static let knownVoices = ["bf_alice", "bf_emma", "bf_isabella", "bf_lily", "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
                              "af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore", "af_nicole", "af_nova",
                              "af_river", "af_sarah", "af_sky", "am_adam", "am_echo", "am_eric", "am_liam", "am_michael", "am_onyx"]

    // MARK: install location

    static var dir: URL { Settings.supportDir.appendingPathComponent("kokoro", isDirectory: true) }
    private static var python: URL { dir.appendingPathComponent("venv/bin/python") }
    private static var script: URL { dir.appendingPathComponent("promptback_kokoro.py") }
    private static var models: URL { dir.appendingPathComponent("models", isDirectory: true) }
    private static var audioDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PromptBack/tts", isDirectory: true)
    }

    /// True when scripts/setup-kokoro.sh has run.
    static var isInstalled: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: python.path) && fm.fileExists(atPath: script.path)
            && fm.fileExists(atPath: models.appendingPathComponent("kokoro-v1.0.fp16.onnx").path)
            && fm.fileExists(atPath: models.appendingPathComponent("voices-v1.0.bin").path)
    }

    static func displayName(_ voice: String) -> String {
        let parts = voice.split(separator: "_", maxSplits: 1)
        guard parts.count == 2, let code = parts.first, code.count == 2 else { return voice }
        let accent = code.first == "b" ? "British" : "American"
        return "\(parts[1].capitalized), \(accent)"
    }

    // MARK: helper process

    private var process: Process?
    private var input: FileHandle?
    private var ready = false
    private var outgoing: [String] = []   // requests waiting for the helper to start
    private var lineBuffer = Data()

    /// Starts the helper early so the model is loaded before the first Play.
    func warmUp() { _ = ensureRunning() }

    private func ensureRunning() -> Bool {
        if let p = process, p.isRunning { return true }
        guard Self.isInstalled else { return false }
        try? FileManager.default.createDirectory(at: Self.audioDir, withIntermediateDirectories: true)

        let p = Process()
        p.executableURL = Self.python
        p.arguments = ["-I", Self.script.path, Self.models.path, Self.audioDir.path]
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        let logURL = Settings.supportDir.appendingPathComponent("kokoro.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        p.standardError = (try? FileHandle(forWritingTo: logURL)) ?? FileHandle.nullDevice

        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async { self?.receive(data) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.helperStopped() }
        }
        do { try p.run() } catch {
            onFailure?("Couldn't start Kokoro: \(error.localizedDescription)")
            return false
        }
        process = p
        input = stdin.fileHandleForWriting
        ready = false
        return true
    }

    private func helperStopped() {
        let wasNeeded = waitingFor != nil
        process = nil
        input = nil
        ready = false
        if wasNeeded {
            waitingFor = nil
            onFailure?("Kokoro stopped unexpectedly. See kokoro.log in PromptBack's support folder.")
        }
    }

    private func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let line = String(data: data, encoding: .utf8) else { return }
        if ready, let input = input {
            input.write(Data((line + "\n").utf8))
        } else {
            outgoing.append(line)
        }
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer[lineBuffer.startIndex..<nl]
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] { handle(obj) }
        }
    }

    private func handle(_ msg: [String: Any]) {
        if msg["ready"] as? Bool == true {
            ready = true
            if let v = msg["voices"] as? [String], !v.isEmpty { voices = v; onVoices?(v) }
            let pending = outgoing
            outgoing.removeAll()
            pending.forEach { input?.write(Data(($0 + "\n").utf8)) }
            return
        }
        guard let id = msg["id"] as? Int, let job = jobs.removeValue(forKey: id) else { return }
        if let path = msg["path"] as? String, job.generation != generation {
            try? FileManager.default.removeItem(atPath: path) // stale: playback moved on
            return
        }
        guard job.generation == generation else { return }

        if let path = msg["path"] as? String {
            let spoken = (msg["words"] as? [[Double]] ?? []).compactMap { $0.count == 2 ? (start: $0[0], end: $0[1]) : nil }
            clips[job.index] = Clip(url: URL(fileURLWithPath: path), spoken: spoken)
        } else {
            clips[job.index] = Clip(url: nil, spoken: []) // failed sentence: skip it
            NSLog("PromptBack Kokoro error: \(msg["error"] ?? "unknown")")
        }
        if waitingFor == job.index { playClip(job.index) }
    }

    // MARK: playback

    private struct Clip { let url: URL?; let spoken: [(start: Double, end: Double)] }
    private struct Job { let generation: Int; let index: Int }

    private var generation = 0
    private var nextId = 1
    private var jobs: [Int: Job] = [:]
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
        stopPlayback()
        generation += 1
        self.sentences = sentences
        self.voice = voiceId.hasPrefix(Self.voicePrefix) ? String(voiceId.dropFirst(Self.voicePrefix.count)) : voiceId
        self.speed = speed
        self.silent = silent
        paused = false
        clips = [:]
        requested = []
        guard index < sentences.count else { if !silent { delegate?.speechDidFinishAll() }; return }
        guard ensureRunning() else { onFailure?("Kokoro isn't set up. Run scripts/setup-kokoro.sh."); return }
        waitingFor = index
        requestAhead(from: index)
    }

    private func requestAhead(from index: Int) {
        for i in index..<min(index + lookahead, sentences.count) where !requested.contains(i) {
            requested.insert(i)
            let id = nextId
            nextId += 1
            jobs[id] = Job(generation: generation, index: i)
            send(["id": id, "text": sentences[i].text, "voice": voice, "speed": speed])
        }
    }

    private func playClip(_ index: Int) {
        waitingFor = nil
        guard let clip = clips[index] else { waitingFor = index; return }
        guard let url = clip.url, let p = try? AVAudioPlayer(contentsOf: url) else { return advance(after: index) }
        player = p
        p.delegate = self
        playingIndex = index
        wordRanges = WordTiming.wordRanges(sentences[index].text)
        wordStarts = WordTiming.starts(wordRanges: wordRanges, spoken: clip.spoken)
        lastWord = -1
        if !silent { delegate?.speechDidStartSentence(index) }
        requestAhead(from: index + 1)
        if !paused { p.play() }
        startTimer()
    }

    private func advance(after index: Int) {
        if let url = clips[index]?.url { try? FileManager.default.removeItem(at: url) }
        clips[index] = nil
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

    func stop() { stopPlayback(); generation += 1 }

    private func stopPlayback() {
        player?.stop()
        player = nil
        stopTimer()
        playingIndex = nil
        waitingFor = nil
        for clip in clips.values { if let u = clip.url { try? FileManager.default.removeItem(at: u) } }
        clips = [:]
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
        let t = p.currentTime
        guard let w = wordStarts.lastIndex(where: { $0 <= t }), w != lastWord else { return }
        lastWord = w
        let local = wordRanges[w]
        delegate?.speechWillSpeakWord(NSRange(location: sentences[i].range.location + local.location, length: local.length))
    }

    func shutdown() {
        stop()
        process?.terminate()
    }
}
