import CoreML
import Foundation

// Added by PromptBack (not part of speech-swift).

/// Kokoro loaded from a folder of model files, with American and British pronunciation
/// sharing one CoreML network so both accents cost one model in memory.
public final class KokoroVoices {
    private let directory: URL
    private let network: KokoroNetwork
    private let embeddings: [String: [Float]]
    // Each accent's pronunciation dictionaries are large in memory, so they load on first use.
    private var american: KokoroTTSModel?
    private var british: KokoroTTSModel?
    private let lock = NSLock()

    public var voices: [String] { embeddings.keys.sorted() }
    public static let sampleRate = KokoroTTSModel.outputSampleRate

    /// `directory` holds kokoro_5s.mlmodelc, G2PEncoder/Decoder.mlmodelc, vocab_index.json,
    /// g2p_vocab.json, us_gold/us_silver.json, gb_gold/gb_silver.json and voices/*.json.
    public init(directory: URL, computeUnits: MLComputeUnits = .all) throws {
        self.directory = directory
        network = try KokoroNetwork(directory: directory, computeUnits: computeUnits)

        var found: [String: [Float]] = [:]
        let voicesDir = directory.appendingPathComponent("voices")
        for file in (try? FileManager.default.contentsOfDirectory(at: voicesDir, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "json" {
            if let e = try? KokoroTTSModel.loadVoiceEmbedding(from: file, styleDim: KokoroConfig.default.styleDim), !e.isEmpty {
                found[file.deletingPathExtension().lastPathComponent] = e
            }
        }
        guard !found.isEmpty else {
            throw AudioModelError.modelLoadFailed(modelId: directory.path, reason: "no voices found")
        }
        embeddings = found
    }

    private func model(forVoice voice: String) throws -> KokoroTTSModel {
        lock.lock(); defer { lock.unlock() }
        let isBritish = voice.hasPrefix("b")
        if isBritish, let m = british { return m }
        if !isBritish, let m = american { return m }

        let p = try KokoroPhonemizer.loadVocab(from: directory.appendingPathComponent("vocab_index.json"))
        try p.loadDictionaries(from: directory, british: isBritish)
        let enc = directory.appendingPathComponent("G2PEncoder.mlmodelc", isDirectory: true)
        let dec = directory.appendingPathComponent("G2PDecoder.mlmodelc", isDirectory: true)
        if FileManager.default.fileExists(atPath: enc.path), FileManager.default.fileExists(atPath: dec.path) {
            try p.loadG2PModels(encoderURL: enc, decoderURL: dec, vocabURL: directory.appendingPathComponent("g2p_vocab.json"))
        }
        let m = KokoroTTSModel(config: .default, network: network, phonemizer: p, voiceEmbeddings: embeddings)
        if isBritish { british = m } else { american = m }
        return m
    }

    /// Loads the accent for `voice` and runs one short sentence, so the first real
    /// sentence doesn't pay the setup cost.
    public func warmUp(voice: String) throws {
        _ = try synthesize("Hello.", voice: voice, speed: 1.0)
    }

    /// Audio samples (mono, `sampleRate` Hz) for `text`. British voices (bf_, bm_) use
    /// British pronunciation; the rest use American.
    public func synthesize(_ text: String, voice: String, speed: Float) throws -> [Float] {
        try model(forVoice: voice).synthesize(text: text, voice: voice, language: "en", speed: speed)
    }

    /// The phonemes Kokoro will speak for `text` with `voice`'s accent, for checking pronunciation.
    public func phonemes(_ text: String, voice: String) throws -> String {
        try model(forVoice: voice).phonemizer.textToPhonemes(text)
    }
}
