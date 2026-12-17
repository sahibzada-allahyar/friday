"""Build synthetic overlapping voices locally with already installed system voices."""
import array
import math
from pathlib import Path
import subprocess
import sys
import wave

if len(sys.argv) != 2:
    sys.exit('Provide a new folder for generated audio.')
root = Path(sys.argv[1])
root.mkdir(exist_ok=False)
rate = 16000
voices = ["Samantha", "Daniel", "Tessa"]
catalog = subprocess.check_output(["/usr/bin/say", "-v", "?"], text=True).splitlines()
if not all(any(line.startswith(v + " ") for line in catalog) for v in voices):
    sys.exit("Missing test voice. No downloads attempted.")


def speech(voice, line):
    source = root / "sample.wav"
    subprocess.run(["/usr/bin/say", "-v", voice, "-r", "170", "--file-format=WAVE",
                    "--data-format=LEI16@16000", "-o", str(source), line], check=True)
    with wave.open(str(source)) as audio:
        if audio.getparams()[:3] != (1, 2, rate) or not audio.getnframes():
            sys.exit("No compatible speech synthesized for " + voice)
        samples = array.array("h", audio.readframes(audio.getnframes()))
    source.unlink()
    if max(map(abs, samples)) <= 400:
        sys.exit("Silent voice fixture for " + voice)
    first = next(i for i, x in enumerate(samples) if abs(x) > 400)
    last = len(samples) - next(i for i, x in enumerate(reversed(samples)) if abs(x) > 400)
    body = samples[first:last]
    rms = math.sqrt(sum(x * x for x in body) / len(body))
    return [x / rms for x in body]


for i, voice in enumerate(voices):
    command = speech(voice, ["Stop.", "Cancel.", "Please stop."][i])
    other = speech(voices[(i + 1) % len(voices)],
                   ["The morning is clear.", "The green one is here.", "What time is it?"][i])
    for kind, signal, noise in [("solo", 1, 0), ("soft", 1, 0.25), ("equal", 1, 1), ("control", 0, 1)]:
        row = [0.0] * (4 * rate)
        for words, gain, start in [(command, signal, 850), (other, noise, 540)]:
            offset = rate * start // 1000
            if len(words) + offset > 3 * rate:
                sys.exit("Fixture too long for the observation window.")
            for n, value in enumerate(words):
                row[offset + n] += value * gain
        scale = min(2000, 30000 / max(map(abs, row)))
        with wave.open(str(root / f"{kind}-{i}.wav"), "wb") as target:
            target.setparams((1, 2, rate, 0, "NONE", "NONE"))
            target.writeframes(array.array("h", (round(v * scale) for v in row)).tobytes())
