# Voices

PromptBack uses Apple's on-device voices. They're free, work offline and are licensed for use on your own Mac, so sharing PromptBack doesn't involve sharing voices: each person uses the voices installed on their Mac.

## Where to get them

System Settings > Accessibility > Spoken Content > System voice > Manage voices. Pick English, then download. Restart PromptBack afterwards so it sees the new voices.

Apple voices come in three tiers. PromptBack lists the best first and hides the novelty voices.

| Tier | Sound | Size |
|---|---|---|
| Premium | Most natural, the best for long listening | Large download |
| Enhanced | Natural, slightly flatter | Medium |
| Compact (default installs) | Robotic | Small |

## Recommended starting points

Female voices with a clear, measured delivery. Confirmed installed and working on macOS on 2026-12-13:

| Voice | Accent | Tier | Voice ID |
|---|---|---|---|
| Serena | British | Premium | `com.apple.voice.premium.en-GB.Serena` |
| Ava | American | Premium | `com.apple.voice.premium.en-US.Ava` |
| Kate | British | Enhanced | `com.apple.voice.enhanced.en-GB.Kate` |
| Martha | British | Enhanced | `com.apple.ttsbundle.siri_Martha_en-GB_premium` |
| Allison | American | Enhanced | `com.apple.voice.enhanced.en-US.Allison` |
| Susan | American | Enhanced | `com.apple.voice.enhanced.en-US.Susan` |
| Samantha | American | Enhanced | `com.apple.voice.enhanced.en-US.Samantha` |

PromptBack defaults to Serena (Premium) when it's installed, then Ava (Premium), then the best English voice it finds. Use Settings > Sample in the panel to compare.

## Cloud voices (planned, opt-in)

See ARCHITECTURE.md, v0.3. Cloud voices cost per character and send text to the provider, so they'll stay off by default.
