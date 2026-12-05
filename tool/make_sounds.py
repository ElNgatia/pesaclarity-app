"""Writes the "Your year" sounds in assets/sounds from plain sine waves.

The sounds are made here, by this script, from nothing but arithmetic: no
recording or sample library, so they carry no one else's rights (the
project's licence covers them). Run it again to change them:

    python3 tool/make_sounds.py

16-bit mono PCM WAV at 22,050 Hz, each under 25 KB.
"""
import math
import os
import struct
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "sounds")


def tone(freq, seconds, volume=0.5, decay=8.0, start=0.0):
    n = int(seconds * RATE)
    return [
        (start + i / RATE,
         volume * math.exp(-decay * i / RATE) * math.sin(2 * math.pi * freq * i / RATE)
         * min(1.0, i / (0.004 * RATE)))
        for i in range(n)
    ]


def mix(parts, seconds):
    buf = [0.0] * int(seconds * RATE)
    for part in parts:
        for t, v in part:
            i = int(t * RATE)
            if i < len(buf):
                buf[i] += v
    peak = max(1e-9, max(abs(v) for v in buf))
    scale = min(1.0, 0.8 / peak)
    return [v * scale for v in buf]


def write(name, samples):
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(v * 32767)) for v in samples))


def main():
    os.makedirs(OUT, exist_ok=True)
    # Reveal: two bell-like notes, E5 then B5, with a soft octave above.
    write("reveal.wav", mix([
        tone(659.25, 0.35, 0.5, 6),
        tone(1318.5, 0.35, 0.12, 9),
        tone(987.77, 0.4, 0.5, 6, start=0.09),
        tone(1975.5, 0.4, 0.1, 9, start=0.09),
    ], 0.5))
    # Tick: a very short high click.
    write("tick.wav", mix([tone(2200, 0.03, 0.4, 120)], 0.03))
    # Pop: a quick downward chirp with a bright top.
    pop = []
    phase = 0.0
    for i in range(int(0.12 * RATE)):
        f = 900 - 5000 * i / RATE
        phase += 2 * math.pi * max(f, 200) / RATE
        pop.append((i / RATE, 0.6 * math.exp(-30 * i / RATE) * math.sin(phase)))
    write("pop.wav", mix([pop, tone(3000, 0.05, 0.15, 80)], 0.12))


if __name__ == "__main__":
    main()
