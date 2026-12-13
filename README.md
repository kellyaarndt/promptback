# PromptBack

PromptBack reads AI replies aloud on your Mac, so you can listen instead of reading.

When a Claude Code session you've marked finishes, PromptBack dings. One tap of the right Option key plays the reply's final answer, skipping Claude's step-by-step narration, and brings that session to the front. The reply shows in a floating panel with the current sentence and word highlighted, so you can read along. Audio keeps playing while you work in other apps.

It speaks with Kokoro, a natural-sounding open voice model that runs on your Mac, so it's free, works offline, and your text never leaves your Mac.

> Status: early MVP (v0.1). Claude Code sources work today: the Claude desktop app's Code tab, VS Code and Terminal. claude.ai in Chrome, ChatGPT and Gemini are specced in [ARCHITECTURE.md](ARCHITECTURE.md) but not built yet.

## What it does

- **Watches your Claude Code sessions**, including several at once, through Claude Code's hooks.
- **Dings when a marked session finishes.** Mark a session with the bell in the panel, or add `#listen` anywhere in your prompt. Finished replies queue up in order.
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
| Mark a session to ding | Bell icon in the panel, or put `#listen` in your prompt |
| Skip a sentence | ⏪ and ⏩ in the panel |
| Skip a section | ⏮ and ⏭ in the panel. Sections follow the reply's headings, or its paragraphs when it has none. ⏮ restarts the current section, then goes to the previous one |
| Jump to a sentence | Click it in the panel |
| Archive a session | The archive box on its row removes it from PromptBack's list (not from Claude). It comes back if that session finishes another reply |
| Show or hide the panel | Click the speaker icon in the menu bar |

When nothing is playing, a tap picks what to read in this order: text you've highlighted, the session in the app you're looking at, then the next queued reply.

## Install (from source)

You need macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```bash
git clone https://github.com/kellyaarndt/promptback.git
```

```bash
cd promptback && scripts/build-app.sh --install
```

This builds `PromptBack.app`, copies it to `/Applications` (or `~/Applications` if you can't write there) and opens it. Look for the speaker icon in your menu bar.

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

PromptBack speaks with Kokoro, an open voice model (Apache 2.0) that sounds natural and runs entirely on your Mac. Set it up once:

```bash
scripts/setup-kokoro.sh
```

This needs Python 3.10 to 3.12 (`brew install python@3.12`) and an Apple Silicon Mac. It downloads about 250 MB (a Python environment, the model and its voices, checked against known hashes) and uses about 350 MB of disk in `~/Library/Application Support/PromptBack/kokoro`. While PromptBack runs, the Kokoro helper uses about 240 MB of memory when idle and up to about 720 MB while generating speech (measured on an M1 Pro). Restart PromptBack, then pick a voice in Settings. Emma (British) is the default. Delete that folder to remove Kokoro.

If Kokoro isn't set up or stops working, PromptBack falls back to a basic built-in Mac voice so replies still play, and the panel says so. See [docs/voices.md](docs/voices.md).

## Privacy

- Everything runs on your Mac. Kokoro (and the built-in fallback voice) speak on-device. Kokoro runs as a child process that talks to PromptBack over a pipe, not the network; generated audio is kept briefly in `~/Library/Caches/PromptBack/tts` and deleted after it plays.
- The local server listens only on `127.0.0.1` and requires a random token stored in `~/Library/Application Support/PromptBack/` (readable only by you).
- Session titles and the last reply of up to 40 recent sessions are kept in that folder so "unheard" and resume points survive restarts. Delete the folder to clear them.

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
