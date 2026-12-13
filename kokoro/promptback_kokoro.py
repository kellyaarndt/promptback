#!/usr/bin/env python3
"""PromptBack's Kokoro helper: turns text into speech on this Mac.

PromptBack starts this as a child process and talks to it over stdin and stdout, one JSON
object per line. Nothing listens on the network.

  started:   {"ready": true, "voices": ["af_bella", "bf_emma", ...]}
  request:   {"id": 7, "text": "One sentence.", "voice": "bf_emma", "speed": 1.2}
  response:  {"id": 7, "path": ".../7.wav", "duration": 2.41,
              "words": [[start, end], ...]}   seconds for each spoken word
  failure:   {"id": 7, "error": "..."}

Usage: promptback_kokoro.py <models dir> <audio output dir>
"""
import json
import os
import sys
import warnings

warnings.filterwarnings("ignore")

MODEL = "kokoro-v1.0.fp16.onnx"
VOICES = "voices-v1.0.bin"


def spoken_words(timings):
    """Groups phoneme timings into words, split where the phoneme stream has a space."""
    words, start, end = [], None, None
    for t in timings:
        if t.phoneme.isspace():
            if start is not None:
                words.append([round(start, 3), round(end, 3)])
            start = None
            continue
        if start is None:
            start = t.start
        end = t.end
    if start is not None:
        words.append([round(start, 3), round(end, 3)])
    return words


def main():
    models, outdir = sys.argv[1], sys.argv[2]
    os.makedirs(outdir, exist_ok=True)

    import soundfile as sf
    from kokoro_onnx import Kokoro

    kokoro = Kokoro(os.path.join(models, MODEL), os.path.join(models, VOICES))
    english = sorted(v for v in kokoro.get_voices() if v[:3] in ("af_", "am_", "bf_", "bm_"))
    print(json.dumps({"ready": True, "voices": english}), flush=True)

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        req_id = None
        try:
            req = json.loads(line)
            req_id = req["id"]
            voice = req["voice"]
            if voice not in english:
                raise ValueError(f"unknown voice {voice}")
            speed = min(max(float(req.get("speed", 1.0)), 0.5), 2.0)
            lang = "en-gb" if voice.startswith("b") else "en-us"
            samples, rate, timings = kokoro.create_timed(req["text"], voice=voice, speed=speed, lang=lang)
            path = os.path.join(outdir, f"{int(req_id)}.wav")
            sf.write(path, samples, rate)
            print(json.dumps({"id": req_id, "path": path, "duration": len(samples) / rate,
                              "words": spoken_words(timings)}), flush=True)
        except Exception as e:  # report and keep serving
            print(json.dumps({"id": req_id, "error": str(e)}), flush=True)


if __name__ == "__main__":
    main()
