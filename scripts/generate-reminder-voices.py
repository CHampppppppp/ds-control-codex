#!/usr/bin/env python3
"""Make the reminder clips in assets/reminders/<language>/ from assets/reminders/lines.json.

The clips are made offline with Kokoro-82M (Apache-2.0) and its built-in voices, and committed. The App only
plays the WAV files; it never synthesises speech. These tools are not dependencies of the App: install them in
a virtual environment of your own.

  pip install kokoro-onnx==0.6.1 'misaki[zh]==0.7.4' numpy
  # kokoro-v1.0.onnx and voices-v1.0.bin, from the releases of github.com/thewh1teagle/kokoro-onnx
  python3 scripts/generate-reminder-voices.py --models ~/kokoro                  # everything
  python3 scripts/generate-reminder-voices.py --models ~/kokoro --only en/water  # one line

Every clip is mono 16-bit PCM WAV, peak-normalised to -1 dBFS, with 40 ms of silence at each end.
"""

import argparse
import json
import wave
from pathlib import Path

import numpy as np
from kokoro_onnx import Kokoro
from misaki import zh

FOLDER = Path(__file__).resolve().parent.parent / "assets" / "reminders"
PEAK = 10 ** (-1 / 20)
PAD = 0.04
FLOOR = 0.004
# The App refuses a longer voice.
VOICE_SECONDS = 20


def speak(kokoro, chinese, language, voice, speed, text):
    if language == "zh-Hans":
        phonemes = chinese(text)
        phonemes = phonemes[0] if isinstance(phonemes, tuple) else phonemes
        return kokoro.create(phonemes, voice=voice, speed=speed, is_phonemes=True)
    return kokoro.create(text, voice=voice, speed=speed, lang="en-us")


def write(path, samples, rate):
    loud = np.flatnonzero(np.abs(samples) > FLOOR)
    if not len(loud):
        raise SystemExit(f"{path}: the clip is silent")
    samples = samples[loud[0]:loud[-1] + 1]
    pad = np.zeros(int(rate * PAD))
    samples = np.concatenate([pad, samples / np.abs(samples).max() * PEAK, pad])
    seconds = len(samples) / rate
    if seconds > VOICE_SECONDS:
        raise SystemExit(f"{path}: {seconds:.2f} s, over {VOICE_SECONDS} s; shorten the line")
    path.parent.mkdir(exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(np.round(samples * 32767).astype("<i2").tobytes())
    return seconds


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--models", type=Path, required=True, help="folder with kokoro-v1.0.onnx and voices-v1.0.bin")
    parser.add_argument("--only", action="append", help="<language>/<line> to make again; repeatable")
    args = parser.parse_args()

    config = json.loads((FOLDER / "lines.json").read_text(encoding="utf-8"))
    known = [f"{language}/{line}" for language, entry in config["languages"].items() for line in entry["lines"]]
    if unknown := set(args.only or []) - set(known):
        raise SystemExit(f"not in lines.json: {', '.join(sorted(unknown))}")

    models = args.models.expanduser()
    kokoro = Kokoro(str(models / "kokoro-v1.0.onnx"), str(models / "voices-v1.0.bin"))
    chinese = zh.ZHG2P()
    for name in args.only or known:
        language, line = name.split("/")
        entry = config["languages"][language]
        text = entry["lines"][line]
        samples, rate = speak(kokoro, chinese, language, entry["voice"], config["speed"], text)
        print(f"{name:26} {write(FOLDER / f'{name}.wav', samples, rate):5.2f}s  {text}")


if __name__ == "__main__":
    main()
