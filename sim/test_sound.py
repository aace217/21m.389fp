#!/usr/bin/env python3
"""Cocotb/vicoco testbench for sound (through sim/tb_sound.sv).

Checks that the module streams samples out of its BRAM and pulses valid_out
at the sample rate:

  test_valid_rate          valid_out pulses are one clock wide, spaced
                           CLK_HZ / SR cycles apart (within 1%), and sample
                           has no X/Z bits when valid
  test_samples_match_file  the streamed samples match data/crumble.mem. The
                           BRAM's read latency means the stream can be shifted
                           by a few addresses relative to the file; that is
                           accepted, so the test only requires the stream to
                           equal the file at *some* small constant offset.

Must match tb_sound.sv: CLK_HZ = 100 MHz, N_SAMPLES = 53917, and two DUTs:
SR = 16000 (rate test) and SR = 1.6 MHz (content test: the file opens with
~286 silent samples, too many cycles at the real rate for lab-bc).
"""
import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer, with_timeout
from cocotb.utils import get_sim_time

from vicoco.runner import get_runner

PROJ_PATH = Path(__file__).resolve().parent.parent

CLK_HZ = 100_000_000
CLK_PERIOD_NS = 1_000_000_000 // CLK_HZ
N_SAMPLES = 53917
SR = 16000
SR_FAST = 1_600_000

def sample_period_ns(sr):
    return (CLK_HZ // sr) * CLK_PERIOD_NS   # 62500 ns at 16 kHz, 620 ns at 1.6 MHz

SAMPLE_PERIOD_NS = sample_period_ns(SR)

RATE_TOLERANCE = 0.01   # +/-1% on the pulse spacing
MAX_OFFSET = 8          # largest read-latency shift (in samples) to accept


def load_mem(path):
    """Signed 16-bit values from a .mem file (one hex word per line)."""
    vals = []
    for line in open(path):
        line = line.strip()
        if line:
            v = int(line, 16)
            vals.append(v - 0x10000 if v & 0x8000 else v)
    return vals


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, units="ns").start())
    dut.rst.value = 1
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0


async def collect(valid, sample, n, period_ns):
    """Capture n pulses of `valid`. Returns (times_ns, widths_ns, samples).
    Only wakes on valid edges, so long gaps between samples stay cheap. Each
    wait is capped at 3 sample periods so a wrong rate fails fast."""
    times, widths, samples = [], [], []
    for i in range(n):
        try:
            await with_timeout(RisingEdge(valid), 3 * period_ns, "ns")
        except TimeoutError:  # cocotb's SimTimeoutError subclasses this
            raise AssertionError(
                f"no valid pulse within {3 * period_ns} ns (3 sample periods) "
                f"while waiting for pulse {i}")
        t_rise = get_sim_time(units="ns")
        await Timer(1, units="ns")          # let sample settle, still inside the pulse
        assert sample.value.is_resolvable, (
            f"sample has X/Z bits while valid is high: {sample.value}")
        samples.append(sample.value.to_signed())
        await FallingEdge(valid)
        times.append(t_rise)
        widths.append(get_sim_time(units="ns") - t_rise)
    return times, widths, samples


@cocotb.test()
async def test_valid_rate(dut):
    await reset(dut)

    n = 20
    times, widths, _ = await collect(dut.valid_out, dut.sample, n, SAMPLE_PERIOD_NS)

    # valid_out is a single-clock pulse
    for i, w in enumerate(widths):
        assert w == CLK_PERIOD_NS, (
            f"pulse {i} is {w} ns wide, expected {CLK_PERIOD_NS} ns (one clock)")

    # first pulse shows up within about one sample period of leaving reset
    assert times[0] < 1.5 * SAMPLE_PERIOD_NS, (
        f"first valid_out came at {times[0]} ns, expected within "
        f"~{SAMPLE_PERIOD_NS} ns")

    # pulses are spaced at the sample rate
    gaps = [b - a for a, b in zip(times, times[1:])]
    lo = SAMPLE_PERIOD_NS * (1 - RATE_TOLERANCE)
    hi = SAMPLE_PERIOD_NS * (1 + RATE_TOLERANCE)
    for i, g in enumerate(gaps):
        assert lo <= g <= hi, (
            f"gap {i} is {g} ns ({1e9 / g:.1f} Hz); expected {SAMPLE_PERIOD_NS} ns "
            f"({SR} Hz) +/-{RATE_TOLERANCE:.0%}")
    avg = sum(gaps) / len(gaps)
    dut._log.info(f"avg spacing {avg:.0f} ns -> {1e9 / avg:.1f} Hz (target {SR} Hz)")


@cocotb.test()
async def test_samples_match_file(dut):
    expected = load_mem(PROJ_PATH / "data" / "crumble.mem")
    assert len(expected) == N_SAMPLES, (
        f"data/crumble.mem has {len(expected)} samples but N_SAMPLES is {N_SAMPLES}")

    await reset(dut)

    # crumble.mem starts with ~286 samples of digital silence, then ~700 samples
    # of near-silence (+/-1), so capture well past both to get real content to
    # match against (fast DUT, so this is only ~93K cycles)
    n = 1500
    _, _, got = await collect(dut.valid_fast, dut.sample_fast, n,
                              sample_period_ns(SR_FAST))

    assert len(set(got)) > 100, (
        "captured window is nearly constant, so it can't confirm the content")

    # Accept any small constant offset between the stream and the file
    # (got[k] == expected[k + offset]), for read-latency alignment.
    matching = []
    for offset in range(-MAX_OFFSET, MAX_OFFSET + 1):
        pairs = [(g, expected[k + offset]) for k, g in enumerate(got)
                 if 0 <= k + offset < N_SAMPLES]
        if len(pairs) > n // 2 and all(g == e for g, e in pairs):
            matching.append(offset)

    assert matching, (
        f"stream doesn't match data/crumble.mem at any offset in "
        f"[-{MAX_OFFSET}, {MAX_OFFSET}]\n"
        f"  got[286:306]:      {got[286:306]}\n"
        f"  expected[286:306]: {expected[286:306]}")
    dut._log.info(f"stream matches crumble.mem at offset {matching}")


def test_sound():
    sources = [
        PROJ_PATH / "hdl" / "xilinx_single_port_ram_read_first.v",
        PROJ_PATH / "hdl" / "sound.sv",
        PROJ_PATH / "sim" / "tb_sound.sv",
    ]
    toplevel = "tb_sound"

    # No parameters= here: tb_sound.sv sets them (see its header comment).
    runner = get_runner(os.getenv("SIM", "vivado"))
    runner.build(
        sources=sources,
        hdl_toplevel=toplevel,
        always=True,
        timescale=("1ns", "1ps"),
        waves=True,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module=Path(__file__).resolve().stem,
        hdl_toplevel_lang="verilog",
        waves=True,
    )


if __name__ == "__main__":
    test_sound()
