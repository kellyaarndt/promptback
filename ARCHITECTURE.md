# PromptBack architecture

Last updated 2026-12-13 (v0.1).

## Principles

1. **Local first.** The Mac app is the product. Text is spoken on-device by default and never leaves the machine unless the user opts into a cloud voice.
2. **Sources are dumb, the app is smart.** Each source (a Claude Code hook, later a browser extension) only reports events to the app over `127.0.0.1`. Parsing, cleanup, queueing and playback live in the app, so a fix ships once.
3. **Everything behind an interface.** Voices (`SpeechEngine`) and sources (HTTP endpoints) are swappable, so cloud voices, new LLMs and a future Windows client don't need a rewrite.
4. **Never block the LLM.** Hooks run async, time out in 2 seconds and exit 0 whatever happens.

## Components

```
Claude Code ──hook──▶ promptback-hook.sh ──HTTP 127.0.0.1:47823──▶ PromptBack.app
(desktop app,                                                        ├─ LocalServer      token-checked HTTP
 VS Code, Terminal)                                                  ├─ SessionStore     sessions, marks, unheard, resume points
                                                                     ├─ Player           queue, sentence position, state
Browser extension ──POST /speak or /hook (planned)──▶                ├─ SpeechEngine     Apple voices now, cloud voices later
                                                                     ├─ PanelView        floating read-along panel (SwiftUI)
                                                                     ├─ HotkeyMonitor    right Option tap and double-tap
                                                                     ├─ MicMonitor       pause when the mic turns on
                                                                     └─ SystemBridge     Accessibility, selection, open session
```

| Path | What it is |
|---|---|
| `Sources/PromptBackCore` | Pure logic with no UI: markdown-to-speech cleanup, sentence splitting, hook payload model, session rules |
| `Sources/PromptBack` | The menu-bar app |
| `Sources/promptback-selftest` | Assertion checks for the core (XCTest needs full Xcode; this runs with the Command Line Tools) |
| `hooks/claude-code` | The hook script Claude Code runs |
| `scripts/` | `build-app.sh` (bundle and sign), `install-hook.py` (merge into `~/.claude/settings.json`) |
| `extensions/` | Browser extensions (planned) |

Built with Swift Package Manager rather than an Xcode project, so contributors only need the Command Line Tools.

## How a reply gets read

1. Claude Code fires `UserPromptSubmit`. The hook forwards it with `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_CODE_HOST_SESSION_ID`, `TERM_PROGRAM` and the TTY as headers. PromptBack marks the session running, titles it from the prompt, and marks it watched if the prompt has `#listen`.
2. Claude Code fires `Stop` with `last_assistant_message`, the final reply text without tool narration ([hooks reference](https://code.claude.com/docs/en/hooks.md)). PromptBack stores it as unheard.
3. If the session is followed (internally `watched`): a sound, a macOS notification with a Play button, the panel appears without taking focus, and the reply joins the queue.
4. Play cleans the markdown (`SpeechText`), splits sentences (`SentenceSplitter`, NaturalLanguage framework) and queues one utterance per sentence. `AVSpeechSynthesizer` reports each word's range, which drives the highlight.
5. Pressing Play on a notification or panel row also brings the session forward. Replies that auto-advance from the queue don't, so you can keep working in another app.

## Voices

`Player` routes each reading to one `SpeechEngine`, chosen by the voice id:

- `AppleSpeechEngine`: `AVSpeechSynthesizer`, which reports each word as it's spoken.
- `KokoroEngine`: voice ids starting `kokoro:`. Runs Kokoro-82M on CoreML inside the app (`Sources/KokoroCoreML`, adapted from soniqo/speech-swift, Apache 2.0; see its NOTICE.md). Pronunciation uses misaki's American or British dictionaries plus a small CoreML model for unknown words, with no eSpeak NG, so nothing in PromptBack is GPL. It generates three sentences ahead of playback on a background queue and plays 16-bit WAV clips with `AVAudioPlayer`. Measured on an M1 Pro on 2026-12-13: 6 to 8 times faster than real time, about 500 to 600 MB memory footprint, about 5 seconds to load when cached.
- The CoreML model gives no word timings, so the read-along highlight estimates each word's start from its length (`WordTiming.estimatedStarts`).
- `KokoroModelStore` downloads the 48 files in `KokoroManifest.swift` (341 MB, pinned revisions, SHA-256 checked) to `~/Library/Application Support/PromptBack/kokoro-coreml` when the user clicks Download in the panel, and verifies files copied in by hand without the network.
- If Kokoro isn't downloaded or fails, playback falls back to the best installed Apple voice and the panel says so. Apple voices are not offered in the picker (decided 2026-12-13: too robotic next to Kokoro).

Why CoreML rather than ONNX Runtime with eSpeak NG (decided 2026-12-13): eSpeak NG is GPL-3.0, and building it into the app would put the distributed app under GPL terms, ruling out a closed-source paid version later. The CoreML route is Apache 2.0 throughout and needs no Python.

## Opening a session

| Host | Detected by | How PromptBack brings it forward |
|---|---|---|
| Claude desktop app (Code tab) | `CLAUDE_CODE_ENTRYPOINT=claude-desktop` | `claude://code/continue?session=<CLAUDE_CODE_HOST_SESSION_ID>`. This route was found in the desktop app's bundle on 2026-12-13. It is not a documented API and may change. |
| VS Code (terminal or extension) | `TERM_PROGRAM=vscode` or entrypoint `claude-vscode` | `vscode://file/<cwd>` focuses the window for that folder |
| Terminal.app | `TERM_PROGRAM=Apple_Terminal` | AppleScript selects the tab whose `tty` matches (asks once for Automation permission) |
| iTerm, Ghostty, Warp | `TERM_PROGRAM` | Activates the app (no tab selection yet) |
| Codex thread or chat in the ChatGPT app | Its session log (`originator` "Codex Desktop" or "codex_work_desktop") | `codex://threads/<thread id>` |

## Removing archived and deleted sessions

Every 10 seconds `SessionStore.reconcile()` checks each tracked session:

- Claude desktop app sessions: `HostSessionIndex` reads the app's per-session records at `~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_<id>.json`. A record with `isArchived: true` removes the session; a record that existed before and is now gone (deleted) removes it too. This layout was found in desktop app 19.9903.1 on 2026-12-13 and isn't a documented API. If the store can't be read, or reads as empty, desktop sessions are left alone rather than wiped.
- Terminal and VS Code sessions: removed when the conversation file (`transcript_path` from the hook) that existed before is deleted. The command line has no archive.

## Knowing which session you're looking at

When nothing is playing and you tap right Option, PromptBack checks the frontmost app. If it hosts sessions, it reads the focused window's title through Accessibility and matches it against session titles and folder names. With no match it falls back to that app's most recent session. This is a heuristic. The Claude desktop app's window title may not identify the session, so with several desktop sessions the panel's play buttons are the reliable path.

## Hotkeys

Right Option was chosen because Wispr Flow uses right Command. A tap counts only when no other key is pressed while Option is down, so Option-key characters still type. Right Command and the microphone turning on both pause playback, so the mic doesn't pick up the voice during dictation.

## Security

- The server binds to `127.0.0.1` only and rejects requests without the token (401).
- The token is random (24 bytes) and stored with mode 0600. The hook passes it with `curl -H @file`, so it never appears in a process list.
- No secrets live in the repo. Future API keys for cloud voices go in the macOS Keychain.

## Roadmap

### v0.2: more sources

**claude.ai in Chrome (next).** A Manifest V3 extension:
- A content script on `claude.ai` uses a `MutationObserver` to find assistant messages. A reply counts as finished when its text stops changing for about 2 seconds, or when the stop button disappears.
- A background service worker posts `{source, conversationId, messageId, title, markdown}` to `127.0.0.1:47823`. Content scripts can't call localhost directly because of page CORS rules. The token is pasted once into the extension's options.
- Selectors live in one file (`extensions/chrome/selectors.js`) because claude.ai's markup will change.
- Open session: the conversation URL `https://claude.ai/chat/<id>`, focusing the existing tab through `chrome.tabs`.
- Optional: highlight the sentence inside the page as well as in the panel.

**ChatGPT and Gemini (specced, not scheduled).**
- *ChatGPT web (chatgpt.com) and Gemini web (gemini.google.com):* the same extension, with a selectors file per site. Roughly one to two days each, plus upkeep when their markup changes. This is the cheap path.
- *ChatGPT Mac app:* built 2026-12-15, see Codex below. The app logs regular chats to the same session logs as Codex threads.
- *Gemini CLI:* if it offers stop hooks, the existing hook endpoint works with a small adapter. Not checked yet.

**Codex and ChatGPT chats in the ChatGPT app (built 2026-12-15).** The ChatGPT Mac app (app 26.1201, bundle `com.openai.codex`) writes both Codex threads (`originator` "Codex Desktop") and regular chats (`originator` "codex_work_desktop") to the same logs; chats show as "ChatGPT" in PromptBack. Chats made on chatgpt.com or the phone haven't been checked. An Accessibility reader of the chat window was tried first and dropped: it could only follow the chat on screen and had no stable chat id. `CodexWatcher` reads Codex's session logs in `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` every 1.5 seconds (today's and yesterday's folders, plus any file written in the last hour), parsed by `CodexRollout`. A turn runs from `task_started` to `task_complete`; its reply is the `final_answer` text, its prompt the user message minus the context Codex adds. Prompts and replies go through the same path as Claude Code's hook events, so following, queueing, summaries, prompt chapters and the delivery check for replies all work. Read-only: nothing in Codex's settings changes. Background helper threads (reviewers, sub-agents) are skipped, and a new thread's imported history isn't announced. Thread names come from `~/.codex/session_index.jsonl`; `codex://threads/<id>` opens a thread in the ChatGPT app (app 26.1201). The log format isn't documented, so a Codex update can break this.

**Claude desktop app chat (not Code).** No hooks. It needs an Accessibility-tree reader on the Electron window. Start with a one-day feasibility check; it will break when the app's UI changes.

### v0.3: cloud voices (opt-in)

Kokoro (on-device, shipped in v0.1) covers natural speech for free. Cloud voices are for people who want the most expressive option:

- `SpeechEngine` implementations for ElevenLabs (returns character timestamps, so read-along still works) and Google Chirp 3 HD.
- Bring your own API key, stored in Keychain. Text goes straight from the Mac to the provider, never through a PromptBack server.
- A "local only" switch, on by default, and per-source overrides so sensitive work stays on Apple voices.
- A voice picker with cached samples.

### v1.0: shareable app

- Apple Developer Program membership ($99 a year) to sign and notarize, so a downloaded `.dmg` opens without Gatekeeper warnings. Until then people build from source, or open an unsigned build through System Settings > Privacy & Security > Open Anyway.
- Auto-update (Sparkle).
- A landing page (Vercel is fine for this) with the download link.

### Later: hosted product

The Mac app stays the client; Vercel or similar can't run it. A backend adds:
- Accounts and billing (for example Stripe), licensing the app.
- A voice proxy so paying users get premium cloud voices without their own API keys. This makes PromptBack a data processor for user text, which needs a privacy policy, a retention policy and a subprocessor list. That is why local-only stays the default.
- Settings sync and, possibly, a phone companion.
- A Windows client would be a separate native app (or Tauri) that reuses the same source protocol.
