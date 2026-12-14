import AppKit
import Foundation
import AVFoundation

/// The appearance preference for PromptBack windows.
enum Theme: String, CaseIterable, Identifiable {
    case light, dark, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "Follow system"
        }
    }

    /// Applies to every PromptBack window. The design's colors have light and dark versions.
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// User settings plus the local files the Claude Code hook reads (port and token).
final class Settings: ObservableObject {
    static let shared = Settings()
    static let defaultPort: UInt16 = 47823

    private let d = UserDefaults.standard

    @Published var voiceId: String { didSet { d.set(voiceId, forKey: "voiceId") } }
    /// Playback speed multiplier, 1.0 to 2.0.
    @Published var speed: Double { didSet { d.set(speed, forKey: "speed") } }
    /// PromptBack's own volume, 0 to 2 (200%), next to other audio like music. Above 1 the
    /// voice is amplified; the Mac's master volume still applies on top.
    @Published var volume: Double { didSet { d.set(volume, forKey: "volume") } }
    /// Mark every new session for a ding, not only ones you mark.
    @Published var watchAllNew: Bool { didSet { d.set(watchAllNew, forKey: "watchAllNew") } }
    /// Bring the session's app forward when you press Play on it.
    @Published var openSessionOnPlay: Bool { didSet { d.set(openSessionOnPlay, forKey: "openSessionOnPlay") } }
    /// Pause when any app starts using the microphone (Wispr Flow, calls).
    @Published var pauseOnMic: Bool { didSet { d.set(pauseOnMic, forKey: "pauseOnMic") } }
    /// The player folded into a single bar.
    @Published var playerCollapsed: Bool { didSet { d.set(playerCollapsed, forKey: "playerCollapsed") } }
    /// The hub window folded into a single bar.
    @Published var hubCollapsed: Bool { didSet { d.set(hubCollapsed, forKey: "hubCollapsed") } }
    @Published var playDing: Bool { didSet { d.set(playDing, forKey: "playDing") } }
    @Published var theme: Theme {
        didSet {
            d.set(theme.rawValue, forKey: "theme")
            theme.apply()
        }
    }

    let port: UInt16 = Settings.defaultPort
    private(set) var token: String = ""

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PromptBack", isDirectory: true)
    }

    private init() {
        voiceId = d.string(forKey: "voiceId") ?? Settings.preferredDefaultVoice()
        speed = d.object(forKey: "speed") as? Double ?? 1.0
        volume = d.object(forKey: "volume") as? Double ?? 1.0
        watchAllNew = d.object(forKey: "watchAllNew") as? Bool ?? false
        openSessionOnPlay = d.object(forKey: "openSessionOnPlay") as? Bool ?? true
        pauseOnMic = d.object(forKey: "pauseOnMic") as? Bool ?? true
        playerCollapsed = d.object(forKey: "playerCollapsed") as? Bool ?? true // windows start as bars
        hubCollapsed = d.object(forKey: "hubCollapsed") as? Bool ?? true
        playDing = d.object(forKey: "playDing") as? Bool ?? true
        theme = Theme(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        prepareHookFiles()
        // Kokoro voices are the only ones offered; Apple's are a hidden fallback.
        if !voiceId.hasPrefix(KokoroEngine.voicePrefix) {
            voiceId = Settings.defaultKokoroVoice
            d.set(voiceId, forKey: "voiceId") // didSet doesn't run inside init
        }
    }

    /// Writes the port and a random token for the hook. Files are readable only by this user.
    private func prepareHookFiles() {
        let fm = FileManager.default
        let dir = Settings.supportDir
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let tokenURL = dir.appendingPathComponent("token")
        if let existing = try? String(contentsOf: tokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), existing.count >= 32 {
            token = existing
        } else {
            var bytes = [UInt8](repeating: 0, count: 24)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            token = bytes.map { String(format: "%02x", $0) }.joined()
            write(token, to: tokenURL)
        }
        // curl reads this with -H @file, so the token never appears in a process list.
        write("X-PromptBack-Token: \(token)\n", to: dir.appendingPathComponent("token.header"))
        write("\(port)\n", to: dir.appendingPathComponent("port"))
    }

    private func write(_ s: String, to url: URL) {
        try? s.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// English voices, best quality first. Premium and Enhanced voices are free downloads in
    /// System Settings > Accessibility > Spoken Content > System voice > Manage voices.
    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        let novelty: Set<String> = ["Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos", "Good News",
                                    "Jester", "Junior", "Organ", "Superstar", "Trinoids", "Whisper", "Wobble", "Zarvox",
                                    "Fred", "Ralph", "Kathy"]
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !novelty.contains($0.name) && !$0.identifier.contains("eloquence") }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                if a.language != b.language { return a.language < b.language }
                return a.name < b.name
            }
    }

    static let defaultKokoroVoice = KokoroEngine.voicePrefix + "bf_emma"

    static func preferredDefaultVoice() -> String {
        defaultKokoroVoice // until Kokoro is downloaded, playback falls back to bestAppleVoice()
    }

    static func bestAppleVoice() -> String {
        let preferred = ["com.apple.voice.premium.en-GB.Serena", "com.apple.voice.premium.en-US.Ava",
                         "com.apple.voice.enhanced.en-GB.Serena", "com.apple.voice.enhanced.en-GB.Kate"]
        let installed = Set(AVSpeechSynthesisVoice.speechVoices().map(\.identifier))
        if let hit = preferred.first(where: installed.contains) { return hit }
        return englishVoices().first?.identifier ?? ""
    }

    static func displayName(_ v: AVSpeechSynthesisVoice) -> String {
        let accent: String
        switch v.language {
        case "en-GB": accent = "British"
        case "en-US": accent = "American"
        case "en-AU": accent = "Australian"
        case "en-IE": accent = "Irish"
        case "en-IN": accent = "Indian"
        case "en-ZA": accent = "South African"
        default: accent = v.language
        }
        return "\(v.name), \(accent)" // Apple already appends (Premium) or (Enhanced) to the name
    }
}
