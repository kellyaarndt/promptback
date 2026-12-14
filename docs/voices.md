# Voices

## Kokoro (natural, recommended)

Kokoro v1.0 is an open-weight voice model (Apache 2.0) that runs on your Mac. PromptBack downloads it once (341 MB) when you click Download in the panel. English voices:

| Accent | Women | Men |
|---|---|---|
| British | Alice, Emma, Isabella, Lily | Daniel, Fable, George, Lewis |
| American | Alloy, Aoede, Bella, Heart, Jessica, Kore, Nicole, Nova, River, Sarah, Sky | Adam, Echo, Eric, Liam, Michael, Onyx |

Emma (British) is the default. Use Settings > Sample to compare.

## Numbers

Kokoro can't read digits: "47" reaches its letter guesser and comes out as "eks-ks". Before a sentence goes to Kokoro, PromptBack spells numbers out (`SpokenNumbers` in PromptBackCore): amounts with a scale ($1.2M is "one point two million dollars"), percentages, "3.5x" as "times", years read in pairs, ISO dates, clock times, ordinals, ranges and version numbers. The reader still shows the digits.

## Pronunciation

Kokoro looks words up in a pronunciation dictionary and guesses the rest. Names and coined words it doesn't know, like "KelOS", can come out wrong. In Voice > Pronunciation, add the word and spell it the way it should sound ("Kell oh ess"); spaces split it into separate words ("Prompt Back"). Matching ignores capitals and takes whole words only. The reader still shows the original text. The list applies to Kokoro voices, not the Apple fallback.

To see what Kokoro will say, `kokoro-bench` prints the phonemes for any text:

```bash
swift run -c release kokoro-bench "$HOME/Library/Application Support/PromptBack/kokoro-coreml" bm_daniel /tmp/out.wav "KelOS runs on PromptBack."
```

## Fallback voice

If Kokoro isn't set up or stops working, PromptBack reads with the best built-in Mac voice it finds (Apple's Premium voices, such as Serena, sound best) and shows a note in the panel. Apple voices aren't offered in the voice picker: they sound noticeably robotic next to Kokoro. To improve the fallback, download a Premium voice in System Settings > Accessibility > Spoken Content > System voice > Manage voices.

## Cloud voices (planned, opt-in)

See ARCHITECTURE.md, v0.3. Cloud voices cost per character and send text to the provider, so they'll stay off by default.
