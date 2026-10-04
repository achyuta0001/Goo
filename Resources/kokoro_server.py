"""Keeps Kokoro loaded and synthesizes on demand.

Loading a 310MB ONNX model takes seconds, so the model is loaded once and the
process stays alive for the session. One JSON request per line on stdin, one
JSON reply per line on stdout.

    {"text": "hello there", "voice": "af_heart", "speed": 1.0}
    {"ok": true, "path": "/tmp/goo-tts/ab12.wav", "seconds": 1.4, "synth": 0.6}
"""

import json
import os
import sys
import tempfile
import time
import uuid

OUT_DIR = os.path.join(tempfile.gettempdir(), "goo-tts")


def reply(payload):
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def main():
    if len(sys.argv) < 3:
        reply({"ok": False, "error": "usage: kokoro_server.py MODEL VOICES"})
        return 2

    model_path, voices_path = sys.argv[1], sys.argv[2]
    os.makedirs(OUT_DIR, exist_ok=True)

    # Anything the library prints on import would corrupt the protocol, so the
    # load happens with stdout pointed at stderr.
    real_stdout = sys.stdout
    sys.stdout = sys.stderr
    try:
        import soundfile as sf
        from kokoro_onnx import Kokoro

        started = time.time()
        kokoro = Kokoro(model_path, voices_path)
        load_seconds = time.time() - started
    except Exception as exc:  # noqa: BLE001 - reported to the client verbatim
        sys.stdout = real_stdout
        reply({"ok": False, "error": f"{type(exc).__name__}: {exc}"})
        return 1
    sys.stdout = real_stdout

    reply({"ok": True, "ready": True, "load": round(load_seconds, 2)})

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except json.JSONDecodeError:
            reply({"ok": False, "error": "bad json"})
            continue

        if request.get("quit"):
            return 0

        text = (request.get("text") or "").strip()
        if not text:
            reply({"ok": False, "error": "empty text"})
            continue

        try:
            started = time.time()
            samples, rate = kokoro.create(
                text,
                voice=request.get("voice", "af_heart"),
                speed=float(request.get("speed", 1.0)),
                lang="en-us",
            )
            synth_seconds = time.time() - started

            path = os.path.join(OUT_DIR, f"{uuid.uuid4().hex}.wav")
            sf.write(path, samples, rate)
            reply({
                "ok": True,
                "path": path,
                "seconds": round(len(samples) / rate, 3),
                "synth": round(synth_seconds, 3),
            })
        except Exception as exc:  # noqa: BLE001 - one bad line must not kill the worker
            reply({"ok": False, "error": f"{type(exc).__name__}: {exc}"})

    return 0


if __name__ == "__main__":
    sys.exit(main())
