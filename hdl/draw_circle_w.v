`timescale 1ns / 1ps
`default_nettype none

// Same definition as in draw_circle.sv, guarded so file order doesn't matter.
`ifndef FPATH
`ifdef SYNTHESIS
`define FPATH(X) `"X`"
`else /* ! SYNTHESIS */
`define FPATH(X) `"../data/X`"
`endif  /* ! SYNTHESIS */
`endif  /* FPATH */

// ============================================================================
// draw_circle_w
//   Plain-Verilog wrapper (for block-design module references) around
//   draw_circle. See draw_circle.sv for details. Parameters are exposed
//   with the same defaults as draw_circle, so they can be set from the
//   block design's module-reference customization.
//
//   i_head_angle : head angle in degrees, 0-359 (unsigned 16-bit)
//   rgb_pixel    : 24-bit RGB output (white shapes/text on black)
// ============================================================================
module draw_circle_w #(
    parameter TRIG_FNAME = `FPATH(trig.mem),
    parameter SOURCE_ANGLE_DEG = 90,
    parameter CX = 640, CY = 360,
    parameter CIRCLE_R = 200, CIRCLE_THICKNESS = 4,
    parameter CENTER_DOT_R = 8,
    parameter EAR_DOT_R = 8, EAR_DOT_OFFSET = 40,
    parameter HEAD_DOT_R = 10,
    parameter LINE_THICKNESS = 4,
    parameter STAR_SIZE = 28, STAR_THICKNESS = 3,
    parameter TEXT_X = 1100, TEXT_Y = 20, TEXT_SCALE = 4
) (
    input  wire        pixel_clk,
    input  wire        rst,
    input  wire [10:0] h_count,
    input  wire [9:0]  v_count,
    input  wire        active_draw,
    input  wire        new_frame,
    input  wire [15:0] i_head_angle,
    output wire [23:0] rgb_pixel
);
draw_circle #(
    .TRIG_FNAME(TRIG_FNAME),
    .SOURCE_ANGLE_DEG(SOURCE_ANGLE_DEG),
    .CX(CX), .CY(CY),
    .CIRCLE_R(CIRCLE_R), .CIRCLE_THICKNESS(CIRCLE_THICKNESS),
    .CENTER_DOT_R(CENTER_DOT_R),
    .EAR_DOT_R(EAR_DOT_R), .EAR_DOT_OFFSET(EAR_DOT_OFFSET),
    .HEAD_DOT_R(HEAD_DOT_R),
    .LINE_THICKNESS(LINE_THICKNESS),
    .STAR_SIZE(STAR_SIZE), .STAR_THICKNESS(STAR_THICKNESS),
    .TEXT_X(TEXT_X), .TEXT_Y(TEXT_Y), .TEXT_SCALE(TEXT_SCALE)
) circle (
    .pixel_clk(pixel_clk),
    .rst(rst),
    .h_count(h_count),
    .v_count(v_count),
    .active_draw(active_draw),
    .new_frame(new_frame),
    .i_head_angle(i_head_angle),
    .rgb_pixel(rgb_pixel)
);
endmodule

`default_nettype wire
