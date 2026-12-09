#!/usr/bin/env python3
"""Cocotb/vicoco testbench for the draw_circle top level.

Rather than instantiating vsg (whose own job isn't under test here), this
drives h_count/v_count/active_draw/new_frame directly from Python,
replaying vsg's exact timing FSM at a much smaller resolution than the
real 1280x720 HDMI signal (so a full-frame sweep -- and the 7-cycle
pipeline latency draw_circle has -- stays cheap to simulate).
draw_circle's own position/size parameters are scaled down to match via
a `parameters=` build override; per test_hrtf_retriever.py's note, that's
combined with `waves=False` rather than `waves=True`, since the two are
known not to play well together in vicoco.

Captured frames are saved as PNGs under sim_build/draw_circle_frames/ so
they can be looked at directly, and a handful of specific pixels in those
same captured frames are checked for sanity (ring, center/ear dots, the
head-angle dot+line, the source star, and that some text gets drawn).
"""
import os
import struct
import zlib
from collections import deque
from pathlib import Path

import numpy as np

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge

from vicoco.runner import get_runner

PROJ_PATH = Path(__file__).resolve().parent.parent
RENDER_DIR = PROJ_PATH / "sim_build" / "draw_circle_frames"

CLOCK_PERIOD_NS = 10
TOTAL_LATENCY = 7  # must match draw_circle's TOTAL_LATENCY localparam

# Scaled-down test "screen" timing (same shape of FSM as vsg.sv, much
# smaller numbers so a full frame sweep is cheap).
TIMING = dict(ACTIVE_H=160, H_FRONT=4, H_SYNC=4, H_BACK=4,
               ACTIVE_V=90, V_FRONT=2, V_SYNC=2, V_BACK=4)

# draw_circle parameters scaled to match the TIMING canvas above.
DUT_PARAMS = dict(
    SOURCE_ANGLE_DEG=315,
    CX=80, CY=45,
    CIRCLE_R=35, CIRCLE_THICKNESS=2,
    CENTER_DOT_R=3,
    EAR_DOT_R=2, EAR_DOT_OFFSET=10,
    HEAD_DOT_R=4,
    LINE_THICKNESS=1,
    STAR_SIZE=4, STAR_THICKNESS=1,
    TEXT_X=118, TEXT_Y=4, TEXT_SCALE=2,
)


def save_png(path, rgb):
    """Write an (H, W, 3) uint8 array as a truecolor PNG with no external
    dependencies (no Pillow in fp_venv -- just zlib/struct, both stdlib)."""
    h, w, _ = rgb.shape

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data)))

    sig = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    raw = b"".join(b"\x00" + rgb[y].tobytes() for y in range(h))
    idat = zlib.compress(raw, 9)
    with open(path, "wb") as f:
        f.write(sig)
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"IDAT", idat))
        f.write(chunk(b"IEND", b""))


class VideoDriver:
    """Replays vsg.sv's h_count/v_count/active_draw/new_frame FSM into the
    DUT every cycle, and -- accounting for draw_circle's TOTAL_LATENCY-cycle
    output delay -- accumulates completed frames of rgb_pixel into
    self.frames (list of (ACTIVE_V, ACTIVE_H, 3) uint8 arrays), appended as
    each one finishes. Also checks, every cycle, that o_active_draw /
    o_h_sync / o_v_sync are the inputs delayed by exactly TOTAL_LATENCY
    cycles (self.ctrl_mismatches counts violations)."""

    def __init__(self, dut, timing):
        self.dut = dut
        self.t = timing
        self.frames = []
        self.ctrl_mismatches = 0
        self.ctrl_checked = 0
        cocotb.start_soon(self._run())

    async def _run(self):
        t = self.t
        total_h = t["ACTIVE_H"] + t["H_FRONT"] + t["H_SYNC"] + t["H_BACK"]
        total_v = t["ACTIVE_V"] + t["V_FRONT"] + t["V_SYNC"] + t["V_BACK"]

        h = v = 0
        pending = deque()
        ctrl_pending = deque()
        frame = np.zeros((t["ACTIVE_V"], t["ACTIVE_H"], 3), dtype=np.uint8)

        while True:
            end_of_hline = h == total_h - 1
            end_of_frame = (v == total_v - 1) and end_of_hline
            active = (h < t["ACTIVE_H"]) and (v < t["ACTIVE_V"])
            new_frame = (h == t["ACTIVE_H"]) and (v == t["ACTIVE_V"] - 1)
            h_sync = t["ACTIVE_H"] + t["H_FRONT"] <= h < t["ACTIVE_H"] + t["H_FRONT"] + t["H_SYNC"]
            v_sync = t["ACTIVE_V"] + t["V_FRONT"] <= v < t["ACTIVE_V"] + t["V_FRONT"] + t["V_SYNC"]

            self.dut.h_count.value = h
            self.dut.v_count.value = v
            self.dut.active_draw.value = int(active)
            self.dut.new_frame.value = int(new_frame)
            self.dut.h_sync.value = int(h_sync)
            self.dut.v_sync.value = int(v_sync)
            pending.append((h, v, active))
            ctrl_pending.append((int(active), int(h_sync), int(v_sync)))

            await RisingEdge(self.dut.pixel_clk)

            if len(ctrl_pending) > TOTAL_LATENCY:
                expected = ctrl_pending.popleft()
                got = (int(self.dut.o_active_draw.value),
                       int(self.dut.o_h_sync.value),
                       int(self.dut.o_v_sync.value))
                self.ctrl_checked += 1
                if got != expected:
                    self.ctrl_mismatches += 1

            if len(pending) > TOTAL_LATENCY:
                ph, pv, pa = pending.popleft()
                if pa:
                    px = int(self.dut.rgb_pixel.value)
                    frame[pv, ph] = ((px >> 16) & 0xFF, (px >> 8) & 0xFF, px & 0xFF)

            if end_of_hline:
                h = 0
                if end_of_frame:
                    self.frames.append(frame.copy())
                    frame[:] = 0
                    v = 0
                else:
                    v += 1
            else:
                h += 1

    async def first_frame(self):
        """Wait for just the first completed frame (drawn with whatever
        i_head_angle has been since reset, i.e. 0 unless changed) -- half
        the cycles of render_angle's two-frame wait, for runs where that's
        all that's needed (e.g. a one-off visual render at the default
        angle)."""
        while not self.frames:
            await RisingEdge(self.dut.pixel_clk)
        return self.frames[0]

    async def render_angle(self, angle):
        """Set i_head_angle and wait for two full frames to complete (the
        first may still reflect whatever angle was latched before this
        call), returning the second -- guaranteed to have been drawn with
        `angle` throughout."""
        self.dut.i_head_angle.value = angle
        start = len(self.frames)
        while len(self.frames) < start + 2:
            await RisingEdge(self.dut.pixel_clk)
        return self.frames[start + 1]


def is_white(frame, x, y):
    return tuple(frame[y, x]) == (255, 255, 255)


def is_black(frame, x, y):
    return tuple(frame[y, x]) == (0, 0, 0)


@cocotb.test()
async def test_draw_circle_frames(dut):
    cocotb.start_soon(Clock(dut.pixel_clk, CLOCK_PERIOD_NS, units="ns").start())

    dut.rst.value = 1
    dut.i_head_angle.value = 0
    dut.h_sync.value = 0
    dut.v_sync.value = 0
    for _ in range(5):
        await RisingEdge(dut.pixel_clk)
    dut.rst.value = 0

    driver = VideoDriver(dut, TIMING)

    cx, cy, r = DUT_PARAMS["CX"], DUT_PARAMS["CY"], DUT_PARAMS["CIRCLE_R"]

    RENDER_DIR.mkdir(parents=True, exist_ok=True)

    # --- background / static geometry sanity (angle irrelevant here) ---
    # (first_frame, not render_angle: i_head_angle is already 0 from reset, and
    # fewer simulated cycles keeps the Vivado debug database under lab-bc's size limit)
    frame0 = await driver.first_frame()
    save_png(RENDER_DIR / "angle_000.png", frame0)

    assert is_black(frame0, 2, 2), "corner should be background black"
    assert is_white(frame0, cx + r, cy), "ring: rightmost point should be lit"
    assert is_white(frame0, cx, cy), "center dot should be lit"
    assert is_white(frame0, cx - DUT_PARAMS["EAR_DOT_OFFSET"], cy), "left ear dot should be lit"
    assert is_white(frame0, cx + DUT_PARAMS["EAR_DOT_OFFSET"], cy), "right ear dot should be lit"

    # static source star, independent of head angle -- replicate the same
    # coarse (Q7, scale 127) quantization as util/trig_to_mem.py and the
    # hardware's >>>7 fixed-point divide, so this lands on the exact same
    # pixel draw_circle computes (not an idealized full-precision one).
    # The star's own 6 points are fixed compile-time constants (0/60/120
    # degrees), so its *center* (always lit, all 3 axes pass through it)
    # is the only thing worth locating here.
    import math
    src_angle = DUT_PARAMS["SOURCE_ANGLE_DEG"]
    src_cos_q7 = max(-128, min(127, round(127 * math.cos(math.radians(src_angle)))))
    src_sin_q7 = max(-128, min(127, round(127 * math.sin(math.radians(src_angle)))))
    src_x = cx + ((r * src_cos_q7) >> 7)
    src_y = cy + ((r * src_sin_q7) >> 7)
    assert is_white(frame0, src_x, src_y), "source star should be lit at its static angle"

    # some text should be drawn (not checking exact glyph shapes)
    tx, ty, scale = DUT_PARAMS["TEXT_X"], DUT_PARAMS["TEXT_Y"], DUT_PARAMS["TEXT_SCALE"]
    text_region = frame0[ty:ty + 7 * scale, tx:tx + 6 * 3 * scale]
    assert (text_region == 255).any(), "angle readout should draw at least one lit pixel"

    # exact text alignment (guards against the text path and the shape path
    # drifting out of sync): at angle 0 the readout is "000", and the '0'
    # glyph's top row (font.mem row 0 = 0x0e = 01110) lights font columns
    # 1-3. So the top-left lit pixel of the readout must be exactly at
    # (tx + scale, ty), with nothing lit just above or just left of it.
    assert is_white(frame0, tx + scale, ty), "text top-left lit pixel misaligned"
    assert is_black(frame0, tx + scale, ty - 1), "text lit above its first row (misaligned)"
    assert is_black(frame0, tx + scale - 1, ty), "text lit left of its first column (misaligned)"

    # sync/enable pass-throughs must line up with the pixels exactly
    assert driver.ctrl_checked > 1000, "should have checked many cycles of o_* control signals"
    assert driver.ctrl_mismatches == 0, (
        f"o_active_draw/o_h_sync/o_v_sync were not the inputs delayed by "
        f"{TOTAL_LATENCY} cycles ({driver.ctrl_mismatches} mismatches)")

    # a radius that doesn't collide with the ear dots (+/-EAR_DOT_OFFSET=10)
    # or anything else static, so these points are only ever lit by the line
    probe_r = 15

    # --- angle 0: head dot/line point along +x (screen right) ---
    assert is_white(frame0, cx + probe_r, cy), "angle=0 line should extend along +x"
    assert is_black(frame0, cx, cy + probe_r), "angle=0 line should NOT extend along +y"

    # --- angle 90: clockwise convention -> head dot/line point along +y (down) ---
    frame90 = await driver.render_angle(90)
    save_png(RENDER_DIR / "angle_090.png", frame90)
    assert is_white(frame90, cx, cy + probe_r), "angle=90 line should extend along +y (down)"
    assert is_black(frame90, cx + probe_r, cy), "angle=90 line should NOT extend along +x"


# Real 1280x720 timing (matches vsg.sv's own defaults), paired with
# draw_circle's own default parameters (no override) -- meant for a one-off
# full-resolution visual render, not the regular (fast, scaled-down)
# regression test above. NOTE: as of this writing this one doesn't
# actually complete on lab-bc -- both a 2-frame (~2.5M cycle) and a
# 1-frame (~1.24M cycle) attempt hit "WDB FATAL ERROR: failed to add file
# block ... File too large" from Vivado's xelab/xsim, apparently from the
# `-debug wave` signal-visibility level vicoco's runner always passes
# (needed for cocotb's XSI access, independent of our own waves=False)
# building up a debug database that's too big for a run this long on the
# lab-bc worker, regardless of which of those two cycle counts. Left here
# in case that limit gets raised or vicoco adds a way around it; see
# test_draw_circle_half_res_frame below for the resolution that *does*
# work, as a stand-in proxy for checking proportions.
FULL_TIMING = dict(ACTIVE_H=1280, H_FRONT=110, H_SYNC=40, H_BACK=220,
                    ACTIVE_V=720, V_FRONT=5, V_SYNC=5, V_BACK=20)

# Half of FULL_TIMING/the true defaults, same ratios -- small enough
# (~310K cycles for one frame) to actually complete on lab-bc, while still
# showing proportions (dot/line/star size relative to the circle) the same
# way they'd look at full resolution.
HALF_TIMING = dict(ACTIVE_H=640, H_FRONT=55, H_SYNC=20, H_BACK=110,
                    ACTIVE_V=360, V_FRONT=3, V_SYNC=3, V_BACK=10)
HALF_RES_PARAMS = dict(
    SOURCE_ANGLE_DEG=90,
    CX=320, CY=180,
    CIRCLE_R=100, CIRCLE_THICKNESS=2,
    CENTER_DOT_R=4,
    EAR_DOT_R=4, EAR_DOT_OFFSET=20,
    HEAD_DOT_R=5,
    LINE_THICKNESS=2,
    STAR_SIZE=14, STAR_THICKNESS=2,
    TEXT_X=550, TEXT_Y=10, TEXT_SCALE=2,
)


@cocotb.test()
async def test_draw_circle_full_res_frame(dut):
    """Renders a single full 1280x720 frame at draw_circle's true default
    parameters, purely so it can be looked at -- not part of the regular
    (scaled-down) regression above."""
    cocotb.start_soon(Clock(dut.pixel_clk, CLOCK_PERIOD_NS, units="ns").start())

    dut.rst.value = 1
    dut.i_head_angle.value = 0
    for _ in range(5):
        await RisingEdge(dut.pixel_clk)
    dut.rst.value = 0

    driver = VideoDriver(dut, FULL_TIMING)

    RENDER_DIR.mkdir(parents=True, exist_ok=True)
    frame = await driver.first_frame()
    save_png(RENDER_DIR / "full_res_angle_000.png", frame)


@cocotb.test()
async def test_draw_circle_half_res_frame(dut):
    """Renders a single 640x360 frame at HALF_RES_PARAMS (same ratios as
    draw_circle's true 1280x720 defaults, halved) -- a stand-in for the
    full-res render above, since that one doesn't complete on lab-bc."""
    cocotb.start_soon(Clock(dut.pixel_clk, CLOCK_PERIOD_NS, units="ns").start())

    dut.rst.value = 1
    dut.i_head_angle.value = 0
    for _ in range(5):
        await RisingEdge(dut.pixel_clk)
    dut.rst.value = 0

    driver = VideoDriver(dut, HALF_TIMING)

    RENDER_DIR.mkdir(parents=True, exist_ok=True)
    frame = await driver.first_frame()
    save_png(RENDER_DIR / "half_res_angle_000.png", frame)


def test_draw_circle():
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "pipeline.sv",
        proj_path / "hdl" / "xilinx_single_port_ram_read_first.v",
        proj_path / "hdl" / "filled_dot.sv",
        proj_path / "hdl" / "ring.sv",
        proj_path / "hdl" / "star_marker.sv",
        proj_path / "hdl" / "radial_line.sv",
        proj_path / "hdl" / "digit_display.sv",
        proj_path / "hdl" / "draw_circle.sv",
    ]
    toplevel = "draw_circle"

    # waves=False here: per test_hrtf_retriever.py's note, passing
    # `parameters=` to runner.build() alongside waves=True is a known
    # vicoco issue that produces a broken/unreadable VCD/FST dump, and we
    # do need the parameter overrides (to scale the canvas down to
    # something a full-frame sweep is cheap to simulate).
    runner = get_runner(os.getenv("SIM", "vivado"))
    runner.build(
        sources=sources,
        hdl_toplevel=toplevel,
        always=True,
        timescale=("1ns", "1ps"),
        parameters=DUT_PARAMS,
        waves=False,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module=Path(__file__).resolve().stem,
        hdl_toplevel_lang="verilog",
        testcase="test_draw_circle_frames",
        waves=False,
    )


def test_draw_circle_full_res():
    """One-off: builds draw_circle at its own true default parameters (no
    override) and renders a single full 1280x720 frame to a PNG."""
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "pipeline.sv",
        proj_path / "hdl" / "xilinx_single_port_ram_read_first.v",
        proj_path / "hdl" / "filled_dot.sv",
        proj_path / "hdl" / "ring.sv",
        proj_path / "hdl" / "star_marker.sv",
        proj_path / "hdl" / "radial_line.sv",
        proj_path / "hdl" / "digit_display.sv",
        proj_path / "hdl" / "draw_circle.sv",
    ]
    toplevel = "draw_circle"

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
        testcase="test_draw_circle_full_res_frame",
        waves=False,
    )


def test_draw_circle_half_res():
    """One-off: builds draw_circle at HALF_RES_PARAMS and renders a single
    640x360 frame to a PNG -- a lighter-weight stand-in for
    test_draw_circle_full_res, which doesn't complete on lab-bc."""
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "pipeline.sv",
        proj_path / "hdl" / "xilinx_single_port_ram_read_first.v",
        proj_path / "hdl" / "filled_dot.sv",
        proj_path / "hdl" / "ring.sv",
        proj_path / "hdl" / "star_marker.sv",
        proj_path / "hdl" / "radial_line.sv",
        proj_path / "hdl" / "digit_display.sv",
        proj_path / "hdl" / "draw_circle.sv",
    ]
    toplevel = "draw_circle"

    runner = get_runner(os.getenv("SIM", "vivado"))
    runner.build(
        sources=sources,
        hdl_toplevel=toplevel,
        always=True,
        timescale=("1ns", "1ps"),
        parameters=HALF_RES_PARAMS,
        waves=False,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module=Path(__file__).resolve().stem,
        hdl_toplevel_lang="verilog",
        testcase="test_draw_circle_half_res_frame",
        waves=False,
    )


if __name__ == "__main__":
    test_draw_circle()
