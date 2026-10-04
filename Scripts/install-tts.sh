#!/bin/bash
# Installs the local neural voice.
#
# Kokoro runs offline and is the only way to get stress varying within a phrase;
# AVSpeechSynthesizer cannot do it at any setting. The cost is about 500MB and a
# Python environment, so it is opt-in rather than part of the app bundle.
#
# Everything lands in Application Support, not in the repo, and can be removed
# by deleting that one directory.
set -euo pipefail

TTS="$HOME/Library/Application Support/Goo/tts"
MODEL_RELEASE="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"

# uv fetches a matching Python and installs the packages. Installed for this
# user only, from its official installer, when it is not already here.
export PATH="$HOME/.local/bin:$PATH"
if ! command -v uv >/dev/null 2>&1; then
    echo "==> Installing uv (a Python package manager) into ~/.local/bin"
    curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh
fi

mkdir -p "$TTS"
cd "$TTS"

# Python 3.12 specifically: onnxruntime has no wheels for the newest releases,
# and uv will fetch a matching interpreter rather than using the system one.
echo "==> Creating the environment"
uv venv --python 3.12 venv

echo "==> Installing kokoro-onnx"
uv pip install --python "$TTS/venv/bin/python" kokoro-onnx soundfile

for file in kokoro-v1.0.onnx voices-v1.0.bin; do
    if [ -f "$TTS/$file" ]; then
        echo "==> $file already here"
        continue
    fi
    echo "==> Downloading $file"
    curl -fL --progress-bar -o "$TTS/$file" "$MODEL_RELEASE/$file"
done

echo "==> Checking it works"
"$TTS/venv/bin/python" - "$TTS" <<'PY'
import sys, time
from kokoro_onnx import Kokoro
base = sys.argv[1]
started = time.time()
kokoro = Kokoro(f"{base}/kokoro-v1.0.onnx", f"{base}/voices-v1.0.bin")
samples, rate = kokoro.create("Ready when you are.", voice="af_heart", speed=1.0, lang="en-us")
print(f"    synthesized {len(samples)/rate:.2f}s of audio in {time.time()-started:.2f}s")
PY

echo
echo "==> Done. Goo switches to the natural voice by itself. You can close this window."
du -sh "$TTS"
