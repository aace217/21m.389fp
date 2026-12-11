#!/usr/bin/env python3
"""Cocotb/vicoco testbench for fir_128.

A Python reference model computes y[n] = sum_k c[k] * x[n-k] at full
precision, then rounds half-up, drops COEFF_FRAC bits and saturates to
DATA_WIDTH, the same as the hardware. A monitor coroutine collects every
data_out value seen while data_out_valid is high and checks that the valid
pulse is one cycle per accepted sample. The DUT is a serial MAC, so samples
must be spaced at least MIN_SPACING clocks apart and the output arrives
LATENCY clocks after the sample is accepted.
"""
import os
import random
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge

from vicoco.runner import get_runner

NUM_COEFFS = 128
COEFF_WIDTH = 16
DATA_WIDTH = 16
COEFF_FRAC = 15
CLOCK_PERIOD_NS = 10
LATENCY = NUM_COEFFS + 3  # clocks from accepting x[n] to data_out_valid for y[n]
MIN_SPACING = NUM_COEFFS + 3  # fewest clocks between accepted samples (accept edge to accept edge)
GAP = MIN_SPACING + 10  # default idle clocks after each sample (comfortably above the minimum)

OUT_MAX = (1 << (DATA_WIDTH - 1)) - 1
OUT_MIN = -(1 << (DATA_WIDTH - 1))
C_MAX = (1 << (COEFF_WIDTH - 1)) - 1
C_MIN = -(1 << (COEFF_WIDTH - 1))


def pack_coeffs(coeffs):
    """Pack a list of signed coefficients (index 0 first) into the integer
    value of the packed [NUM_COEFFS-1:0][COEFF_WIDTH-1:0] port."""
    mask = (1 << COEFF_WIDTH) - 1
    raw = 0
    for i, c in enumerate(coeffs):
        raw |= (c & mask) << (i * COEFF_WIDTH)
    return raw


def model(xs, coeffs):
    """Expected outputs for samples xs, one per sample starting with the
    NUM_COEFFS-th (the first sample with all taps filled)."""
    out = []
    for n in range(NUM_COEFFS - 1, len(xs)):
        acc = sum(coeffs[k] * xs[n - k] for k in range(NUM_COEFFS))
        y = (acc + (1 << (COEFF_FRAC - 1))) >> COEFF_FRAC  # floor, like >>>
        out.append(max(OUT_MIN, min(OUT_MAX, y)))
    return out


class Monitor:
    """Records data_out on every cycle data_out_valid is high, plus the
    cycle index, so tests can check values and pulse timing."""

    def __init__(self, dut):
        self.dut = dut
        self.values = []
        self.valid_cycles = []
        self.cycle = 0
        cocotb.start_soon(self._run())

    async def _run(self):
        while True:
            await RisingEdge(self.dut.clk)
            await ReadOnly()
            self.cycle += 1
            if int(self.dut.data_out_valid.value) == 1:
                self.values.append(self.dut.data_out.value.signed_integer)
                self.valid_cycles.append(self.cycle)


async def setup(dut, coeffs):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, units="ns").start())
    dut.rst.value = 1
    dut.data_in.value = 0
    dut.data_in_valid.value = 0
    dut.coeffs.value = pack_coeffs(coeffs)
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await RisingEdge(dut.clk)
    return Monitor(dut)


async def drive(dut, xs, gap=lambda: GAP):
    """Drive samples, each for one clock, with gap() idle cycles after each
    (the DUT needs MIN_SPACING - 1 of them between samples)."""
    for x in xs:
        # Drive the unsigned two's-complement pattern: vicoco formats negative
        # ints as "-<magnitude>", which is the wrong width for -2**(N-1).
        dut.data_in.value = x & ((1 << DATA_WIDTH) - 1)
        dut.data_in_valid.value = 1
        await RisingEdge(dut.clk)
        dut.data_in_valid.value = 0
        g = gap()
        if g:
            await ClockCycles(dut.clk, g)
    await ClockCycles(dut.clk, LATENCY + 3)


def random_coeffs():
    return [random.randint(C_MIN, C_MAX) for _ in range(NUM_COEFFS)]


def check_values(dut, mon, expected):
    assert len(mon.values) == len(expected), (
        f"expected {len(expected)} valid pulses, got {len(mon.values)}"
    )
    for n, (got, exp) in enumerate(zip(mon.values, expected)):
        assert got == exp, f"output {n}: got {got}, expected {exp}"


@cocotb.test()
async def test_impulse_response(dut):
    """127 zeros, then a full-scale impulse, then zeros: the outputs walk
    through the coefficients, scaled by 32767/32768."""
    coeffs = random_coeffs()
    mon = await setup(dut, coeffs)
    xs = [0] * (NUM_COEFFS - 1) + [OUT_MAX] + [0] * NUM_COEFFS
    await drive(dut, xs)
    expected = model(xs, coeffs)
    check_values(dut, mon, expected)
    dut._log.info(f"first outputs: {mon.values[:8]}")


@cocotb.test()
async def test_no_valid_while_filling(dut):
    """No valid pulse during the first NUM_COEFFS-1 samples; the first one
    arrives LATENCY clocks after the NUM_COEFFS-th sample."""
    mon = await setup(dut, random_coeffs())
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(NUM_COEFFS - 1)]
    await drive(dut, xs)
    assert mon.values == [], f"got {len(mon.values)} pulses before taps filled"
    await drive(dut, [123])
    assert len(mon.values) == 1, f"expected 1 pulse, got {len(mon.values)}"


@cocotb.test()
async def test_random_with_gaps(dut):
    """Random data with random idle cycles: every output matches the model
    and data_out_valid is a single-cycle pulse per sample."""
    coeffs = random_coeffs()
    mon = await setup(dut, coeffs)
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(NUM_COEFFS + 200)]
    await drive(dut, xs, gap=lambda: random.randint(MIN_SPACING - 1, MIN_SPACING + 20))
    check_values(dut, mon, model(xs, coeffs))
    for a, b in zip(mon.valid_cycles, mon.valid_cycles[1:]):
        assert b - a >= MIN_SPACING, f"valid pulses too close at cycles {a}, {b}"


@cocotb.test()
async def test_min_spacing_and_latency(dut):
    """Samples at the fastest legal rate (one every MIN_SPACING clocks) all
    produce correct outputs, each exactly LATENCY clocks after its accept."""
    coeffs = random_coeffs()
    mon = await setup(dut, coeffs)
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(NUM_COEFFS + 20)]
    accept_cycles = []
    for x in xs:
        dut.data_in.value = x & ((1 << DATA_WIDTH) - 1)
        dut.data_in_valid.value = 1
        await RisingEdge(dut.clk)
        accept_cycles.append(mon.cycle + 1)  # monitor counts this edge next
        dut.data_in_valid.value = 0
        await ClockCycles(dut.clk, MIN_SPACING - 1)
    await ClockCycles(dut.clk, LATENCY + 3)
    check_values(dut, mon, model(xs, coeffs))
    expect = [c + LATENCY for c in accept_cycles[NUM_COEFFS - 1:]]
    assert mon.valid_cycles == expect, (
        f"latency mismatch: first valid at {mon.valid_cycles[0]}, "
        f"expected {expect[0]}"
    )


@cocotb.test()
async def test_coeffs_latched(dut):
    """coeffs may change at any time: each sample is filtered with the
    coefficients present on the port when it was accepted."""
    cs = [random_coeffs() for _ in range(NUM_COEFFS + 20)]
    mon = await setup(dut, cs[0])
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(len(cs))]
    expected = []
    hist = []
    for n, (x, c) in enumerate(zip(xs, cs)):
        dut.coeffs.value = pack_coeffs(c)
        dut.data_in.value = x & ((1 << DATA_WIDTH) - 1)
        dut.data_in_valid.value = 1
        await RisingEdge(dut.clk)
        dut.data_in_valid.value = 0
        # scramble the port while the computation runs
        for _ in range(MIN_SPACING + 5):
            dut.coeffs.value = pack_coeffs(random_coeffs())
            await RisingEdge(dut.clk)
        hist.append(x)
        if n >= NUM_COEFFS - 1:
            acc = sum(c[k] * hist[n - k] for k in range(NUM_COEFFS))
            y = (acc + (1 << (COEFF_FRAC - 1))) >> COEFF_FRAC
            expected.append(max(OUT_MIN, min(OUT_MAX, y)))
    await ClockCycles(dut.clk, LATENCY + 3)
    check_values(dut, mon, expected)


@cocotb.test()
async def test_saturation(dut):
    """Full-scale inputs and coefficients clamp instead of wrapping."""
    coeffs = [C_MAX] * NUM_COEFFS
    mon = await setup(dut, coeffs)
    xs = [OUT_MAX] * NUM_COEFFS + [OUT_MIN] * NUM_COEFFS
    await drive(dut, xs)
    expected = model(xs, coeffs)
    check_values(dut, mon, expected)
    assert mon.values[0] == OUT_MAX
    assert mon.values[-1] == OUT_MIN


@cocotb.test()
async def test_reset_mid_stream(dut):
    """Reset clears the taps and the fill tracker; filling starts over."""
    coeffs = random_coeffs()
    mon = await setup(dut, coeffs)
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(NUM_COEFFS + 10)]
    await drive(dut, xs)
    assert len(mon.values) == 11

    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    dut.rst.value = 0
    await RisingEdge(dut.clk)
    assert int(dut.data_out_valid.value) == 0

    mon.values.clear()
    xs = [random.randint(OUT_MIN, OUT_MAX) for _ in range(NUM_COEFFS + 10)]
    await drive(dut, xs)
    check_values(dut, mon, model(xs, coeffs))


def test_fir_128():
    proj_path = Path(__file__).resolve().parent.parent

    sources = [proj_path / "hdl" / "fir_128.sv"]
    toplevel = "fir_128"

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
    test_fir_128()
