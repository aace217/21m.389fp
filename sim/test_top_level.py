#!/usr/bin/env python3
"""Cocotb/vicoco top-level testbench: sound -> fir_128 (L and R) with HRTF
coefficients from hrtf_retriever (through sim/tb_top_level.sv).

This is a plumbing/rate check, not a golden-reference comparison. With the
real 16 kHz sound and a chosen angle it checks that:

  - the retriever delivers coefficients (hrtf_loaded goes high shortly after
    the angle is applied)
  - sound's valid pulses are one clock wide and exactly 16 kHz apart
  - the FIRs stay silent until the taps are full: the first output appears
    for the 128th sound sample, a couple of clocks after it
  - from then on every sound sample yields one FIR output: one-clock-wide
    pulses, exactly 62.5 us (16 kHz) apart, left and right on the same clock
  - the FIR output data has no X/Z bits

The run is ~144 samples * 62.5 us = ~9 ms of simulated time (the FIR needs 127
samples before its first output), about 0.9M clocks.

Keep in sync with tb_top_level.sv / the module defaults: 100 MHz clock,
SR = 16 kHz, NUM_COEFFS = 128.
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
CLK_PERIOD_NS = 1_000_000_000 // CLK_HZ          # 10
SR = 16000
SAMPLE_PERIOD_NS = (CLK_HZ // SR) * CLK_PERIOD_NS   # 62500
NUM_COEFFS = 128
FIR_LATENCY_NS = (10, 40)    # sound valid rise -> FIR valid rise (nominally 20 ns)

ANGLE = 90                   # a multiple of 5 other than 0 (0 loads nothing)
EXTRA_OUTPUTS = 16           # FIR outputs to check after the first one
HRTF_LOAD_TIMEOUT_NS = 400 * CLK_PERIOD_NS


def now_ns():
    return get_sim_time(unit="ns")


class PulseLog:
    """Records every pulse of `valid`: rise time, width, and (optionally) the
    signed value of `data` just after the rise. Event-driven, so long idle
    stretches cost nothing."""

    def __init__(self, name, valid, data=None):
        self.name, self.valid, self.data = name, valid, data
        self.times, self.widths, self.values = [], [], []
        cocotb.start_soon(self._run())

    async def _run(self):
        while True:
            await RisingEdge(self.valid)
            t = now_ns()
            await Timer(1, unit="ns")              # let data settle, still inside the pulse
            if self.data is not None:
                v = self.data.value
                assert v.is_resolvable, f"{self.name}: data has X/Z bits: {v}"
                self.values.append(v.to_signed())
            await FallingEdge(self.valid)
            self.times.append(t)
            self.widths.append(now_ns() - t)


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, unit="ns").start())
    dut.i_angle.value = 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)


async def wait_rise(sig, timeout_ns, what):
    try:
        await with_timeout(RisingEdge(sig), timeout_ns, "ns")
    except TimeoutError:      # cocotb's SimTimeoutError subclasses this
        raise AssertionError(f"timed out after {timeout_ns} ns waiting for {what}")


@cocotb.test()
async def test_pipeline_output_rate(dut):
    await reset(dut)

    sound = PulseLog("sound", dut.sound_valid)
    fir_l = PulseLog("fir_l", dut.fir_l_valid, dut.fir_l_out)
    fir_r = PulseLog("fir_r", dut.fir_r_valid, dut.fir_r_out)

    # --- pick an angle; the retriever should deliver coefficients quickly ---
    assert int(dut.hrtf_loaded.value) == 0, "hrtf_loaded high before any angle was set"
    dut.i_angle.value = ANGLE
    await wait_rise(dut.hrtf_loaded, HRTF_LOAD_TIMEOUT_NS,
                    f"hrtf_loaded after setting i_angle = {ANGLE}")

    # --- run until the first FIR output plus EXTRA_OUTPUTS more ---
    await wait_rise(dut.fir_l_valid, (NUM_COEFFS + 8) * SAMPLE_PERIOD_NS,
                    f"first fir_l_valid (needs {NUM_COEFFS} sound samples)")
    for k in range(EXTRA_OUTPUTS):
        await wait_rise(dut.fir_l_valid, 3 * SAMPLE_PERIOD_NS,
                        f"fir_l_valid pulse {k + 2}")
    await Timer(3 * CLK_PERIOD_NS, unit="ns")      # let the loggers finish the last pulse

    n_out = EXTRA_OUTPUTS + 1
    assert int(dut.hrtf_loaded.value) == 1, "hrtf_loaded dropped during the run"

    # --- sound: one-clock pulses, exactly 16 kHz ---
    assert len(sound.times) >= NUM_COEFFS + n_out - 1, (
        f"only {len(sound.times)} sound samples seen")
    assert all(w == CLK_PERIOD_NS for w in sound.widths), (
        f"sound_valid pulse widths: {sorted(set(sound.widths))} ns, expected {CLK_PERIOD_NS}")
    gaps = [b - a for a, b in zip(sound.times, sound.times[1:])]
    assert all(g == SAMPLE_PERIOD_NS for g in gaps), (
        f"sound spacing not {SAMPLE_PERIOD_NS} ns: {sorted(set(gaps))}")

    # --- FIR: silent until the 128th sample, then one output per sample ---
    assert len(fir_l.times) == n_out, f"fir_l: {len(fir_l.times)} pulses, expected {n_out}"
    assert len(fir_r.times) == n_out, f"fir_r: {len(fir_r.times)} pulses, expected {n_out}"

    first = fir_l.times[0]
    n_sound_before = sum(1 for t in sound.times if t < first)
    assert n_sound_before == NUM_COEFFS, (
        f"first FIR output came after {n_sound_before} sound samples, "
        f"expected {NUM_COEFFS} (the taps are full on the {NUM_COEFFS}th)")

    for name, log in (("fir_l", fir_l), ("fir_r", fir_r)):
        assert all(w == CLK_PERIOD_NS for w in log.widths), (
            f"{name} valid pulse widths: {sorted(set(log.widths))} ns, expected {CLK_PERIOD_NS}")
        gaps = [b - a for a, b in zip(log.times, log.times[1:])]
        assert all(g == SAMPLE_PERIOD_NS for g in gaps), (
            f"{name} output spacing not {SAMPLE_PERIOD_NS} ns (16 kHz): {sorted(set(gaps))}")
        # each output follows its sound sample by the FIR latency
        for k, t in enumerate(log.times):
            lat = t - sound.times[NUM_COEFFS - 1 + k]
            assert FIR_LATENCY_NS[0] <= lat <= FIR_LATENCY_NS[1], (
                f"{name} output {k} is {lat} ns after its sound sample, "
                f"expected {FIR_LATENCY_NS}")

    assert fir_l.times == fir_r.times, "left and right valid pulses are not aligned"

    avg = (fir_l.times[-1] - fir_l.times[0]) / (n_out - 1)
    dut._log.info(f"FIR output spacing {avg:.0f} ns -> {1e9 / avg:.1f} Hz (target {SR} Hz)")
    dut._log.info(f"fir_l first outputs: {fir_l.values[:8]}")
    dut._log.info(f"fir_r first outputs: {fir_r.values[:8]}")


def test_top_level():
    sources = [
        PROJ_PATH / "hdl" / "xilinx_single_port_ram_read_first.v",
        PROJ_PATH / "hdl" / "sound.sv",
        PROJ_PATH / "hdl" / "hrtf_retriever.sv",
        PROJ_PATH / "hdl" / "fir_128.sv",
        PROJ_PATH / "sim" / "tb_top_level.sv",
    ]
    toplevel = "tb_top_level"

    # No parameters= here: all modules use their defaults (see tb_top_level.sv).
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
    test_top_level()
