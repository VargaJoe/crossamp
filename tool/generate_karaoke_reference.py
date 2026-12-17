"""Generate disposable, owned 20-minute source-clock/render timing fixtures."""
import argparse
import array
import math
from pathlib import Path
import wave

parser = argparse.ArgumentParser()
parser.add_argument("directory", type=Path)
args = parser.parse_args()
args.directory.mkdir(parents=True, exist_ok=True)
wav = args.directory / "reference.wav"
lrc = args.directory / "reference.lrc"
if wav.exists() or lrc.exists():
    raise SystemExit("Refusing to overwrite an existing reference fixture")
rate = 8000
second = array.array("h", (
    round(2000 * math.sin(2 * math.pi * 220 * frame / rate)
          + (3000 if frame % 4000 < 20 else 0))
    for frame in range(rate)))
with wave.open(str(wav), "wb") as output:
    output.setnchannels(1)
    output.setsampwidth(2)
    output.setframerate(rate)
    for _ in range(1220):
        output.writeframesraw(second.tobytes())
with lrc.open("w", encoding="utf-8") as output:
    output.write("[ti:CrossAmp generated reference]\n[ar:CrossAmp fixture]\n[offset:0]\n")
    for cue in range(2440):
        ms = cue * 500
        output.write(f"[{ms // 60000:02d}:{ms // 1000 % 60:02d}.{ms % 1000:03d}]Reference cue {cue}\n")
print(f"Generated {wav.stat().st_size} audio bytes and 2440 lyric cues")
