`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// vsg_w
//   Plain-Verilog wrapper (for block-design module references) around
//   video_sig_gen. Timing parameters are exposed with the same 720p defaults.
//   Port widths are fixed (11/10 bits) to fit the default 1650x750 frame,
//   because the $clog2-based widths of video_sig_gen don't work in a BD. If you
//   change the timing parameters, make sure the widths still fit.
//
//   Clock:  pixel_clk  - 74.25 MHz pixel clock (clk_pixel from the clk wizard)
//   Reset:  rst        - active high, synchronous to pixel_clk
// ============================================================================
module vsg_w #(
    parameter ACTIVE_H_PIXELS = 1280,
    parameter H_FRONT_PORCH   = 110,
    parameter H_SYNC_WIDTH    = 40,
    parameter H_BACK_PORCH    = 220,
    parameter ACTIVE_LINES    = 720,
    parameter V_FRONT_PORCH   = 5,
    parameter V_SYNC_WIDTH    = 5,
    parameter V_BACK_PORCH    = 20,
    parameter FPS             = 60
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 pixel_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire        pixel_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire        rst,
    output wire [10:0] h_count,
    output wire [9:0]  v_count,
    output wire        h_sync,
    output wire        v_sync,
    output wire        active_draw,
    output wire        new_frame,
    output wire [5:0]  frame_count
);

    video_sig_gen #(
        .ACTIVE_H_PIXELS(ACTIVE_H_PIXELS),
        .H_FRONT_PORCH(H_FRONT_PORCH),
        .H_SYNC_WIDTH(H_SYNC_WIDTH),
        .H_BACK_PORCH(H_BACK_PORCH),
        .ACTIVE_LINES(ACTIVE_LINES),
        .V_FRONT_PORCH(V_FRONT_PORCH),
        .V_SYNC_WIDTH(V_SYNC_WIDTH),
        .V_BACK_PORCH(V_BACK_PORCH),
        .FPS(FPS)
    ) u_vsg (
        .pixel_clk(pixel_clk),
        .rst(rst),
        .h_count(h_count),
        .v_count(v_count),
        .v_sync(v_sync),
        .h_sync(h_sync),
        .active_draw(active_draw),
        .new_frame(new_frame),
        .frame_count(frame_count)
    );

endmodule

`default_nettype wire
