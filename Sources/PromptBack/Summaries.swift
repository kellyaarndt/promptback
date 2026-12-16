import Foundation
import PromptBackCore
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

private typealias Design = PromptBackDesign

/// A short TL;DR of a reply and whether it's worth hearing in full.
struct ReplySummaryResult: Codable, Equatable {
    var points: [String]
    var worthListening: Bool
    var reason: String
    /// Set on a quick summary (opening lines, no model), saying why there's no written one.
    var note: String? = nil

    /// Each section's opening line and the question check, for when the model can't run.
    static func quick(_ reply: String, note: String) -> ReplySummaryResult {
        let q = QuickSummary.make(reply)
        return ReplySummaryResult(points: q.points, worthListening: q.worthListening, reason: q.reason, note: note)
    }
}

/// Summaries written on this Mac by Apple's on-device model (Apple Intelligence), so
/// replies never leave the computer. Kept per reply in summaries.json; a new reply
/// gets a new summary. Jobs run one at a time.
final class SummaryStore: ObservableObject {
    enum State: Equatable {
        case working
        case ready(ReplySummaryResult)
        case failed(String)
    }

    static let shared = SummaryStore()
    @Published private(set) var states: [String: State] = [:] // by reply key

    private let fileURL = Settings.supportDir.appendingPathComponent("summaries.json")
    private var saved: [String: ReplySummaryResult] = [:]
    private var order: [String] = []        // oldest first, to cap the file
    private var queue: [(key: String, title: String, prompt: String, reply: String, assistant: String)] = []
    private var running = false

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let file = try? JSONDecoder().decode([String: ReplySummaryResult].self, from: data) {
            saved = file
            order = Array(file.keys)
            states = file.mapValues { .ready($0) }
        }
    }

    /// Why summaries can't run here, or nil when they can.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to get summaries."
            case .unavailable(.modelNotReady): return "Apple Intelligence is still downloading. Try again in a few minutes."
            case .unavailable(.deviceNotEligible): return "This Mac can't run Apple Intelligence, which writes the summaries."
            case .unavailable: return "Apple Intelligence isn't available right now."
            }
        }
        #endif
        return "Summaries need macOS 26 or later, with Apple Intelligence."
    }

    func state(for key: String?) -> State? { key.flatMap { states[$0] } }

    /// Starts a summary unless one exists or is on its way. `prompt` is what you asked, for context.
    /// `assistant` is who wrote the reply: Claude, or Codex.
    func request(key: String, title: String, prompt: String, reply: String, assistant: String = "Claude") {
        if case .ready(let s) = states[key] {
            // Summaries saved before the question check get it now.
            let checked = Self.applyingCheck(s, reply: reply, assistant: assistant)
            if checked != s { states[key] = .ready(checked); remember(key, checked) }
            return
        }
        if states[key] == .working { return }
        if let reason = Self.unavailableReason {
            // Not saved, so a written summary replaces it once Apple Intelligence is on.
            states[key] = .ready(.quick(reply, note: "Opening lines only. \(reason)"))
            return
        }
        states[key] = .working
        queue.append((key, title, prompt, reply, assistant))
        runNext()
    }

    private func runNext() {
        guard !running, !queue.isEmpty else { return }
        running = true
        let job = queue.removeFirst()
        Task {
            var attempt: Result<ReplySummaryResult, Error> = .failure(CancellationError())
            // The model fails now and then on input it handles fine a moment later.
            for _ in 0..<2 {
                attempt = await Self.generate(title: job.title, prompt: job.prompt, reply: job.reply, assistant: job.assistant)
                    .map { Self.applyingCheck($0, reply: job.reply, assistant: job.assistant) }
                if case .success = attempt { break }
            }
            let result = attempt
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                switch result {
                case .success(let s):
                    self.states[job.key] = .ready(s)
                    self.remember(job.key, s)
                case .failure(let e):
                    NSLog("PromptBack summary failed: \(e)")
                    self.states[job.key] = .ready(.quick(job.reply,
                        note: "Opening lines only: the on-device model couldn't summarize this reply."))
                }
                self.running = false
                self.runNext()
            }
        }
    }

    func retry(key: String, title: String, prompt: String, reply: String, assistant: String = "Claude") {
        states[key] = nil
        request(key: key, title: title, prompt: prompt, reply: reply, assistant: assistant)
    }

    private func remember(_ key: String, _ s: ReplySummaryResult) {
        saved[key] = s
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > 300 { saved[order.removeFirst()] = nil }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// The model can call a reply skippable even when it asks you something; a reply that
    /// asks is always worth a listen.
    static func applyingCheck(_ s: ReplySummaryResult, reply: String, assistant: String = "Claude") -> ReplySummaryResult {
        guard !s.worthListening, let why = ListenCheck.reason(reply, assistant: assistant) else { return s }
        return ReplySummaryResult(points: s.points, worthListening: true, reason: why)
    }

    /// The model reads a few thousand words at most, so long replies keep their opening
    /// and their ending, where the decisions usually are.
    static func trimmed(_ reply: String) -> String {
        let text = SpeechText.clean(reply)
        guard text.count > 6000 else { return text }
        return String(text.prefix(4500)) + "\n[...]\n" + String(text.suffix(1500))
    }

    private static func generate(title: String, prompt: String, reply: String, assistant: String) async -> Result<ReplySummaryResult, Error> {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: """
                    You summarize a reply from \(assistant), an AI assistant, for the person who asked for \
                    the work, so they can decide whether to listen to the full reply. Be specific: keep \
                    names, numbers and decisions. Call the reader "you" and the assistant "\(assistant)". \
                    Never invent facts that aren't in the reply. Most replies that only report finished \
                    work aren't worth a full listen.
                    """)
                var input = "Session: \(title)\n"
                if !prompt.isEmpty { input += "What you asked: \(prompt)\n" }
                input += "\n\(assistant)'s reply:\n\(trimmed(reply))"
                let r = try await session.respond(to: input, generating: GeneratedSummary.self)
                return .success(ReplySummaryResult(points: r.content.points, worthListening: r.content.worthListening,
                                                   reason: r.content.reason))
            } catch {
                return .failure(error)
            }
        }
        #endif
        return .failure(CocoaError(.featureUnsupported))
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct GeneratedSummary {
    @Guide(description: "3 to 5 short points, each one sentence of at most 20 words, in plain language, covering what the assistant did or found and anything left for the reader to decide or do. Refer to the assistant by the name the instructions give, never I", .count(3...5))
    var points: [String]
    @Guide(description: "true only if the reply asks the reader a question, needs them to choose, approve or do something, or explains something too detailed for the points. false if it reports finished work the points already cover")
    var worthListening: Bool
    @Guide(description: "One short sentence on why to listen or skip")
    var reason: String
}
#endif

// MARK: views

/// A small toggle under a session's title: "Summary" opens the TL;DR, "Prompts" the chapters.
struct DetailToggle: View {
    let title: String
    let symbol: String
    @Binding var expanded: Bool
    var onOpen: () -> Void = {}

    var body: some View {
        Button {
            expanded.toggle()
            if expanded { onOpen() }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(Design.detail.weight(.semibold))
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Design.inset, in: Capsule())
            .overlay { Capsule().strokeBorder(Design.border) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Hide \(title.lowercased())" : "Show \(title.lowercased())")
    }
}

/// The TL;DR: 3 to 5 points and a listen-or-skip line.
struct SummaryPanel: View {
    let state: SummaryStore.State?
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xSmall) {
            switch state {
            case .ready(let s):
                if let note = s.note {
                    HStack(alignment: .firstTextBaseline) {
                        Text(note).font(Design.detail).italic().foregroundStyle(Design.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if SummaryStore.unavailableReason == nil {
                            Button("Try again", action: retry).controlSize(.small)
                        }
                    }
                }
                ForEach(Array(s.points.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(Design.muted)
                        Text(point).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: s.worthListening ? "headphones" : "forward.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text((s.worthListening ? "Worth a listen: " : "Safe to skip: ") + s.reason)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Design.detail.weight(.semibold))
                .foregroundStyle(s.worthListening ? Design.attention : Design.success)
                .padding(.top, 2)
            case .failed(let message):
                HStack {
                    Text(message).font(Design.detail).foregroundStyle(Design.muted)
                    Button("Retry", action: retry).controlSize(.small)
                }
            case .working, nil:
                HStack(spacing: Design.Space.small) {
                    ProgressView().controlSize(.small)
                    Text("Summarizing on this Mac…").font(Design.detail).foregroundStyle(Design.muted)
                }
            }
        }
        .padding(Design.Space.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Design.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Design.border).allowsHitTesting(false) }
    }
}
