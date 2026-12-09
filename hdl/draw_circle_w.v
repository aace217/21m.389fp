`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// draw_circle_w
//   Plain-Verilog wrapper (for block-design module references) around
//   draw_circle. See draw_circle.sv for details. Parameters are exposed
//   with the same defaults as draw_circle, so they can be set from the
//   block design's module-reference customization. TRIG_FNAME is not
//   exposed (the `"X` stringify macro is SystemVerilog-only); change it in
//   draw_circle.sv.
//
//   i_head_angle : head angle in degrees, 0-359 (unsigned 16-bit)
//   rgb_pixel    : 24-bit RGB output (white shapes/text on black)
//
//   The drawing logic is pipelined: rgb_pixel is TOTAL_LATENCY (7) cycles
//   behind h_count/v_count. o_active_draw / o_h_sync / o_v_sync are the
//   input active_draw / h_sync / v_sync delayed by the same amount --
//   connect THOSE (not the vsg outputs) to tmds_w along with rgb_pixel.
// ============================================================================
module draw_circle_w #(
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
    input  wire        h_sync,
    input  wire        v_sync,
    input  wire        new_frame,
    input  wire [15:0] i_head_angle,
    output wire [23:0] rgb_pixel,
    output wire        o_active_draw,
    output wire        o_h_sync,
    output wire        o_v_sync
);
draw_circle #(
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
    .h_sync(h_sync),
    .v_sync(v_sync),
    .new_frame(new_frame),
    .i_head_angle(i_head_angle),
    .rgb_pixel(rgb_pixel),
    .o_active_draw(o_active_draw),
    .o_h_sync(o_h_sync),
    .o_v_sync(o_v_sync)
);
endmodule

`default_nettype wire
