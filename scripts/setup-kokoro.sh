#!/bin/bash
# Sets up Kokoro, the natural-sounding on-device voice, for PromptBack.
#
#   scripts/setup-kokoro.sh
#
# Downloads about 250 MB (about 350 MB on disk) into ~/Library/Application Support/PromptBack/kokoro:
#   - a Python environment with kokoro-onnx and onnxruntime (from PyPI)
#   - the Kokoro v1.0 model (fp16 ONNX, 163.5 MB) and voices (28.2 MB), from the
#     kokoro-onnx GitHub release, checked against known SHA-256 hashes
# Safe to run again: finished steps are skipped. Delete that folder to remove it all.
# Needs Python 3.10 to 3.12 (for example: brew install python@3.12) and Apple Silicon.
set -euo pipefail

cd "$(dirname "$0")/.."
DIR="$HOME/Library/Application Support/PromptBack/kokoro"
MODELS="$DIR/models"
RELEASE="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1"
MODEL_SHA="f3a290d384fbb27966d462905c71a46cef9e5fd00516b40df32a0b4afe77ac96"
VOICES_SHA="bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d"

PY=""
for c in python3.12 python3.11 python3.10 /opt/homebrew/bin/python3.12 /opt/homebrew/bin/python3.11; do
  if command -v "$c" >/dev/null 2>&1; then PY="$(command -v "$c")"; break; fi
done
[ -n "$PY" ] || { echo "Need Python 3.10 to 3.12. Try: brew install python@3.12" >&2; exit 1; }

mkdir -p "$MODELS"

if [ ! -x "$DIR/venv/bin/python" ]; then
  echo "Creating Python environment with $PY"
  "$PY" -m venv "$DIR/venv"
fi
"$DIR/venv/bin/python" -m pip install -q --upgrade pip
"$DIR/venv/bin/python" -m pip install -q "kokoro-onnx==0.6.1" "soundfile==0.14.0"

fetch() { # file, sha256
  local f="$1" sha="$2"
  if [ -f "$MODELS/$f" ] && [ "$(shasum -a 256 "$MODELS/$f" | cut -d' ' -f1)" = "$sha" ]; then
    echo "Have $f"; return
  fi
  echo "Downloading $f"
  curl -fL --progress-bar -o "$MODELS/$f.part" "$RELEASE/$f"
  [ "$(shasum -a 256 "$MODELS/$f.part" | cut -d' ' -f1)" = "$sha" ] || { rm -f "$MODELS/$f.part"; echo "Checksum mismatch for $f" >&2; exit 1; }
  mv "$MODELS/$f.part" "$MODELS/$f"
}
fetch kokoro-v1.0.fp16.onnx "$MODEL_SHA"
fetch voices-v1.0.bin "$VOICES_SHA"

cp kokoro/promptback_kokoro.py "$DIR/promptback_kokoro.py"
echo "Kokoro is ready. Restart PromptBack and pick a Kokoro voice in Settings."
