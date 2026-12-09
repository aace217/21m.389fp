`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// tmds_w
//   Plain-Verilog wrapper (for block-design module references) for the whole
//   HDMI TX back end: 3x tmds_encoder -> 3x tmds_serializer -> 3x OBUFDS for
//   data, plus an OBUFDS driving the pixel clock out as the TMDS clock.
//
//   Clocks (both must come from the same MMCM so they are phase aligned):
//     clk_pixel : 74.25 MHz  (720p60 pixel clock)
//     clk_5x    : 371.25 MHz (5x pixel clock, DDR serializer clock)
//   Reset:
//     rst       : active high, synchronous to clk_pixel
//
//   Video in (all on clk_pixel): red/green/blue, h_sync, v_sync, active_draw
//
//   HDMI-ready outputs (make these external in the BD, TMDS_33 in the XDC):
//     hdmi_tx_p/n[2:0] : {red, green, blue}  -> index 0 = blue, 1 = green, 2 = red
//     hdmi_clk_p/n     : differential TMDS clock
// ============================================================================
module tmds_w (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk_pixel CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire       clk_pixel,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk_5x CLK" *)
    input  wire       clk_5x,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire       rst,

    input  wire [7:0] red,
    input  wire [7:0] green,
    input  wire [7:0] blue,
    input  wire       h_sync,
    input  wire       v_sync,
    input  wire       active_draw,

    // Explicit TMDS interface mapping: without it Vivado auto-infers the
    // interface from the port names, matches only the clock pair, and raises
    // "port map to DATA_P / DATA_N is missing" critical warnings.
    (* X_INTERFACE_INFO = "digilentinc.com:interface:tmds:1.0 hdmi DATA_P" *)
    output wire [2:0] hdmi_tx_p,   // (blue, green, red)
    (* X_INTERFACE_INFO = "digilentinc.com:interface:tmds:1.0 hdmi DATA_N" *)
    output wire [2:0] hdmi_tx_n,
    (* X_INTERFACE_INFO = "digilentinc.com:interface:tmds:1.0 hdmi CLK_P" *)
    output wire       hdmi_clk_p,
    (* X_INTERFACE_INFO = "digilentinc.com:interface:tmds:1.0 hdmi CLK_N" *)
    output wire       hdmi_clk_n
);

    wire [9:0] tmds_10b [0:2];   // encoder outputs (0 = blue, 1 = green, 2 = red)
    wire [2:0] tmds_signal;      // serializer outputs

    // encoders: blue carries {v_sync, h_sync} as control, red/green get 0
    tmds_encoder tmds_red (
        .clk(clk_pixel), .rst(rst),
        .video_data(red),   .control(2'b00),
        .video_enable(active_draw), .tmds(tmds_10b[2]));

    tmds_encoder tmds_green (
        .clk(clk_pixel), .rst(rst),
        .video_data(green), .control(2'b00),
        .video_enable(active_draw), .tmds(tmds_10b[1]));

    tmds_encoder tmds_blue (
        .clk(clk_pixel), .rst(rst),
        .video_data(blue),  .control({v_sync, h_sync}),
        .video_enable(active_draw), .tmds(tmds_10b[0]));

    // serializers
    tmds_serializer red_ser (
        .clk_pixel(clk_pixel), .clk_5x(clk_5x), .rst(rst),
        .tmds_in(tmds_10b[2]), .tmds_out(tmds_signal[2]));

    tmds_serializer green_ser (
        .clk_pixel(clk_pixel), .clk_5x(clk_5x), .rst(rst),
        .tmds_in(tmds_10b[1]), .tmds_out(tmds_signal[1]));

    tmds_serializer blue_ser (
        .clk_pixel(clk_pixel), .clk_5x(clk_5x), .rst(rst),
        .tmds_in(tmds_10b[0]), .tmds_out(tmds_signal[0]));

    // differential output buffers
    OBUFDS OBUFDS_blue  (.I(tmds_signal[0]), .O(hdmi_tx_p[0]), .OB(hdmi_tx_n[0]));
    OBUFDS OBUFDS_green (.I(tmds_signal[1]), .O(hdmi_tx_p[1]), .OB(hdmi_tx_n[1]));
    OBUFDS OBUFDS_red   (.I(tmds_signal[2]), .O(hdmi_tx_p[2]), .OB(hdmi_tx_n[2]));
    OBUFDS OBUFDS_clock (.I(clk_pixel),      .O(hdmi_clk_p),   .OB(hdmi_clk_n));

endmodule

`default_nettype wire
