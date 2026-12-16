import Foundation
import PromptBackCore

// Run with: swift run promptback-selftest
// Plain assertions so the checks run with only the Command Line Tools installed.

var failures = 0
var passes = 0

func check(_ name: String, _ actual: String, _ expected: String) {
    if actual == expected { passes += 1; return }
    failures += 1
    print("FAIL \(name)\n  expected: \(expected.debugDescription)\n  actual:   \(actual.debugDescription)")
}

func check(_ name: String, _ condition: Bool) {
    if condition { passes += 1; return }
    failures += 1
    print("FAIL \(name)")
}

// MARK: text cleanup

check("bold and inline code",
      SpeechText.clean("Run **this** with `npm test` now."),
      "Run this with npm test now.")

check("links keep their text, URLs drop",
      SpeechText.clean("See [the docs](https://example.com/a) or https://example.com/b for more."),
      "See the docs or for more.")

check("headings and bullets get full stops",
      SpeechText.clean("## Next steps\n- Ship the build\n- Tell the team"),
      "Next steps.\nShip the build.\nTell the team.")

check("numbered list",
      SpeechText.clean("1. First thing\n2) Second thing!"),
      "First thing.\nSecond thing!")

check("code block skipped",
      SpeechText.clean("Before.\n\n```swift\nlet x = 1\n```\n\nAfter."),
      "Before.\n\nCode block skipped.\n\nAfter.")

check("table summarized",
      SpeechText.clean("| Voice | Cost |\n|---|---|\n| Serena | Free |\n| Ava | Free |"),
      "Table with 2 rows. Columns: Voice, Cost.")

check("arrows read as to",
      SpeechText.clean("Signal → insight → action"),
      "Signal to insight to action")

check("snake_case is not italic",
      SpeechText.clean("The field last_assistant_message is set."),
      "The field last_assistant_message is set.")

check("horizontal rule and quote",
      SpeechText.clean("> Quoted line\n\n---\n\nDone."),
      "Quoted line\n\nDone.")

// MARK: sentences

let text = "First sentence. Second one!\nA bullet line."
let sentences = SentenceSplitter.split(text)
check("sentence count", sentences.count == 3)
if sentences.count == 3 {
    check("sentence 2 text", sentences[1].text, "Second one!")
    check("sentence 3 range", (text as NSString).substring(with: sentences[2].range), "A bullet line.")
}
check("index containing", SentenceSplitter.index(containing: 20, in: sentences) == 1)

// MARK: sections

let sectioned = SpeechText.cleanStructured("Intro line.\n\n## First\nOne. Two.\n\n## Second\n- Three\n- Four")
check("heading-free text", sectioned.text, "Intro line.\n\nFirst.\nOne. Two.\n\nSecond.\nThree.\nFour.")
let secSentences = SentenceSplitter.split(sectioned.text)
check("sections by heading", Sections.starts(text: sectioned.text, headingOffsets: sectioned.headingOffsets, sentences: secSentences) == [0, 1, 4])
let blocks = SpeechText.cleanStructured("Para one. Still one.\n\nPara two.\n\n- a\n- b")
let blockSentences = SentenceSplitter.split(blocks.text)
check("sections by block", Sections.starts(text: blocks.text, headingOffsets: blocks.headingOffsets, sentences: blockSentences) == [0, 2, 3])

// MARK: word timing

let wr = WordTiming.wordRanges("Reads the final answer.")
check("word ranges", wr.count == 4)
check("timing one to one", WordTiming.starts(wordRanges: wr, spoken: [(0.1, 0.3), (0.35, 0.5), (0.55, 0.9), (0.95, 1.4)]) == [0.1, 0.35, 0.55, 0.95])
let mismatch = WordTiming.starts(wordRanges: WordTiming.wordRanges("All 26 tests pass."), spoken: [(0.0, 0.2), (0.25, 0.5), (0.55, 0.7), (0.75, 1.0), (1.05, 1.3)])
check("timing mismatch keeps order", mismatch.count == 4 && mismatch == mismatch.sorted() && mismatch.first == 0.0)

let est = WordTiming.estimatedStarts(wordRanges: WordTiming.wordRanges("A longer word here."), duration: 2.0)
check("estimated timing", est.count == 4 && est == est.sorted() && est.first! < 0.2 && est.last! < 2.0)

// MARK: sessions

check("listen tag", SessionRules.wantsListen("fix the build #listen"))
check("no listen tag", !SessionRules.wantsListen("use #listener pattern"))
check("title from prompt", SessionRules.title(sessionTitle: nil, prompt: "Refactor the auth flow #listen\nmore", cwd: "/x/y"), "Refactor the auth flow")
check("title drops #listen cleanly", SessionRules.title(sessionTitle: nil, prompt: "End-to-end test #listen. Reply now", cwd: nil), "End-to-end test. Reply now")
check("title skips tagged blocks", SessionRules.title(sessionTitle: nil, prompt: "<system-reminder>\nnote\n</system-reminder>\nFix the login bug", cwd: nil), "Fix the login bug")
check("title from cwd", SessionRules.title(sessionTitle: nil, prompt: nil, cwd: "/Users/a/Projects/promptback"), "promptback")
check("host desktop", SessionHost.from(entrypoint: "claude-desktop", termProgram: nil) == .claudeDesktop)
check("host vscode terminal", SessionHost.from(entrypoint: "cli", termProgram: "vscode") == .vscode)
check("host terminal", SessionHost.from(entrypoint: "cli", termProgram: "Apple_Terminal") == .terminal)

let stopJSON = #"{"session_id":"abc","hook_event_name":"Stop","cwd":"/tmp","stop_hook_active":false,"last_assistant_message":"Done. **All** good."}"#
if let p = try? JSONDecoder().decode(HookPayload.self, from: Data(stopJSON.utf8)) {
    check("payload event", p.hookEventName, "Stop")
    check("payload reply", p.lastAssistantMessage ?? "", "Done. **All** good.")
} else {
    check("payload decodes", false)
}

// MARK: pronunciation

let words = [Pronunciation(word: "PromptBack", sayAs: "Prompt Back"), Pronunciation(word: "KelOS", sayAs: "Kell oh ess")]
check("pronunciation swaps whole words", Pronunciation.apply(words, to: "KelOS runs promptback's tests."), "Kell oh ess runs Prompt Back's tests.")
check("pronunciation skips longer words", Pronunciation.apply(words, to: "KelOSX and PromptBacker"), "KelOSX and PromptBacker")
check("pronunciation ignores blanks", Pronunciation.apply([Pronunciation(word: " ", sayAs: "x")], to: "same"), "same")

// MARK: spoken numbers

let sn = SpokenNumbers.expand
check("numbers plain", sn("All 47 tests pass."), "All forty seven tests pass.")
check("numbers money scale", sn("It costs $1.2M."), "It costs one point two million dollars.")
check("numbers money k", sn("Budget is $35k."), "Budget is thirty five thousand dollars.")
check("numbers cents", sn("Pay $5.99 now"), "Pay five dollars and ninety nine cents now")
check("numbers percent", sn("25% more"), "twenty five percent more")
check("numbers times", sn("3.5x faster"), "three point five times faster")
check("numbers year", sn("in 2026, and 1999"), "in twenty twenty six, and nineteen ninety nine")
check("numbers 2005", sn("since 2005"), "since two thousand five")
check("numbers iso date", sn("on 2026-12-14."), "on December fourteenth, twenty twenty six.")
check("numbers thousands", sn("1,500 rows"), "one thousand five hundred rows")
check("numbers version", sn("version 1.0.3"), "version one point zero point three")
check("numbers range", sn("2-3 days"), "two to three days")
check("numbers ordinal", sn("the 21st and 3rd"), "the twenty first and third")
check("numbers time", sn("at 7:59am and 10:00"), "at seven fifty nine A M and ten o'clock")
check("numbers stuck to letters", sn("an M1 Pro"), "an M one Pro")
check("numbers left alone", sn("no digits here"), "no digits here")

// MARK: transcript replies

let transcript = [
    #"{"type":"user","message":{"role":"user","content":"first prompt"}}"#,
    #"{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"Working on it."},{"type":"tool_use","name":"Bash"}]}}"#,
    #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#,
    #"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"First answer, "}]}}"#,
    #"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"continued."}]}}"#,
    #"{"type":"assistant","isSidechain":true,"message":{"id":"s1","content":[{"type":"text","text":"sub-agent chatter"}]}}"#,
    #"{"type":"queue-operation","operation":"enqueue"}"#,
    #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"<system-reminder>ignore me</system-reminder>second\n  prompt"}]}}"#,
    #"{"type":"assistant","timestamp":"2026-12-14T15:04:05.123Z","message":{"id":"m3","content":[{"type":"text","text":"Second answer."}]}}"#,
    #"{"type":"user","isMeta":true,"message":{"role":"user","content":"meta note"}}"#,
    #"{"type":"user","message":{"role":"user","content":"interrupted prompt"}}"#,
].joined(separator: "\n")
check("transcript final replies", TranscriptReplies.finalReplies(jsonl: transcript) == ["First answer, continued.", "Second answer."])
var dated = TranscriptReplies(); dated.feed(Data((transcript + "\n").utf8))
let expected = ISO8601DateFormatter().date(from: "2026-12-14T15:04:05Z")!.addingTimeInterval(0.123)
check("transcript reply time", abs((dated.finalReplies.last?.date ?? .distantPast).timeIntervalSince(expected)) < 0.01
      && dated.finalReplies.first?.date == nil)
check("transcript prompts", dated.finalReplies.map(\.prompt) == ["first prompt", "second prompt"])

// MARK: loudness

let quiet: [Float] = [0.1, -0.2, 0.3]
check("boost scales quiet samples", Loudness.boost(quiet, gain: 2) == [0.2, -0.4, 0.6])
let loud = Loudness.boost([0.7, -0.9, 0.95], gain: 2)
check("boost never clips", loud.allSatisfy { abs($0) < 1 } && loud[0] > 0.85 && loud[1] < -0.85)
check("boost keeps order", loud[2] > loud[0])
check("no boost at 100%", Loudness.boost(quiet, gain: 1) == quiet)

// MARK: listen check

check("listen check patterns all compile", ListenCheck.phraseCount == 17)
check("listen check ending question", ListenCheck.reason("Done.\n\nWant me to push it?")?.contains("push it?") == true)
check("listen check phrase", ListenCheck.reason("All set. Let me know which option you prefer.") != nil)
check("listen check finished work", ListenCheck.reason("I fixed the bug and all 12 tests pass. It's pushed.") == nil)
check("listen check ignores early question", ListenCheck.reason("You asked: why is it slow? " + String(repeating: "It was the cache, now fixed. ", count: 40)) == nil)
check("listen check your call", ListenCheck.reason("The rest are flagged as your call.") != nil)
check("listen check your Call Center", ListenCheck.reason("I wrote your Call Center ABM campaign brief.") == nil)
check("listen check could not confirm", ListenCheck.reason("I couldn't confirm that it shipped.") == nil)
check("listen check ignores code", ListenCheck.reason("Fixed.\n\n```\nlet ok = a ? b : c?\n```\n\nAll done.") == nil)

// MARK: quick summary

let qs = QuickSummary.make("""
## Icon
It already matches the charcoal you picked, so nothing changed.

## Flags
Sessions with a new reply now get an orange dot and a pill.
They also get an outline in the player.

## Next
Want me to add a sound when a reply lands?
""")
check("quick summary one point per section", qs.points == ["It already matches the charcoal you picked, so nothing changed.",
    "Sessions with a new reply now get an orange dot and a pill.", "Want me to add a sound when a reply lands?"])
check("quick summary listen on question", qs.worthListening)
let flat = QuickSummary.make("I fixed the bug in the parser today. All twelve tests pass on main now. The change is pushed and the app is installed again. Nothing else changed.")
check("quick summary fills from opening lines", flat.points.count == 3 && !flat.worthListening)

// MARK: pronunciation command

func cmd(_ s: String) -> String { PronunciationCommand.parse(s).map { "\($0.word)|\($0.sayAs)" } ?? "nil" }
check("command as", cmd("ElevenLabs as 11 Labs"), "ElevenLabs|11 Labs")
check("command equals", cmd("KelOS = Kell oh ess"), "KelOS|Kell oh ess")
check("command say like", cmd("say \"PromptBack\" like \"Prompt Back\"."), "PromptBack|Prompt Back")
check("command arrow", cmd("SQL -> sequel"), "SQL|sequel")
check("command needs both", cmd("ElevenLabs"), "nil")
check("eleven labs reads as words", SpokenNumbers.expand(Pronunciation.apply([Pronunciation(word: "ElevenLabs", sayAs: "11 Labs")], to: "Try ElevenLabs.")), "Try eleven Labs.")

check("listen check names the assistant", ListenCheck.reason("Done. Want me to push it?", assistant: "Codex")?.hasPrefix("Codex asks:") == true)

// Codex session logs
let codexLog = [
  ##"{"timestamp":"2026-12-15T10:00:00.000Z","type":"session_meta","payload":{"id":"t-1","cwd":"/tmp/x","originator":"Codex Desktop","source":"vscode"}}"##,
  ##"{"timestamp":"2026-12-15T10:00:01.000Z","type":"event_msg","payload":{"type":"task_started"}}"##,
  ##"{"timestamp":"2026-12-15T10:00:01.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions for /tmp/x\n\nrules"}]}}"##,
  ##"{"timestamp":"2026-12-15T10:00:01.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>cwd</environment_context>"}]}}"##,
  ##"{"timestamp":"2026-12-15T10:00:02.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Build the  chart"}]}}"##,
  ##"{"timestamp":"2026-12-15T10:00:03.000Z","type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"Looking at the data."}]}}"##,
  ##"{"timestamp":"2026-12-15T10:00:04.000Z","type":"response_item","payload":{"type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"The chart is done."}]}}"##,
  ##"{"timestamp":"2026-12-15T10:00:05.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"The chart is done."}}"##,
  ##"{"timestamp":"2026-12-15T10:01:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"##,
  ##"{"timestamp":"2026-12-15T10:01:00.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# Files mentioned by the user:\n\n## a.png: /x/a.png\n\n## My request for Codex:\nMake it blue"}]}}"##,
  ##"{"timestamp":"2026-12-15T10:01:01.000Z","type":"event_msg","payload":{"type":"turn_aborted"}}"##,
  ##"{"timestamp":"2026-12-15T10:02:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"##,
  ##"{"timestamp":"2026-12-15T10:02:00.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"go"}]}}"##,
  ##"{"timestamp":"2026-12-15T10:02:01.000Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Imported answer."}]}}"##,
  ##"{"timestamp":"2026-12-15T10:02:02.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":null}}"##,
].joined(separator: "\n") + "\n"
var codex = CodexRollout(); codex.collectEvents = true
let codexUsed = codex.feed(Data((codexLog + ##"{"partial":"##).utf8))
check("codex reads whole lines only", codexUsed == codexLog.utf8.count)
check("codex meta", codex.meta?.threadId == "t-1" && codex.meta?.cwd == "/tmp/x" && codex.meta?.isDesktop == true && codex.meta?.isHelper == false)
check("codex replies skip commentary and use the final answer", codex.replies == ["The chart is done.", "Imported answer."])
check("codex prompt leaves out added context", codex.finalReplies.first?.prompt ?? "", "Build the chart")
check("codex aborted turn has no reply", codex.finalReplies.count == 2)
let codexEvents = codex.takeEvents()
check("codex events", codexEvents.count == 5 && { if case .prompt("Build the chart", let d?) = codexEvents.first { return d.timeIntervalSince1970 == 1797328802 }; return false }())
check("codex attached files keep only the request", codexEvents.contains { if case .prompt("Make it blue", _) = $0 { return true }; return false })
check("codex events drain", codex.takeEvents().isEmpty)
var helperLog = CodexRollout()
helperLog.feed(Data((##"{"timestamp":"2026-12-15T10:00:00.000Z","type":"session_meta","payload":{"id":"t-2","originator":"Codex Desktop","source":{"subagent":{"other":"guardian"}},"thread_source":"guardian_review"}}"## + "\n").utf8))
check("codex helper threads are marked", helperLog.meta?.isHelper == true)
check("codex threads aren't ChatGPT chats", codex.meta?.isChatGPT == false)
var chatLog = CodexRollout()
chatLog.feed(Data((##"{"timestamp":"2026-12-15T10:00:00.000Z","type":"session_meta","payload":{"id":"t-3","originator":"codex_work_desktop","source":"vscode","thread_source":"user"}}"## + "\n").utf8))
check("ChatGPT chats are recognized", chatLog.meta?.isChatGPT == true && chatLog.meta?.isHelper == false)

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
