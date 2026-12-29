#!/usr/bin/env python3
"""Build the two original stereo convolution kernels used by Room.c."""
import math
from pathlib import Path
from random import Random
import sys
import wave

RATE = 48000


def render(distant):
    # Room.c adds 1024 samples of latency and applies its own time windows:
    # near ends at 184 ms, far fades in from 55 to 175 ms. Leave the first
    # 1024 samples empty as well, so percussion attacks stay completely dry.
    count = 312000 if distant else 11040
    rng = Random(74849 if distant else 19217)
    left, right = [0.0] * count, [0.0] * count
    # Each surface returns a small cluster. A spaced pair gets the same
    # arrival with a signed interaural delay, level difference and scatter.
    start = 0.060 if distant else 0.023
    end = 0.235 if distant else 0.085
    for j in range(72 if distant else 37):
        age = (j + rng.random()) / (72 if distant else 37)
        at = round(RATE * (start + (end - start) * age))
        side = rng.uniform(-0.94, 0.94)
        lag = round(28 * side)
        level = (0.48 if distant else 1.0) * math.exp(-2.6 * age)
        for k in range(6):
            tap = at + round(k * rng.uniform(4, 23))
            amp = level if k == 0 else level * rng.uniform(-0.45, 0.45) / math.sqrt(k)
            left[tap + lag] += amp * (1 - 0.32 * side)
            right[tap - lag] += amp * (1 + 0.32 * side)

    # The stochastic field builds as paths multiply. A shared component
    # keeps a stable centre while the lateral reflections decorrelate.
    mix_time = 0.105 if distant else 0.028
    rt60 = 7.8 if distant else 0.245
    for i in range(round(start * RATE), count):
        t = i / RATE - start
        build = min(1.0, t / mix_time)
        fade = min(1.0, (count - i) / (RATE * (0.35 if distant else 0.035)))
        envelope = (0.16 if distant else 0.15) * 10 ** (-3 * t / rt60)
        envelope *= build * (2 - build) * fade * fade
        mid = 0.41 * (rng.random() + rng.random() - 1)
        left[i] += envelope * (mid + rng.random() + rng.random() - 1)
        right[i] += envelope * (mid + rng.random() + rng.random() - 1)

    # Gentle wall absorption. The late path gets additional time-varying
    # air absorption in Room.c. Match channel energy after filtering.
    pole = 1 - math.exp(-math.tau * (7800 if distant else 11200) / RATE)
    dc = 1 - math.exp(-math.tau * 52 / RATE)
    for channel in (left, right):
        low = bias = 0.0
        for i, x in enumerate(channel):
            low += pole * (x - low)
            bias += dc * (low - bias)
            channel[i] = low - bias
        scale = 1 / math.sqrt(sum(x * x for x in channel))
        for i, x in enumerate(channel):
            channel[i] = x * scale
    return left, right


def write(path, distant):
    left, right = render(distant)
    peak = max(max(map(abs, left)), max(map(abs, right)))
    scale = 0.85 * (2**23 - 1) / peak
    pcm = bytearray()
    for pair in zip(left, right):
        for x in pair:
            pcm.extend(round(x * scale).to_bytes(3, "little", signed=True))
    with wave.open(str(path), "wb") as output:
        output.setparams((2, 3, RATE, 0, "NONE", "not compressed"))
        output.writeframes(pcm)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 MakeRoom.py DEST_FOLDER")
    destination = Path(sys.argv[1])
    destination.mkdir(parents=True, exist_ok=True)
    write(destination / "Near.wav", False)
    write(destination / "Far.wav", True)
