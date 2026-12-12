#!/usr/bin/env python3
"""Generate data/test_wave.mem for test_wave.sv.

8000 samples = 1 s of a 440 Hz sine at 8 kHz (exactly 440 cycles -> seamless wrap),
unsigned offset-binary: 0x8000 + 0x4000*sin(2*pi*440*n/8000), range 0x4000..0xC000.
One 16-bit hex word per line for $readmemh.
"""
import math
import os

N_SAMPLES = 8000
SR        = 8000
F_TONE    = 440
BIAS      = 0x8000   # half of full scale
AMP       = 0x4000   # quarter of full scale
OUTFILE   = os.path.join("data", "test_wave.mem")

os.makedirs(os.path.dirname(OUTFILE), exist_ok=True)

with open(OUTFILE, "w") as f:
    for n in range(N_SAMPLES):
        v = int(round(BIAS + AMP * math.sin(2 * math.pi * F_TONE * n / SR)))
        v = max(0, min(0xFFFF, v))          # safety clamp (never triggers here)
        f.write(f"{v:04X}\n")

print(f"Wrote {N_SAMPLES} samples to {OUTFILE}")