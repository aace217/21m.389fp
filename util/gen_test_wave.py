#!/usr/bin/env python3
"""Generate data/test_wave.mem: 1 s of a 440 Hz sine at 8 kHz (8000 samples,
exactly 440 cycles so the wrap is seamless).

Samples are signed 16-bit two's complement, centered at 0, peak 0x4000
(a quarter of full scale), one 4-digit hex word per line. Signed to match
sound.sv / fir_128; max5216_tx adds the DAC bias itself.

Usage: python util/gen_test_wave.py [output_path]   (default data/test_wave.mem)
"""
import math
import sys
from pathlib import Path

N_SAMPLES = 8000
SR = 8000
FREQ_HZ = 440
PEAK = 0x4000

out = Path(sys.argv[1]) if len(sys.argv) > 1 else \
    Path(__file__).resolve().parent.parent / "data" / "test_wave.mem"

words = [round(PEAK * math.sin(2 * math.pi * FREQ_HZ * n / SR)) & 0xFFFF
         for n in range(N_SAMPLES)]
out.write_text("".join(f"{w:04X}\n" for w in words))
print(f"wrote {len(words)} samples to {out}")
