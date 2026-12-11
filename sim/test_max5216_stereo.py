#!/usr/bin/env python3
"""Cocotb/vicoco testbench for max5216_stereo (through the max5216_stereo_w.v wrapper).

A behavioral MAX5216 model decodes each channel's SS / SCK / MOSI wires from a
log of every edge (with sim time) and checks them against the MAX5214/MAX5216
datasheet (pp. 3-4, 12-14):

  - 24 SCLK falling edges per frame, DIN sampled on the falling edge, MSB first
  - word = {2'b01 write-through, 16 data bits, 6 don't-cares}; the DAC code is
    unsigned, so the signed FIR sample must arrive with its sign bit flipped
  - tCSS0 >= 8 ns (CS fall -> first SCLK fall), tCH/tCL >= 8 ns, fSCLK <= 50 MHz
  - tDS >= 5 ns / tDH >= 4.5 ns around each sampling edge
  - tCSH1 >= 0 (CS rise after the 24th fall), tCSA <= 12 ns
  - tCSF >= 100 ns (last SCLK fall -> next CS fall), tCSPW >= 20 ns (CS high)
  - no SCLK activity while CS is high

Tests:
  test_idle_after_reset       CS high, SCLK low, nothing sent without a sample
  test_codes                  edge-case samples -> expected DAC codes, L and R
  test_channels_independent   different values on L and R don't cross over
  test_16khz_stream           12 samples at the real 16 kHz rate
  test_drop_when_busy         a sample arriving mid-frame is dropped, not mixed in
  test_back_to_back           next sample as soon as busy drops: gap timing holds
  test_reset_mid_frame        reset aborts the frame (CS high before bit 24)

Keep CLK_HZ in sync with the design's assumptions (100 MHz system clock).
"""
import math
import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
from cocotb.utils import get_sim_time

from vicoco.runner import get_runner

PROJ_PATH = Path(__file__).resolve().parent.parent

CLK_HZ = 100_000_000
CLK_PERIOD_NS = 1_000_000_000 // CLK_HZ
SAMPLE_PERIOD_CYCLES = CLK_HZ // 16000          # 6250

CLK_DIV = 5                                     # design default
FRAME_CYCLES = 24 * 2 * CLK_DIV + 1 + 12        # 253
SETTLE_CYCLES = FRAME_CYCLES + 20               # time to let a frame finish

# datasheet limits (ns)
T_CSS0, T_CH, T_CL, T_CSF, T_CSPW = 8, 8, 8, 100, 20
T_DS, T_DH, T_CSA_MAX, F_SCLK_MAX_MHZ = 5, 4.5, 12, 50

CHANNELS = ("l", "r")


def code(sample):
    """Expected 24-bit word for a signed 16-bit sample."""
    return (0b01 << 22) | (((sample & 0xFFFF) ^ 0x8000) << 6)


def now_ns():
    return get_sim_time(units="ns")


# ---------------------------------------------------------------------------
# Edge logging / DAC model
# ---------------------------------------------------------------------------
class Channel:
    """Logs every edge of one channel's SS / SCK / MOSI with its time."""

    def __init__(self, dut, ch):
        self.ss = getattr(dut, f"ss_n_{ch}")
        self.sck = getattr(dut, f"sck_{ch}")
        self.mosi = getattr(dut, f"mosi_{ch}")
        self.dropped_ch = getattr(dut, f"dropped_{ch}")
        self.events = []       # (t_ns, name, value)
        self.dropped = 0
        self.init = (int(self.ss.value), int(self.sck.value), int(self.mosi.value))
        for name, sig in (("ss", self.ss), ("sck", self.sck), ("mosi", self.mosi)):
            cocotb.start_soon(self._watch(name, sig, RisingEdge, 1))
            cocotb.start_soon(self._watch(name, sig, FallingEdge, 0))
        cocotb.start_soon(self._count_dropped())

    async def _watch(self, name, sig, edge, val):
        while True:
            await edge(sig)
            self.events.append((now_ns(), name, val))

    async def _count_dropped(self):
        while True:
            await RisingEdge(self.dropped_ch)
            self.dropped += 1

    def frames(self):
        """Decode the log into frames and list protocol violations outside
        frames. Returns (frames, glitches)."""
        ss, sck, mosi = self.init
        frames, glitches, cur = [], [], None
        for t, name, val in sorted(self.events, key=lambda e: e[0]):
            if name == "ss":
                ss = val
                if val == 0:
                    cur = dict(cs_fall=t, cs_rise=None, falls=[], rises=[],
                               bits=[], mosi_chg=[])
                elif cur is not None:
                    cur["cs_rise"] = t
                    frames.append(cur)
                    cur = None
            elif name == "sck":
                sck = val
                if cur is None:
                    glitches.append(f"SCLK edge at {t} ns while CS is high")
                elif val == 1:
                    cur["rises"].append(t)
                else:
                    cur["falls"].append(t)
                    cur["bits"].append(mosi)
            else:
                mosi = val
                if cur is not None:
                    cur["mosi_chg"].append(t)
        if cur is not None:
            glitches.append("frame still open (CS low) at end of log")
        return frames, glitches

    @staticmethod
    def word(frame):
        w = 0
        for b in frame["bits"]:
            w = (w << 1) | b
        return w


def check_timing(ch_name, frames, glitches, complete=True):
    """Datasheet timing checks on decoded frames."""
    assert not glitches, f"[{ch_name}] {glitches}"
    prev = None
    for i, f in enumerate(frames):
        tag = f"[{ch_name}] frame {i}"
        if complete:
            assert len(f["falls"]) == 24, (
                f"{tag}: {len(f['falls'])} SCLK falling edges, expected 24")
        assert f["cs_rise"] is not None
        if f["falls"]:
            assert f["falls"][0] - f["cs_fall"] >= T_CSS0, (
                f"{tag}: tCSS0 {f['falls'][0] - f['cs_fall']} ns < {T_CSS0}")
            last_fall = f["falls"][-1]
            # CS may only rise after the last SCLK fall, and within tCSA of it
            if complete:
                assert 0 <= f["cs_rise"] - last_fall <= T_CSA_MAX, (
                    f"{tag}: CS rises {f['cs_rise'] - last_fall} ns after the last "
                    f"SCLK fall, expected 0..{T_CSA_MAX}")
        # pulse widths and period
        for r, fl in zip(f["rises"], f["falls"]):
            assert fl - r >= T_CH, f"{tag}: SCLK high {fl - r} ns < {T_CH}"
        for fl, r in zip(f["falls"], f["rises"][1:]):
            assert r - fl >= T_CL, f"{tag}: SCLK low {r - fl} ns < {T_CL}"
        for a, b in zip(f["falls"], f["falls"][1:]):
            assert b - a >= 1000 / F_SCLK_MAX_MHZ, (
                f"{tag}: SCLK period {b - a} ns exceeds {F_SCLK_MAX_MHZ} MHz")
        # DIN setup / hold around every sampling edge
        for fl in f["falls"]:
            for m in f["mosi_chg"]:
                assert not (fl - T_DS < m < fl + T_DH), (
                    f"{tag}: DIN changed at {m} ns, sampling edge at {fl} ns "
                    f"(needs {T_DS} ns setup / {T_DH} ns hold)")
        if prev is not None:
            assert f["cs_fall"] - prev["falls"][-1] >= T_CSF, (
                f"{tag}: tCSF {f['cs_fall'] - prev['falls'][-1]} ns < {T_CSF}")
            assert f["cs_fall"] - prev["cs_rise"] >= T_CSPW, (
                f"{tag}: CS high {f['cs_fall'] - prev['cs_rise']} ns < {T_CSPW}")
        prev = f


def check_words(ch_name, frames, expected_samples):
    assert len(frames) == len(expected_samples), (
        f"[{ch_name}] {len(frames)} frames, expected {len(expected_samples)}")
    for i, (f, s) in enumerate(zip(frames, expected_samples)):
        got, exp = Channel.word(f), code(s)
        assert got == exp, (
            f"[{ch_name}] frame {i}: sample {s}: got word 0x{got:06X} "
            f"(ctrl {got >> 22:02b}, data 0x{(got >> 6) & 0xFFFF:04X}), "
            f"expected 0x{exp:06X} (data 0x{(exp >> 6) & 0xFFFF:04X})")


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_PERIOD_NS, units="ns").start())
    dut.sample_l.value = 0
    dut.sample_r.value = 0
    dut.sample_valid.value = 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)


async def send(dut, l, r):
    """One-clock sample_valid pulse with the given signed samples. Returns the
    time (ns) of the clock edge on which the DUT sees the pulse."""
    await RisingEdge(dut.clk)
    dut.sample_l.value = l & 0xFFFF
    dut.sample_r.value = r & 0xFFFF
    dut.sample_valid.value = 1
    await RisingEdge(dut.clk)
    t = now_ns()
    dut.sample_valid.value = 0
    return t


def start_channels(dut):
    return {c: Channel(dut, c) for c in CHANNELS}


def verify(chs, exp_l, exp_r, expect_dropped=0):
    for name, exp in (("l", exp_l), ("r", exp_r)):
        frames, glitches = chs[name].frames()
        check_timing(name, frames, glitches)
        check_words(name, frames, exp)
        assert chs[name].dropped == expect_dropped, (
            f"[{name}] dropped pulsed {chs[name].dropped} times, "
            f"expected {expect_dropped}")


# ---------------------------------------------------------------------------
# Tests
# ---------------------------------------------------------------------------
@cocotb.test()
async def test_idle_after_reset(dut):
    await reset(dut)
    chs = start_channels(dut)
    await ClockCycles(dut.clk, 300)
    for c in CHANNELS:
        assert int(chs[c].ss.value) == 1, f"[{c}] CS not high when idle"
        assert int(chs[c].sck.value) == 0, f"[{c}] SCLK not low when idle"
        assert chs[c].events == [], f"[{c}] activity without a sample: {chs[c].events}"
    assert int(dut.busy_l.value) == 0 and int(dut.busy_r.value) == 0


@cocotb.test()
async def test_codes(dut):
    await reset(dut)
    chs = start_channels(dut)
    vals = [0, 1, -1, 0x7FFF, -0x8000, 0x1234, -0x1234, 0x5A5A, -0x5A5B]
    for v in vals:
        await send(dut, v, v)
        await ClockCycles(dut.clk, SETTLE_CYCLES)
    verify(chs, vals, vals)
    # mid-scale sanity: digital silence must be code 0x8000
    f0, _ = chs["l"].frames()
    assert (Channel.word(f0[0]) >> 6) & 0xFFFF == 0x8000


@cocotb.test()
async def test_channels_independent(dut):
    await reset(dut)
    chs = start_channels(dut)
    pairs = [(1000, -1000), (-32768, 32767), (0, 12345), (-7, 0), (0x7FFF, 0x7FFF)]
    for l, r in pairs:
        await send(dut, l, r)
        await ClockCycles(dut.clk, SETTLE_CYCLES)
    verify(chs, [p[0] for p in pairs], [p[1] for p in pairs])


@cocotb.test()
async def test_16khz_stream(dut):
    await reset(dut)
    chs = start_channels(dut)
    n = 12
    left = [int(20000 * math.sin(2 * math.pi * k / 7)) for k in range(n)]
    right = [int(20000 * math.cos(2 * math.pi * k / 5)) for k in range(n)]
    t_valid = []
    for k in range(n):
        t_valid.append(await send(dut, left[k], right[k]))
        await ClockCycles(dut.clk, SAMPLE_PERIOD_CYCLES - 2)
    await ClockCycles(dut.clk, 20)
    verify(chs, left, right)
    for c in CHANNELS:
        frames, _ = chs[c].frames()
        for k, f in enumerate(frames):
            lat = f["cs_fall"] - t_valid[k]
            assert 0 <= lat <= 5 * CLK_PERIOD_NS, (
                f"[{c}] frame {k} starts {lat} ns after sample_valid")
            if k:
                gap = f["cs_fall"] - frames[k - 1]["cs_fall"]
                assert abs(gap - SAMPLE_PERIOD_CYCLES * CLK_PERIOD_NS) <= CLK_PERIOD_NS, (
                    f"[{c}] frame spacing {gap} ns, expected 62500 ns")


@cocotb.test()
async def test_drop_when_busy(dut):
    await reset(dut)
    chs = start_channels(dut)
    await send(dut, 0x1111, -0x2222)
    await ClockCycles(dut.clk, 20)              # mid-frame
    assert int(dut.busy_l.value) == 1 and int(dut.busy_r.value) == 1
    await send(dut, 0x3333, 0x4444)             # must be dropped
    await ClockCycles(dut.clk, SETTLE_CYCLES)
    verify(chs, [0x1111], [-0x2222], expect_dropped=1)
    # and the DUT recovers: the next sample goes through
    await send(dut, 0x0F0F, -0x0F0F)
    await ClockCycles(dut.clk, SETTLE_CYCLES)
    verify(chs, [0x1111, 0x0F0F], [-0x2222, -0x0F0F], expect_dropped=1)


@cocotb.test()
async def test_back_to_back(dut):
    await reset(dut)
    chs = start_channels(dut)
    exp_l, exp_r = [], []
    for k in range(4):
        l, r = 0x2000 * (k + 1) - 5000, -0x1000 * (k + 1)
        await send(dut, l, r)
        exp_l.append(l)
        exp_r.append(r)
        await ClockCycles(dut.clk, 3)
        assert int(dut.busy_l.value) == 1, "busy did not rise after sample_valid"
        await FallingEdge(dut.busy_l)           # earliest the DUT accepts another
    await ClockCycles(dut.clk, SETTLE_CYCLES)
    verify(chs, exp_l, exp_r, expect_dropped=0)


@cocotb.test()
async def test_reset_mid_frame(dut):
    await reset(dut)
    chs = start_channels(dut)
    await send(dut, 0x4000, -0x4000)
    await ClockCycles(dut.clk, 60)              # well inside the frame
    assert int(chs["l"].ss.value) == 0
    dut.rst.value = 1
    await ClockCycles(dut.clk, 3)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 5)
    for c in CHANNELS:
        assert int(chs[c].ss.value) == 1, f"[{c}] CS still low after reset"
        assert int(chs[c].sck.value) == 0, f"[{c}] SCLK still high after reset"
    await ClockCycles(dut.clk, 50)
    await send(dut, 0x0123, -0x0456)
    await ClockCycles(dut.clk, SETTLE_CYCLES)
    for name, s in (("l", 0x0123), ("r", -0x0456)):
        frames, glitches = chs[name].frames()
        assert not glitches, f"[{name}] {glitches}"
        assert len(frames) == 2, f"[{name}] expected aborted + new frame, got {len(frames)}"
        assert len(frames[0]["falls"]) < 24, (
            f"[{name}] aborted frame still sent {len(frames[0]['falls'])} bits")
        check_timing(name, frames[1:], [], complete=True)
        check_words(name, frames[1:], [s])


def test_max5216_stereo():
    sources = [
        PROJ_PATH / "hdl" / "max5216_tx.sv",
        PROJ_PATH / "hdl" / "max5216_stereo.sv",
        PROJ_PATH / "hdl" / "max5216_stereo_w.v",
    ]
    toplevel = "max5216_stereo_w"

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
    test_max5216_stereo()
