import Foundation
import AVFoundation
import PromptBackCore

protocol SpeechEngineDelegate: AnyObject {
    func speechDidStartSentence(_ index: Int)
    /// `range` is in the full text, for word-level highlighting.
    func speechWillSpeakWord(_ range: NSRange)
    func speechDidFinishAll()
}

/// Every voice provider implements this. Cloud voices (ElevenLabs, Google) slot in later
/// behind the same interface; they must report word or sentence timing for read-along.
protocol SpeechEngine: AnyObject {
    var delegate: SpeechEngineDelegate? { get set }
    func speak(_ sentences: [Sentence], from index: Int, voiceId: String, speed: Double)
    func pause()
    func resume()
    func stop()
    func sample(_ text: String, voiceId: String, speed: Double)
}

/// Apple's on-device voices. Free, offline, and text never leaves the Mac.
final class AppleSpeechEngine: NSObject, SpeechEngine, AVSpeechSynthesizerDelegate {
    weak var delegate: SpeechEngineDelegate?

    private let synth = AVSpeechSynthesizer()
    private var utteranceIndex: [ObjectIdentifier: Int] = [:]
    private var sentences: [Sentence] = []
    private var lastIndex = -1

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Maps the 1x to 2x speed control onto AVSpeechUtterance's rate scale, where 0.5 is
    /// normal. The scale is not linear in words per minute; tune these after listening.
    static func rate(for speed: Double) -> Float {
        let clamped = min(max(speed, 1.0), 2.0)
        let normal = Double(AVSpeechUtteranceDefaultSpeechRate) // 0.5
        let atDouble = 0.75
        return Float(normal + (clamped - 1.0) * (atDouble - normal))
    }

    func speak(_ sentences: [Sentence], from index: Int, voiceId: String, speed: Double) {
        stopSilently()
        self.sentences = sentences
        guard index < sentences.count else { delegate?.speechDidFinishAll(); return }
        let voice = AVSpeechSynthesisVoice(identifier: voiceId)
        let rate = Self.rate(for: speed)
        lastIndex = sentences.count - 1
        for i in index..<sentences.count {
            let u = AVSpeechUtterance(string: sentences[i].text)
            u.voice = voice
            u.rate = rate
            u.volume = Float(min(Settings.shared.volume, 1)) // Apple voices can't be boosted
            u.postUtteranceDelay = 0.05
            utteranceIndex[ObjectIdentifier(u)] = i
            synth.speak(u)
        }
    }

    func sample(_ text: String, voiceId: String, speed: Double) {
        stopSilently()
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(identifier: voiceId)
        u.rate = Self.rate(for: speed)
        u.volume = Float(min(Settings.shared.volume, 1))
        synth.speak(u)
    }

    func pause() { synth.pauseSpeaking(at: .word) }
    func resume() { synth.continueSpeaking() }
    func stop() { stopSilently() }

    private func stopSilently() {
        utteranceIndex.removeAll() // stale callbacks are ignored once their utterance is unknown
        synth.stopSpeaking(at: .immediate)
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard let i = utteranceIndex[ObjectIdentifier(utterance)] else { return }
        DispatchQueue.main.async { self.delegate?.speechDidStartSentence(i) }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        guard let i = utteranceIndex[ObjectIdentifier(utterance)], i < sentences.count else { return }
        let base = sentences[i].range.location
        let full = NSRange(location: base + range.location, length: range.length)
        DispatchQueue.main.async { self.delegate?.speechWillSpeakWord(full) }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        guard let i = utteranceIndex[key] else { return }
        utteranceIndex[key] = nil
        if i == lastIndex {
            DispatchQueue.main.async { self.delegate?.speechDidFinishAll() }
        }
    }
}
