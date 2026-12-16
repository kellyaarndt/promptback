# PromptBack

PromptBack reads AI replies aloud on your Mac, so you can listen instead of reading.

When a Claude Code session you follow finishes, PromptBack chimes and queues the reply. One tap of the right Option key plays the reply's final answer, skipping Claude's step-by-step narration, and brings that session to the front. The reply shows in a floating panel with the current sentence and word highlighted, so you can read along. Audio keeps playing while you work in other apps.

It speaks with Kokoro, a natural-sounding open voice model that runs on your Mac, so it's free, works offline, and your text never leaves your Mac.

> Status: early MVP (v0.1). Claude Code sources work today: the Claude desktop app's Code tab, VS Code and Terminal. Codex threads and chats in the ChatGPT Mac app work too, read from the session logs the app keeps. claude.ai in Chrome, chatgpt.com and Gemini are specced in [ARCHITECTURE.md](ARCHITECTURE.md) but not built yet.

## What it does

- **Watches your Claude Code sessions**, including several at once, through Claude Code's hooks.
- **Follows the sessions you choose.** Follow a session with the bell in the player, or add `#listen` anywhere in your prompt (or turn on "Follow every new session"). When one finishes, PromptBack chimes, notifies you, shows the player, starts the summary and queues the reply.
- **Plays the final answer only.** Claude Code hands over just its final message, and PromptBack strips markdown, skips code blocks, drops URLs and summarizes tables before speaking.
- **Read-along highlighting.** The sentence being read is shaded and the current word is brighter. Click any sentence to jump there.
- **Speed from 1x to 2x**, plus sentence skip back and forward.
- **Reads any highlighted text.** Select text in any app and tap right Option.
- **Remembers where you stopped** in each reply and resumes there.
- **Stays in sync with Claude Code.** Archive or delete a session in the Claude desktop app, or delete a Claude Code conversation, and it drops out of PromptBack within about 10 seconds.
- **Pauses itself** when your microphone turns on (for example, when Wispr Flow starts dictating) or when you press right Command.

## Controls

| Action | How |
|---|---|
| Play or pause | Tap **right Option**, or the play button in the panel |
| Stop | Double-tap **right Option** |
| Read highlighted text | Select text in any app, then tap **right Option** |
| Follow a session | Bell icon on its row, or put `#listen` in your prompt. Settings > "Follow every new session" follows them all |
| Skip a sentence | ⏪ and ⏩ in the panel |
| Skip a section | ⏮ and ⏭ in the panel. Sections follow the reply's headings, or its paragraphs when it has none. ⏮ restarts the current section, then goes to the previous one |
| Go to an earlier reply | Keep pressing ⏮: at the start of a reply it goes to the session's previous reply, and ⏭ past the last section goes to the next one. Earlier replies come from Claude Code's conversation file, so a new reply never takes away the one you were hearing |
| Shrink a window | PromptBack shows one bar at most: the player's. The chevron at the player's top right folds it into that bar in the screen's top-right corner; the hub's chevron closes the hub and leaves the bar. The chevron on the bar opens the player. Drag the bar anywhere. Click the title in the bar or the open player to pick a session |
| Select a session | Click anywhere on its row. It's highlighted and opens its TL;DR (3 to 5 points and whether it's worth a listen, written on your Mac by Apple Intelligence) and its prompts as chapters; click a chapter to hear the reply to that prompt. Clicking doesn't interrupt what's playing; press Play or your hotkey to switch to it |
| PromptBack's volume | The speaker in the player, or Voice > Volume: 0 to 200% next to your music and other sounds. Above 100% the voice itself is made louder |
| Jump to a sentence | Click it in the panel; playback continues from there |
| Fold or unfold windows | ⌃⌥F (change it on the Shortcuts page). Folds the open player, and closes the hub, leaving the one bar; from the bar, opens the player |
| Reply to a session | The reply arrow on a session's row or on the bar, or a shortcut you set for "Reply to the session". A box drops down inside the player (under the bar, or under the open player's controls) and PromptBack becomes the active app so you can type, paste or dictate with Wispr Flow. Return sends; Shift-Return adds a line. PromptBack opens the session, pastes into Claude's message box, presses Return and puts you back where you were, so Claude gets it as your own message. It confirms delivery through the session's hook, and if it can't, your reply is left on the clipboard. Works for the Claude app, Codex threads and chats in the ChatGPT app, Terminal and iTerm; for VS Code it copies the reply and opens the session for you to paste |
| Fix how a word sounds | The speech-bubble button in the player or on its bar, or a shortcut you set for "Fix how a word sounds". The same drop-down box opens: type "ElevenLabs as 11 Labs" and press Return. It's added to Voice > Pronunciation and the current sentence replays with it |
| Transcript or sessions longer | Make the player taller and the sessions list gets the extra room; the transcript keeps its height. Drag the handle under the controls down for a longer transcript, up for a shorter one. Double-click it to reset |
| Read ahead | Scroll the panel. It stops following the voice for 8 seconds, or until you click a sentence |
| Archive a session | The archive box on its row removes it from PromptBack's list (not from Claude). It comes back if that session finishes another reply |
| See what's queued | Click "N queued" at the top of the player, or the count on the bar: play any queued reply now, remove it, or clear the queue |
| Show or hide the player | Click the PromptBack logo in the menu bar |
| Open the hub | The gear in the player, or right-click the menu bar logo > Open PromptBack (PromptBack starts as the player's bar; opening it from Applications brings up the player). Home shows what's playing, your listening stats and unheard replies; the sidebar has Sessions, Shortcuts, Voice and Settings |
| Light or dark | Settings > Appearance: Follow system (default), Light or Dark |

When nothing is playing, a tap picks what to read in this order: text you've highlighted, the session in the app you're looking at, then the next queued reply.

**Change the shortcuts** on the hub's Shortcuts page (the gear in the player opens the hub). Every action, including next and previous section or sentence, read highlighted text, show the panel and open Settings, can have up to two shortcuts: a modifier key tapped once or twice (like right Option), or a key combination (like ⌃⌘P). Key combinations work in every app; modifier taps need Accessibility permission.

**Control PromptBack from other tools** (Raycast, a Stream Deck, scripts) with `POST http://127.0.0.1:47823/control` and a body like `{"action": "nextSection"}`, sending the token header from `~/Library/Application Support/PromptBack/token.header`. Action names: `playPause`, `stop`, `readSelection`, `nextSection`, `previousSection`, `nextSentence`, `previousSentence`, `togglePanel`, `toggleFold`, `fixWord`, `openSettings`. `POST /reply` with `{"session": "<session id>", "text": "..."}` sends a reply into a session as above. `POST /open` with `{"page": "sessions"}` opens the hub on a page (`home`, `sessions`, `shortcuts`, `voice`, `settings`).

## Install (from source)

You need macOS 15 or later on Apple Silicon and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```bash
git clone https://github.com/kellyaarndt/promptback.git
```

```bash
cd promptback && scripts/build-app.sh --install
```

This builds `PromptBack.app`, copies it to `/Applications` (or `~/Applications` if you can't write there) and opens it. PromptBack adds itself to your login items the first time it runs; turn that off in Settings > Sessions. Look for the PromptBack logo in your menu bar.

### Grant Accessibility permission

The right Option hotkey and reading highlighted text need it. When macOS asks, open **System Settings > Privacy & Security > Accessibility** and turn on PromptBack.

Without a signing certificate, builds are signed "ad hoc" and macOS treats each rebuild as a new app, so you'd re-grant Accessibility every time. To avoid that, create a free Apple Development certificate once, and `build-app.sh` uses it automatically:

1. Open Xcode > Settings > Accounts and sign in with your Apple ID.
2. Select your Apple ID, then your team ("Personal Team" is fine), and click **Manage Certificates**.
3. Click **+** and choose **Apple Development**.

To sign with a different identity, set `PROMPTBACK_SIGN_IDENTITY`.

If the build says "unable to build chain to self-signed root", your keychain is missing Apple's current intermediate certificate (common when an expired older one is present). Download "Worldwide Developer Relations - G3" from https://www.apple.com/certificateauthority/, double-click it to add it to your login keychain, and build again. `security find-identity -v -p codesigning` should then list your Apple Development identity as valid.

### Connect Claude Code

Preview the change first. Your other hooks and settings are kept:

```bash
python3 scripts/install-hook.py --dry-run
```

Then install:

```bash
python3 scripts/install-hook.py
```

This adds a small hook to `~/.claude/settings.json` (after backing it up). The hook sends session events to PromptBack on `127.0.0.1` only, and does nothing if PromptBack isn't running. New Claude Code sessions pick it up; restart running ones. To remove it, run `python3 scripts/install-hook.py --remove`.

## Voices

PromptBack speaks with Kokoro, an open voice model (Apache 2.0) that sounds natural and runs entirely on your Mac through Apple's CoreML. Nothing to install: the first time you open PromptBack, the panel offers a one-time 341 MB download of the model and voices. Every file is pinned to an exact version and checked against its SHA-256 checksum. Then pick a voice in Settings. Emma (British) is the default.

On an M1 Pro, Kokoro uses about 500 to 600 MB of memory while PromptBack runs and generates speech 6 to 8 times faster than real time, so the first sentence starts within a second or two. Loading the model when PromptBack starts takes about 5 seconds (longer the very first time, while macOS prepares it for your chip).

Until the download finishes, or if Kokoro ever fails, PromptBack reads with a basic built-in Mac voice so replies still play, and the panel says so. See [docs/voices.md](docs/voices.md).

## Summaries

The TL;DR under a session is written on your Mac by Apple's on-device model (the one behind Apple Intelligence), so replies never leave the computer and it costs nothing. It needs macOS 26 or later on an Apple silicon Mac with Apple Intelligence turned on in System Settings, in a region and language where Apple offers it. On other Macs, or if the model fails on a reply, the panel shows a quick summary instead: the opening sentence of each section, picked from the reply without rewriting, with a note saying so.

"Worth a listen" is the model's call, with one rule on top: if the end of a reply asks you a question or hands you a decision ("want me to", "your call", "waiting on your go"), it's always marked worth a listen and quotes the line.

## Privacy

- Everything runs on your Mac. Kokoro (and the built-in fallback voice) speak on-device, inside PromptBack. The only network use is the one-time model download from Hugging Face and GitHub.
- The local server listens only on `127.0.0.1` and requires a random token stored in `~/Library/Application Support/PromptBack/` (readable only by you).
- Session titles and the last reply of up to 40 recent sessions are kept in that folder so "unheard" and resume points survive restarts. Delete the folder to clear them.
- Replies waiting to play are kept in `queue.json` in that folder, so the queue survives a restart.
- When you send a reply, `reply.log` in that folder records the steps (which app came forward, whether the paste was confirmed), never the reply's text.
- Summaries (up to 300) are kept in `summaries.json` in that folder. Earlier replies and prompts are read from Claude Code's own conversation files when you skip back or open a session's prompts; PromptBack doesn't copy them.

## Develop

```bash
swift build
```

```bash
swift run promptback-selftest
```

Architecture, roadmap and the specs for other sources are in [ARCHITECTURE.md](ARCHITECTURE.md). A manual test checklist is in [docs/testing.md](docs/testing.md). Rules for AI coding agents working on this repo are in [CLAUDE.md](CLAUDE.md).

## License

MIT. See [LICENSE](LICENSE).
