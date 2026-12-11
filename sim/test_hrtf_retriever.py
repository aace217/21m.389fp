#!/usr/bin/env python3
"""Cocotb/vicoco testbench for hrtf_retriever.

For each of a handful of random angles: resets the module, drives that
angle, waits out the BRAM read latency, then checks o_hrtf_l/o_hrtf_r
coefficient-by-coefficient against the real HRTF data in util/elev0/.
"""
import os
import random
import struct
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

from vicoco.runner import get_runner

NUM_COEFFS = 128
COEFF_WIDTH = 16
COEFFS_PER_LINE = 4
CLOCK_PERIOD_NS = 10

PROJ_PATH = Path(__file__).resolve().parent.parent


def retriever_out_to_list(value, num_coeffs=NUM_COEFFS, coeff_width=COEFF_WIDTH):
    """Unpack a cocotb value read off a packed [num_coeffs-1:0][coeff_width-1:0]
    port into a list of `num_coeffs` signed (two's complement) integers,
    with index 0 first (matching coefficient index 0 of the HRTF data)."""
    raw = int(value)
    mask = (1 << coeff_width) - 1
    sign_bit = 1 << (coeff_width - 1)
    coeffs = []
    for i in range(num_coeffs):
        chunk = (raw >> (i * coeff_width)) & mask
        if chunk & sign_bit:
            chunk -= 1 << coeff_width
        coeffs.append(chunk)
    return coeffs


def expected_hrtf(angle, num_coeffs=NUM_COEFFS):
    """Ground-truth (hrtf_l, hrtf_r) coefficient lists for `angle`, read
    straight off the raw KEMAR .dat files the same way util/hrtf_to_mem.py
    reads them: directly for the front hemisphere (angle < 180), or mirrored
    across the symmetry plane (measured azimuth = 360 - angle) with L/R
    swapped for the back hemisphere. There's no measured 180 file, so angle
    exactly 180 falls back to the nearest measured angle, 175."""
    if angle < 180:
        a = angle
    else:
        a = 360 - angle
        if a == 180:
            a = 175
    path = PROJ_PATH / "util" / "elev0" / f"H0e{a:03d}a.dat"
    with open(path, "rb") as f:
        raw = f.read()
    samples = list(struct.unpack(f">{len(raw) // 2}h", raw))
    if angle < 180:
        hrtf_l, hrtf_r = samples[0::2], samples[1::2]
    else:
        hrtf_l, hrtf_r = samples[1::2], samples[0::2]
    return hrtf_l[:num_coeffs], hrtf_r[:num_coeffs]


async def check_angle(dut, angle):
    """Reset the module, drive `angle` into it, wait out the BRAM read
    latency, and assert o_hrtf_l/o_hrtf_r match the real HRTF data for
    that angle."""
    dut.rst.value = 1
    dut.i_angle.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 5)

    # angle is quantized internally in steps of 5 degrees
    dut.i_angle.value = angle
    dut._log.info(f"driving i_angle = {angle}")

    # BRAM read latency is ~2 cycles; the module also spends (NUM_COEFFS /
    # COEFFS_PER_LINE) cycles walking through the BRAM lines plus a couple
    # cycles for state transitions. Pad generously since this is just a
    # sanity check.
    latency = (NUM_COEFFS // COEFFS_PER_LINE) + 5
    await ClockCycles(dut.clk, latency + 10)

    assert_outputs_match(dut, angle)


def assert_outputs_match(dut, angle):
    """Assert the current o_hrtf_l/o_hrtf_r equal the real HRTF data for
    `angle` (which must be a multiple of 5)."""
    hrtf_l = retriever_out_to_list(dut.o_hrtf_l.value)
    hrtf_r = retriever_out_to_list(dut.o_hrtf_r.value)
    dut._log.info(f"o_hrtf_l = {hrtf_l}")
    dut._log.info(f"o_hrtf_r = {hrtf_r}")

    assert any(hrtf_l) or any(hrtf_r), (
        f"expected a nonzero HRTF output for angle={angle}, got all zeros"
    )

    expected_l, expected_r = expected_hrtf(angle)
    dut._log.info(f"expected_l = {expected_l}")
    dut._log.info(f"expected_r = {expected_r}")

    assert hrtf_l == expected_l, (
        f"o_hrtf_l mismatch for angle={angle}\n"
        f"  got:      {hrtf_l}\n"
        f"  expected: {expected_l}"
    )
    assert hrtf_r == expected_r, (
        f"o_hrtf_r mismatch for angle={angle}\n"
        f"  got:      {hrtf_r}\n"
        f"  expected: {expected_r}"
    )


@cocotb.test()
async def test_hrtf_retriever_random_angles(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, units="ns").start())

    angles = random.sample(range(0, 360, 5), 5)
    for angle in angles:
        await check_angle(dut, angle)


LOAD_CYCLES = (NUM_COEFFS // COEFFS_PER_LINE) + 5 + 10   # same padding as check_angle


async def reset_at_zero(dut):
    """Start the clock, reset, and leave i_angle at 0 (which loads nothing)."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, units="ns").start())
    dut.rst.value = 1
    dut.i_angle.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 5)


@cocotb.test()
async def test_hrtf_retriever_angle_change(dut):
    """Angle changes while the module is idle (no reset in between): each new
    angle must replace the coefficients, including a jump back to a previous
    angle and a change of a single 5-degree step."""
    await reset_at_zero(dut)
    for angle in [30, 200, 95, 100, 30, 355, 180, 5]:
        dut.i_angle.value = angle
        await ClockCycles(dut.clk, LOAD_CYCLES + 10)
        assert_outputs_match(dut, angle)


@cocotb.test()
async def test_hrtf_retriever_angle_change_mid_load(dut):
    """The angle changes while a load is still in flight (head tracking can do
    this at any time): the module must end up with the coefficients for the
    LAST angle, not the one it was busy loading and not stale ones."""
    await reset_at_zero(dut)
    for first, second in [(30, 200), (200, 95), (95, 355)]:
        dut.i_angle.value = first
        await ClockCycles(dut.clk, 20)           # well inside the ~37-cycle load
        dut.i_angle.value = second
        await ClockCycles(dut.clk, 2 * LOAD_CYCLES + 20)
        assert_outputs_match(dut, second)


def test_hrtf_retriever():
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "xilinx_single_port_ram_read_first.v",
        proj_path / "hdl" / "hrtf_retriever.sv",
    ]
    toplevel = "hrtf_retriever"

    # No parameter overrides for HRTF_L_FNAME/HRTF_R_FNAME: the module's own
    # defaults (`FPATH(hrtf_l.mem)/`FPATH(hrtf_r.mem)) already resolve
    # correctly relative to the build dir, and passing `parameters=` to
    # runner.build() alongside waves=True is a known vicoco issue that
    # produces a broken/unreadable VCD/FST dump.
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
    test_hrtf_retriever()
