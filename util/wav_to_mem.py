import struct
from fractions import Fraction
import numpy as np
from scipy.signal import resample_poly

# Converts a WAV file into a .mem file of 16-bit signed (Q15) mono samples,
# one 4-digit hex word per line. Handles 8/16/24/32-bit PCM and 32-bit float
# WAVs (the stdlib wave module can't open float files). Stereo is mixed down
# to mono. The signal is NOT normalized: full scale (+/-1.0) maps to +/-32767.
INPUT = "crumble.wav"
OUTPUT = "../data/crumble.mem"
TARGET_RATE = 16000     # output sample rate in Hz; None = keep the file's native rate
MAX_SAMPLES = None      # truncate after downsampling; None = keep everything

def read_wav(path):
    """Return (samples as float in [-1, 1] with shape (n, channels), rate)."""
    data = open(path, "rb").read()
    assert data[:4] == b"RIFF" and data[8:12] == b"WAVE", "not a WAV file"
    fmt = None
    pcm = None
    i = 12
    while i + 8 <= len(data):
        cid = data[i:i + 4]
        size = struct.unpack("<I", data[i + 4:i + 8])[0]
        body = data[i + 8:i + 8 + size]
        if cid == b"fmt ":
            fmt_body = body
            fmt = struct.unpack("<HHIIHH", body[:16])
        elif cid == b"data":
            pcm = body
        i += 8 + size + (size & 1)  # chunks are word-aligned
    tag, channels, rate, _, _, bits = fmt

    if tag == 0xFFFE:  # WAVE_FORMAT_EXTENSIBLE: real tag is the subformat GUID's first 2 bytes
        tag = struct.unpack("<H", fmt_body[24:26])[0]

    if tag == 3 and bits == 32:
        x = np.frombuffer(pcm, dtype="<f4").astype(np.float64)
    elif tag == 1 and bits == 8:
        x = (np.frombuffer(pcm, dtype=np.uint8).astype(np.float64) - 128) / 128
    elif tag == 1 and bits == 16:
        x = np.frombuffer(pcm, dtype="<i2").astype(np.float64) / 32768
    elif tag == 1 and bits == 24:
        b = np.frombuffer(pcm[:len(pcm) // 3 * 3], dtype=np.uint8).reshape(-1, 3)
        v = b[:, 0].astype(np.int32) | (b[:, 1].astype(np.int32) << 8) | (b[:, 2].astype(np.int32) << 16)
        v = np.where(v & 0x800000, v - 0x1000000, v)
        x = v.astype(np.float64) / 8388608
    elif tag == 1 and bits == 32:
        x = np.frombuffer(pcm, dtype="<i4").astype(np.float64) / 2147483648
    else:
        raise ValueError("unsupported WAV format: tag=%d bits=%d" % (tag, bits))

    n = len(x) // channels
    return x[:n * channels].reshape(n, channels), rate

x, rate = read_wav(INPUT)
x = x.mean(axis=1)  # mono

if TARGET_RATE is not None and TARGET_RATE != rate:
    # Rational resample (e.g. 44100 -> 16000 is 160/441), with anti-alias filtering
    ratio = Fraction(TARGET_RATE, rate)
    x = resample_poly(x, ratio.numerator, ratio.denominator)
    rate = TARGET_RATE
if MAX_SAMPLES is not None:
    x = x[:MAX_SAMPLES]

samples = np.clip(np.round(x * 32767), -32768, 32767).astype(np.int64)

with open(OUTPUT, "w") as f:
    for s in samples:
        f.write(format(int(s) & 0xFFFF, "04x") + "\n")

print("%s -> %s: %d samples @ %d Hz (%.2f s), %.1f KB, peak %d" % (
    INPUT, OUTPUT, len(samples), rate, len(samples) / rate,
    len(samples) * 2 / 1024, np.abs(samples).max()))
