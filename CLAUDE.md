# PromptBack: rules for AI coding agents

Read ARCHITECTURE.md before changing anything structural.

## Build and check

- `swift build` builds everything. `swift run promptback-selftest` runs the core checks and must pass before any commit.
- `scripts/build-app.sh --install` builds the real app bundle. Use it to check UI changes in the actual panel, not just compile them.
- The project builds with only the Xcode Command Line Tools. Don't add an Xcode project, XCTest or dependencies that need full Xcode without a reason.

## Rules

- Never block the LLM. Hook scripts must stay async, time out fast and exit 0.
- Local first. Nothing sends user text off the Mac unless the user turns on a cloud voice. No telemetry.
- The local server binds to 127.0.0.1 only and checks the token on every request except `/health`.
- No secrets in the repo. API keys go in the macOS Keychain.
- Text cleanup rules live in `Sources/PromptBackCore/SpeechText.swift`. Every new rule gets a check in `Sources/promptback-selftest/main.swift`, ideally from a real reply.
- Facts about other apps' internals (deep links, hook fields, selectors) get a source and date in a comment, because they break when those apps update.
- Target macOS 15 (Kokoro on CoreML needs it). Don't use newer APIs without an availability check.
- `Sources/KokoroCoreML` is adapted from soniqo/speech-swift (Apache 2.0). Record every change to those files in its NOTICE.md, and keep `KokoroManifest.swift` pinned to exact revisions with SHA-256 checksums.
- Keep `install-hook.py` non-destructive: it must preserve every non-PromptBack setting and back up `settings.json` first.

## Style

- Sentence case in UI text and docs. No em-dashes.
- Match the existing code style; keep files focused on one job.
