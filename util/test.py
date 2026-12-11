#!/usr/bin/env python3
"""
Plot a $readmemh-style .mem file (e.g. data/test_wave.mem for test_wave.sv).

Panels:
  1. Time-domain zoom of the first few cycles (hex codes on the left axis,
     optional DAC volts on the right axis)
  2. Wrap seam: last K samples followed by the first K samples, to confirm
     the table loops without a glitch
  3. Spectrum of the full table (should be a single line at 440 Hz)

Usage:
  python plot_mem.py                                  # defaults to data/test_wave.mem
  python plot_mem.py data/test_wave.mem --vref 2.5    # adds a DAC-volts axis
  python plot_mem.py my.mem --sr 8000 --f0 440 --cycles 3 --save wave.png
"""
import argparse
import numpy as np
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter


def read_mem(path):
    """Parse a $readmemh file: hex words, // comments, @addr directives, '_' separators."""
    mem, addr = {}, 0
    with open(path) as f:
        for line in f:
            line = line.split("//")[0].strip()
            if not line:
                continue
            for tok in line.split():
                if tok.startswith("@"):
                    addr = int(tok[1:], 16)
                    continue
                mem[addr] = int(tok.replace("_", ""), 16)
                addr += 1
    if not mem:
        raise ValueError(f"No data found in {path}")
    x = np.zeros(max(mem) + 1, dtype=np.int64)   # unwritten addresses -> 0
    for a, v in mem.items():
        x[a] = v
    return x


def main():
    p = argparse.ArgumentParser(description="Plot a .mem waveform table")
    p.add_argument("file", nargs="?", default="test_wave.mem")
    p.add_argument("--sr", type=float, default=8000, help="sample rate [Hz]")
    p.add_argument("--f0", type=float, default=440, help="tone frequency [Hz] (sets zoom length)")
    p.add_argument("--cycles", type=float, default=5, help="cycles shown in zoom plot")
    p.add_argument("--width", type=int, default=16, help="word width [bits]")
    p.add_argument("--signed", action="store_true", help="interpret words as two's complement")
    p.add_argument("--vref", type=float, default=None, help="DAC Vref -> adds volts axis")
    p.add_argument("--seam", type=int, default=30, help="samples each side of wrap seam")
    p.add_argument("--save", default=None, help="save figure to this file instead of only showing")
    args = p.parse_args()

    x = read_mem(args.file)
    N, sr, W = len(x), args.sr, args.width
    if args.signed:
        x = np.where(x >= 2 ** (W - 1), x - 2 ** W, x)

    # ---------- stats ----------
    steps = np.abs(np.diff(x))
    wrap_step = abs(int(x[0]) - int(x[-1]))
    X = np.fft.rfft(x - x.mean())            # rectangular window: table is an integer # of cycles
    f = np.fft.rfftfreq(N, 1 / sr)
    mag = np.abs(X)
    k_pk = int(np.argmax(mag))
    mag_db = 20 * np.log10(np.maximum(mag, 1e-12) / mag[k_pk])
    spur_db = np.max(np.delete(mag_db, k_pk)) if len(mag_db) > 1 else -np.inf

    fmt = (lambda v: f"{int(v)}") if args.signed else (lambda v: f"0x{int(v):0{(W + 3) // 4}X}")
    print(f"File        : {args.file}")
    print(f"Samples     : {N}  ({N / sr:.4f} s at {sr:g} Hz)")
    print(f"Min / Max   : {fmt(x.min())} / {fmt(x.max())}")
    print(f"Mean        : {x.mean():.2f}  ({fmt(round(x.mean()))})")
    print(f"Peak freq   : {f[k_pk]:.3f} Hz   (bin res {sr / N:.3f} Hz)")
    print(f"Worst spur  : {spur_db:.1f} dBc")
    print(f"Wrap step   : {wrap_step}  vs max in-table step {steps.max()}  -> "
          f"{'seamless' if wrap_step <= steps.max() * 1.01 else 'DISCONTINUITY at wrap'}")

    # ---------- plots ----------
    fig, axs = plt.subplots(3, 1, figsize=(11, 10))
    hexfmt = FuncFormatter(lambda v, _: fmt(v))

    def add_volts(ax):
        if args.vref is not None and not args.signed:
            s = args.vref / 2 ** W
            sec = ax.secondary_yaxis("right", functions=(lambda c: c * s, lambda v: v / s))
            sec.set_ylabel("DAC output [V]")

    def ref_lines(ax):
        if not args.signed:
            for lvl in (x.min(), (x.min() + x.max()) / 2, x.max()):
                ax.axhline(lvl, color="gray", lw=0.6, ls=":")

    # 1) zoom
    n_zoom = min(N, max(2, int(round(args.cycles * sr / args.f0))))
    n = np.arange(n_zoom)
    ax = axs[0]
    ax.plot(n / sr * 1e3, x[:n_zoom], ".-", ms=4, lw=0.8)
    ref_lines(ax)
    ax.yaxis.set_major_formatter(hexfmt)
    ax.set_xlabel("time [ms]")
    ax.set_ylabel("code")
    ax.set_title(f"First {n_zoom} samples (~{args.cycles:g} cycles of {args.f0:g} Hz)")
    ax.grid(alpha=0.3)
    add_volts(ax)

    # 2) wrap seam
    K = min(args.seam, N // 2)
    seam_y = np.concatenate([x[N - K:], x[:K]])
    seam_n = np.arange(-K, K)
    ax = axs[1]
    ax.plot(seam_n, seam_y, ".-", ms=4, lw=0.8)
    ax.axvline(-0.5, color="r", ls="--", lw=1, label=f"wrap: [{N - 1}] -> [0]")
    ref_lines(ax)
    ax.yaxis.set_major_formatter(hexfmt)
    ax.set_xlabel("sample index relative to wrap")
    ax.set_ylabel("code")
    ax.set_title("Wrap seam (last samples -> first samples)")
    ax.legend(loc="upper right")
    ax.grid(alpha=0.3)
    add_volts(ax)

    # 3) spectrum
    ax = axs[2]
    ax.plot(f, mag_db, lw=0.8)
    ax.plot(f[k_pk], 0, "rv", label=f"peak {f[k_pk]:.2f} Hz")
    ax.set_xlim(0, sr / 2)
    ax.set_ylim(max(-180, mag_db.min() - 10), 5)
    ax.set_xlabel("frequency [Hz]")
    ax.set_ylabel("magnitude [dBc]")
    ax.set_title(f"Spectrum of full table (N={N}, rectangular window, worst spur {spur_db:.1f} dBc)")
    ax.legend(loc="upper right")
    ax.grid(alpha=0.3)

    fig.suptitle(args.file)
    fig.tight_layout()
    if args.save:
        fig.savefig(args.save, dpi=150)
        print(f"Saved figure to {args.save}")
    plt.show()


if __name__ == "__main__":
    main()