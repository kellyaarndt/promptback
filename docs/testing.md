# Testing PromptBack

A manual check of every v0.1 feature, about 10 minutes. Before you start, PromptBack should be running (speaker icon in the menu bar), Accessibility permission granted, and the Claude Code hook installed (see README).

Quick health check from Terminal. It should print `ok`:

```bash
curl -s http://127.0.0.1:47823/health
```

## 1. A finished session dings and queues

1. Start a **new** Claude Code session (the desktop app's Code tab, VS Code or Terminal). Sessions that were already open before the hook was installed don't send events.
2. Send a prompt with `#listen` in it, for example: `Explain what a hash map is in four sentences #listen`
3. Switch to another app, such as Chrome, while Claude works.

Expected: when Claude finishes, you hear a chime, a notification appears, and the player shows the session with an orange dot, a "New reply" pill and "Queued". The player appears without taking focus from the app you're in.

## 2. Play brings the session forward and reads the final answer

1. Tap **right Option** once (or click Play on the notification).

Expected: the reply plays in your chosen voice and the session's window comes to the front. Only the final answer is read, not Claude's tool steps. Code blocks are read as "Code block skipped" and tables as a one-line summary.

## 3. Read-along and controls

While it plays:
- The current sentence is shaded and the current word is brighter.
- Click any sentence in the panel: playback jumps there.
- Drag the speed slider (1x to 2x): the change applies from the current sentence.
- The back and forward buttons skip a sentence.
- Tap right Option to pause and again to resume. Double-tap it to stop.

## 3b. Section skip

Play a reply that has headings. ⏭ jumps to the next heading, and past the last one moves on to the next queued reply. ⏮ goes back to the start of the current section, and pressed again at the start, to the previous section. The panel's subtitle shows "section N of M".

## 3c. Shortcuts

Open Settings from the gear in the panel. Click the "Next section" field and press ⌃⌘N (or any combination). Expected: the chips show the new shortcut, and pressing it in another app skips to the next section while something plays. Click a field and tap right Command twice: it records "Double tap ⌘ Cmd →". Give a shortcut that another action already has: it moves, and Settings says from where.

## 3d. Read ahead and jump

While a long reply plays, scroll down in the panel. Expected: the view stays where you scrolled. Click a later sentence: playback jumps there and the view follows again. Skipping with ⏩ or ⏭ keeps playing without pressing play.

## 4. Keeps playing in the background

Start a reply playing, then switch to Chrome and work there. Expected: audio continues and nothing pulls you back.

## 5. Resume where you stopped

1. Play a reply and pause it partway.
2. Play a different session's reply from the panel.
3. Press Play on the first session again.

Expected: it resumes at the sentence where you paused.

## 6. Follow sessions without #listen

1. Turn off Settings > "Follow every new session", then start a new session and send a prompt without `#listen`. It appears in the player with an empty bell.
2. Click the bell before Claude finishes.

Expected: it chimes when done. Sessions you don't follow never chime or queue, but you can still play them from the panel.

## 7. Queue

Mark two sessions and let both finish while you're away. Expected: the menu-bar icon shows a count, and when the first reply ends the second starts on its own, without switching apps.

## 8. Highlight to read, in any app

Select a paragraph in Chrome, Notes or a PDF, then tap right Option (with nothing playing). Expected: the selection is read aloud. VS Code is excluded from the clipboard fallback, so selections there work only if VS Code exposes them through Accessibility.

## 9. Pauses for dictation

While a reply plays, press your Wispr Flow key (right Command) or start any app that uses the microphone. Expected: playback pauses.

## 9b. Archive and delete sync

Archive a desktop Code tab session that's in the PromptBack list. Expected: it disappears from PromptBack within about 10 seconds. Deleting a session does the same.

## 9c. First-launch voice download

On a Mac without the voices, the panel shows "Natural voices need a one-time 341 MB download". Click Download. Expected: a progress bar, then the banner disappears and replies play in Emma's voice. Until then replies play in a basic Mac voice.

## 10. Voices

Click the gear in the panel, pick a voice, and click Sample. Only Kokoro voices are listed. With a Kokoro voice, the word highlight should stay in step with the audio; if Kokoro fails, an orange note says playback switched to an Apple voice.

## If something doesn't work

| Symptom | Check |
|---|---|
| No ding or session in the panel | Was the session started after the hook was installed? Is `curl -s http://127.0.0.1:47823/health` printing `ok`? |
| Right Option does nothing | Accessibility permission. After an unsigned rebuild, remove PromptBack from the Accessibility list and add it again. |
| Play doesn't open the session | Desktop app: the deep link may have changed in an app update. Terminal: allow PromptBack under Privacy & Security > Automation. |
| Wrong session plays from the hotkey | With several sessions in one app, use the panel's play buttons; the hotkey's guess uses window titles. |

When reporting a bug, include your macOS version, which app the session ran in, and what you expected.
