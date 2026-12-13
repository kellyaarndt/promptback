# Third-party code: Kokoro CoreML

The files in this folder, except `PromptBackLoader.swift`, come from
[soniqo/speech-swift](https://github.com/soniqo/speech-swift) at commit
`e2fbb6d3de66ab5cb60440608ce1567e12778e87`
(`Sources/KokoroTTS`, plus `AudioModelError.swift`, `Logging.swift` and `CoreMLComputeUnits.swift` from `Sources/AudioCommon`),
licensed under the Apache License 2.0 (see `LICENSE-speech-swift`).

Changes made by PromptBack (2026-12-13):

- Removed `KokoroTTS+Protocols.swift` and `KokoroTTS+Memory.swift`, and the Hugging Face loader
  (`fromPretrained`) in `KokoroTTS.swift`. PromptBack downloads model files itself.
- `loadVoiceEmbedding` is no longer private, so `PromptBackLoader.swift` can use it.
- `PronunciationDicts.swift` no longer loads the French, Portuguese and Hindi resource files.
- `Logging.swift` uses PromptBack's log subsystem.
- Removed `import AudioCommon` lines (those types now live in this module).

The model files PromptBack downloads at first launch are Kokoro-82M converted to CoreML
([aufklarer/Kokoro-82M-CoreML](https://huggingface.co/aufklarer/Kokoro-82M-CoreML), Apache 2.0, from
[hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)), and the British pronunciation
dictionaries from [hexgrad/misaki](https://github.com/hexgrad/misaki) (Apache 2.0).
