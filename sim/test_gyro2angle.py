#!/usr/bin/env python3
"""Cocotb/vicoco testbench for gyro2angle.

CLK_HZ is overridden so one integration tick is TICK_DIV clock cycles
instead of 100k; K only depends on INT_HZ and SENS_DPS, so the integration
math is the same as on hardware.

Checks: startup calibration removes the gyro offset, a constant rate
integrates at the right speed and wraps 359 -> 0 (CCW) and 0 -> 359 (CW),
the deadband suppresses small rates, and recenter zeroes the angle.
"""
import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from vicoco.runner import get_runner

CLOCK_PERIOD_NS = 10
INT_HZ = 1000
TICK_DIV = 16
CLK_HZ = INT_HZ * TICK_DIV
CAL_DELAY = 4
CAL_SAMPLES = 16
DEADBAND = 64
SENS_DPS = 0.00875

GYRO_OFFSET = 200          # zero-rate offset the "sensor" has
RATE_100DPS = round(100 / SENS_DPS)


def angle_diff(a, b):
    """Smallest signed difference a - b in degrees, handling wrap."""
    return (a - b + 180) % 360 - 180


async def reset_and_calibrate(dut, offset=GYRO_OFFSET):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, units="ns").start())
    dut.rst.value = 1
    dut.gyro_in.value = offset
    dut.accel_in.value = 0
    dut.recenter.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0

    while int(dut.cal_done.value) == 0:
        await RisingEdge(dut.clk)
    await ClockCycles(dut.clk, 5)
    assert int(dut.angle.value) == 0, "angle should be 0 after calibration"


async def spin(dut, rate_lsb, ticks):
    dut.gyro_in.value = GYRO_OFFSET + rate_lsb
    await ClockCycles(dut.clk, ticks * TICK_DIV)
    dut.gyro_in.value = GYRO_OFFSET
    await ClockCycles(dut.clk, 3 * TICK_DIV)  # flush pipeline
    return int(dut.angle.value)


@cocotb.test()
async def test_calibration_holds_still(dut):
    await reset_and_calibrate(dut)
    angle = await spin(dut, 0, 2000)
    assert angle == 0, f"angle drifted to {angle} with zero rate"


@cocotb.test()
async def test_ccw_rate_and_wrap(dut):
    await reset_and_calibrate(dut)
    # 100 dps for 1 s -> ~100 deg
    angle = await spin(dut, RATE_100DPS, 1000)
    dut._log.info(f"after 1 s at +100 dps: {angle}")
    assert abs(angle_diff(angle, 100)) <= 1, f"expected ~100, got {angle}"
    # 3 more seconds -> ~400 deg -> wraps to ~40
    angle = await spin(dut, RATE_100DPS, 3000)
    dut._log.info(f"after 4 s at +100 dps: {angle}")
    assert abs(angle_diff(angle, 40)) <= 1, f"expected ~40, got {angle}"
    assert 0 <= angle < 360


@cocotb.test()
async def test_cw_wrap_below_zero(dut):
    await reset_and_calibrate(dut)
    # -100 dps for 0.5 s -> ~-50 deg -> ~310
    angle = await spin(dut, -RATE_100DPS, 500)
    dut._log.info(f"after 0.5 s at -100 dps: {angle}")
    assert abs(angle_diff(angle, 310)) <= 1, f"expected ~310, got {angle}"


@cocotb.test()
async def test_deadband(dut):
    await reset_and_calibrate(dut)
    angle = await spin(dut, DEADBAND - 1, 5000)
    assert angle == 0, f"rate inside deadband moved angle to {angle}"
    angle = await spin(dut, -(DEADBAND - 1), 5000)
    assert angle == 0, f"rate inside deadband moved angle to {angle}"


@cocotb.test()
async def test_recenter(dut):
    await reset_and_calibrate(dut)
    angle = await spin(dut, RATE_100DPS, 500)
    assert abs(angle_diff(angle, 50)) <= 1, f"expected ~50, got {angle}"
    dut.recenter.value = 1
    await RisingEdge(dut.clk)
    dut.recenter.value = 0
    await ClockCycles(dut.clk, 3)
    assert int(dut.angle.value) == 0, "recenter did not zero the angle"


def test_gyro2angle():
    proj_path = Path(__file__).resolve().parent.parent

    sources = [proj_path / "hdl" / "gyro2angle.sv"]
    toplevel = "gyro2angle"

    # waves=False: passing `parameters=` with waves=True is a known vicoco
    # issue that produces a broken VCD/FST dump.
    runner = get_runner(os.getenv("SIM", "vivado"))
    runner.build(
        sources=sources,
        hdl_toplevel=toplevel,
        always=True,
        timescale=("1ns", "1ps"),
        parameters={
            "CLK_HZ": CLK_HZ,
            "INT_HZ": INT_HZ,
            "CAL_DELAY": CAL_DELAY,
            "CAL_SAMPLES": CAL_SAMPLES,
            "DEADBAND": DEADBAND,
        },
        waves=False,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module=Path(__file__).resolve().stem,
        hdl_toplevel_lang="verilog",
        waves=False,
    )


if __name__ == "__main__":
    test_gyro2angle()
