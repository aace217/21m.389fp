#!/usr/bin/env python3
"""Cocotb/vicoco testbench for test_wave (through sim/tb_test_wave.sv).

test_wave is a 440 Hz sine (data/test_wave.mem: 8000 signed two's-complement
samples = 1 s at 8 kHz) read out at CLK_HZ*440/(SR*FREQ_HZ) clocks per sample
with a one-clock valid_out strobe.

  test_reset_state        in reset: valid_out low, sample at 0
  test_valid_rate         (real 74.25 MHz instance) valid_out is one clock
                          wide, pulses are exactly 9281 clocks apart, the first
                          one comes within one sample period, and the implied
                          tone is 440 Hz (+/-0.1%)
  test_samples_match_file (fast instance, 8 clocks/sample) two full passes of
                          the table match data/test_wave.mem exactly, in order,
                          from entry 0 -- including the 7999 -> 0 wraparound
  test_sine_properties    the .mem file itself: signed, centered at 0, peak
                          0x4000 either side, and exactly 440 cycles per 8000
                          samples (counted by rising zero crossings)
  test_freq_scaling       (880 Hz instance) the read rate doubles (4 clocks per
                          sample) and the content is unchanged
  test_reset_mid_stream   a reset in the middle of a pass drops valid, returns
                          sample to 0, and restarts at entry 0

Must match tb_test_wave.sv. The testbench clock is 74.25 MHz (13468 ps).
"""
import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer, with_timeout
from cocotb.utils import get_sim_time

from vicoco.runner import get_runner

PROJ_PATH = Path(__file__).resolve().parent.parent

CLK_PERIOD_PS = 13468            # 74.25 MHz (74.2501 MHz after rounding)
CLK_PERIOD_NS = CLK_PERIOD_PS / 1000
N_SAMPLES = 8000
BIAS = 0                      # signed, centered at 0 (max5216_tx adds the DAC bias)
PEAK = 0x4000

CYCLES_REAL = 9281               # 74_250_000 * 440 // (8000 * 440)
CYCLES_FAST = 8                  # 64_000 * 440 // (8000 * 440)
CYCLES_OCT = 4                   # 64_000 * 440 // (8000 * 880)


def load_mem(path):
    """Raw 16-bit words (two's-complement bit patterns, as the DUT outputs them)
    from a .mem file, one hex word per line."""
    return [int(line, 16) for line in open(path) if line.strip()]


async def start_clock(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_PS, units="ps").start())


async def reset(dut, cycles=5):
    dut.rst.value = 1
    await ClockCycles(dut.clk, cycles)
    dut.rst.value = 0


async def collect(valid, sample, n, period_ns):
    """Capture n pulses of `valid`. Returns (times_ps, widths_ps, samples).
    Only wakes on valid edges, so long gaps between samples stay cheap. Each
    wait is capped at 3 sample periods so a wrong rate fails fast."""
    times, widths, samples = [], [], []
    for i in range(n):
        try:
            await with_timeout(RisingEdge(valid), 3 * period_ns, "ns")
        except TimeoutError:  # cocotb's SimTimeoutError subclasses this
            raise AssertionError(
                f"no valid pulse within {3 * period_ns:.0f} ns (3 sample "
                f"periods) while waiting for pulse {i}")
        t_rise = get_sim_time(units="ps")
        await Timer(1, units="ns")          # let sample settle, still inside the pulse
        assert sample.value.is_resolvable, (
            f"sample has X/Z bits while valid is high: {sample.value}")
        samples.append(int(sample.value))
        await FallingEdge(valid)
        times.append(t_rise)
        widths.append(get_sim_time(units="ps") - t_rise)
    return times, widths, samples


@cocotb.test()
async def test_reset_state(dut):
    await start_clock(dut)
    dut.rst.value = 1
    await ClockCycles(dut.clk, 10)
    for name in ("", "_fast", "_oct"):
        v = getattr(dut, "valid_out" if name == "" else f"valid{name}")
        s = getattr(dut, "sample" if name == "" else f"sample{name}")
        assert v.value.is_resolvable and int(v.value) == 0, (
            f"valid{name} is {v.value} in reset, expected 0")
        assert s.value.is_resolvable and int(s.value) == BIAS, (
            f"sample{name} is {s.value} in reset, expected 0")
    dut.rst.value = 0


@cocotb.test()
async def test_valid_rate(dut):
    await start_clock(dut)
    await reset(dut)

    n = 8
    period_ns = CYCLES_REAL * CLK_PERIOD_NS
    times, widths, _ = await collect(dut.valid_out, dut.sample, n, period_ns)

    # valid_out is a single-clock pulse
    for i, w in enumerate(widths):
        assert w == CLK_PERIOD_PS, (
            f"pulse {i} is {w} ps wide, expected {CLK_PERIOD_PS} ps (one clock)")

    # first pulse shows up within about one sample period of leaving reset
    assert times[0] < 1.1 * period_ns * 1000, (
        f"first valid_out came at {times[0]} ps, expected within "
        f"~{period_ns * 1000:.0f} ps")

    # pulses are exactly CYCLES_REAL clocks apart
    gaps = [b - a for a, b in zip(times, times[1:])]
    for i, g in enumerate(gaps):
        assert g == CYCLES_REAL * CLK_PERIOD_PS, (
            f"gap {i} is {g / CLK_PERIOD_PS:.2f} clocks, expected {CYCLES_REAL}")

    # implied tone: the table holds 440 cycles per 8000 samples
    sample_hz = 1e12 / (sum(gaps) / len(gaps))
    tone_hz = sample_hz * 440 / N_SAMPLES
    dut._log.info(f"sample rate {sample_hz:.2f} Hz, tone {tone_hz:.3f} Hz")
    assert abs(tone_hz - 440) / 440 < 0.001, f"tone is {tone_hz:.3f} Hz, expected 440 Hz"


@cocotb.test()
async def test_samples_match_file(dut):
    expected = load_mem(PROJ_PATH / "data" / "test_wave.mem")
    assert len(expected) == N_SAMPLES, (
        f"data/test_wave.mem has {len(expected)} samples but N_SAMPLES is {N_SAMPLES}")

    await start_clock(dut)
    await reset(dut)

    n = 2 * N_SAMPLES + 100                      # two full passes plus a bit
    times, widths, got = await collect(dut.valid_fast, dut.sample_fast, n,
                                       CYCLES_FAST * CLK_PERIOD_NS)

    for i, w in enumerate(widths):
        assert w == CLK_PERIOD_PS, f"fast pulse {i} is {w} ps wide, expected one clock"
    gaps = {b - a for a, b in zip(times, times[1:])}
    assert gaps == {CYCLES_FAST * CLK_PERIOD_PS}, (
        f"fast pulse gaps are not all {CYCLES_FAST} clocks: {sorted(gaps)} ps")

    bad = [(k, g, expected[k % N_SAMPLES]) for k, g in enumerate(got)
           if g != expected[k % N_SAMPLES]]
    assert not bad, (
        f"{len(bad)} of {n} samples differ from the file (stream k should equal "
        f"file[k % {N_SAMPLES}]); first: k={bad[0][0]} got 0x{bad[0][1]:04x} "
        f"expected 0x{bad[0][2]:04x}")
    dut._log.info(f"{n} samples match data/test_wave.mem, wrapping at {N_SAMPLES}")


@cocotb.test()
async def test_sine_properties(dut):
    raw = load_mem(PROJ_PATH / "data" / "test_wave.mem")
    assert len(raw) == N_SAMPLES
    vals = [v - 0x10000 if v & 0x8000 else v for v in raw]   # to signed

    assert min(vals) == BIAS - PEAK and max(vals) == BIAS + PEAK, (
        f"range is {min(vals)}..{max(vals)}, expected "
        f"{BIAS - PEAK}..{BIAS + PEAK}")
    assert abs(sum(vals) / len(vals) - BIAS) < 1, "mean is not 0 (signal not centered)"

    # rising zero crossings of (v - BIAS), counting the wrap back to entry 0
    s = [v - BIAS for v in vals]
    crossings = sum(1 for k in range(N_SAMPLES)
                    if s[k - 1] < 0 <= s[k])
    assert crossings == 440, f"{crossings} cycles per {N_SAMPLES} samples, expected 440"


@cocotb.test()
async def test_freq_scaling(dut):
    expected = load_mem(PROJ_PATH / "data" / "test_wave.mem")

    await start_clock(dut)
    await reset(dut)

    n = 300
    times, widths, got = await collect(dut.valid_oct, dut.sample_oct, n,
                                       CYCLES_OCT * CLK_PERIOD_NS)
    gaps = {b - a for a, b in zip(times, times[1:])}
    assert gaps == {CYCLES_OCT * CLK_PERIOD_PS}, (
        f"880 Hz pulse gaps are not all {CYCLES_OCT} clocks: {sorted(gaps)} ps "
        f"(should be half the 440 Hz spacing of {CYCLES_FAST} clocks)")
    assert got == expected[:n], "880 Hz instance reads different content than 440 Hz"


@cocotb.test()
async def test_reset_mid_stream(dut):
    expected = load_mem(PROJ_PATH / "data" / "test_wave.mem")

    await start_clock(dut)
    await reset(dut)

    # run well into the table (entry ~100), then reset
    await collect(dut.valid_fast, dut.sample_fast, 100, CYCLES_FAST * CLK_PERIOD_NS)
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    assert int(dut.valid_fast.value) == 0, "valid_fast not low during reset"
    assert int(dut.sample_fast.value) == BIAS, "sample_fast not back to 0 in reset"
    dut.rst.value = 0

    _, _, got = await collect(dut.valid_fast, dut.sample_fast, 20,
                              CYCLES_FAST * CLK_PERIOD_NS)
    assert got == expected[:20], (
        f"after reset the stream should restart at entry 0; got {got[:4]} "
        f"expected {expected[:4]}")


def test_test_wave():
    sources = [
        PROJ_PATH / "hdl" / "xilinx_single_port_ram_read_first.v",
        PROJ_PATH / "hdl" / "test_wave.sv",
        PROJ_PATH / "sim" / "tb_test_wave.sv",
    ]
    toplevel = "tb_test_wave"

    # No parameters= here: tb_test_wave.sv sets them (see its header comment).
    runner = get_runner(os.getenv("SIM", "vivado"))
    runner.build(
        sources=sources,
        hdl_toplevel=toplevel,
        always=True,
        timescale=("1ns", "1ps"),
        waves=False,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module=Path(__file__).resolve().stem,
        hdl_toplevel_lang="verilog",
        waves=False,
    )


if __name__ == "__main__":
    test_test_wave()
