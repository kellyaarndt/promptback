import Foundation
import PromptBackCore

/// The user's pronunciation list, saved in UserDefaults as JSON. Natural voices read each
/// sentence through it; the text on screen stays as written.
final class PronunciationStore: ObservableObject {
    static let shared = PronunciationStore()
    private static let key = "pronunciations"
    /// Kokoro's guess for the app's own name is garbled, so new installs start with a fix.
    static let starter = [Pronunciation(word: "PromptBack", sayAs: "Prompt Back")]

    @Published var entries: [Pronunciation] { didSet { save() } }

    private init() {
        if let json = UserDefaults.standard.string(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Pronunciation].self, from: Data(json.utf8)) {
            entries = saved
        } else {
            entries = Self.starter
        }
    }

    func apply(_ text: String) -> String { Pronunciation.apply(entries, to: text) }

    func add() { entries.append(Pronunciation(word: "", sayAs: "")) }

    func remove(_ id: UUID) { entries.removeAll { $0.id == id } }

    /// Adds a word, or changes how an existing one is said (matching ignores capitals).
    func set(_ word: String, sayAs: String) {
        if let i = entries.firstIndex(where: { $0.word.caseInsensitiveCompare(word) == .orderedSame }) {
            entries[i].sayAs = sayAs
        } else {
            entries.append(Pronunciation(word: word, sayAs: sayAs))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}
