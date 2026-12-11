`timescale 1ns / 1ps
`default_nettype none

// ============================================================================
// max5216_stereo_w
//   Plain-Verilog wrapper (for block-design module references) around
//   max5216_stereo. See max5216_tx.sv for the protocol details. Parameters are
//   exposed with the same defaults.
//
//   Clock:  clk  - 100 MHz system clock
//   Reset:  rst  - active high, synchronous to clk
//
//   sample_l / sample_r : signed 16-bit audio, from each ear's fir_128 data_out
//   sample_valid        : fir_128 data_out_valid (one clock, 16 kHz)
//
//   Left  Pmod : ss_n_l -> SS (pin 1), mosi_l -> MOSI (pin 2), sck_l -> SCK (pin 4)
//   Right Pmod : ss_n_r -> SS (pin 1), mosi_r -> MOSI (pin 2), sck_r -> SCK (pin 4)
//
//   busy_*    : high while a frame is being sent
//   dropped_* : one-clock pulse when sample_valid arrived during a frame
// ============================================================================
module max5216_stereo_w #(
    parameter CLK_DIV       = 5,
    parameter CS_GAP_CYCLES = 12
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET rst" *)
    input  wire               clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 rst RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_HIGH" *)
    input  wire               rst,
    input  wire signed [15:0] sample_l,
    input  wire signed [15:0] sample_r,
    input  wire               sample_valid,

    output wire               ss_n_l,
    output wire               sck_l,
    output wire               mosi_l,
    output wire               ss_n_r,
    output wire               sck_r,
    output wire               mosi_r,

    output wire               busy_l,
    output wire               busy_r,
    output wire               dropped_l,
    output wire               dropped_r
);

    max5216_stereo #(
        .CLK_DIV(CLK_DIV),
        .CS_GAP_CYCLES(CS_GAP_CYCLES)
    ) u_max5216_stereo (
        .clk(clk),
        .rst(rst),
        .sample_l(sample_l),
        .sample_r(sample_r),
        .sample_valid(sample_valid),
        .ss_n_l(ss_n_l),
        .sck_l(sck_l),
        .mosi_l(mosi_l),
        .ss_n_r(ss_n_r),
        .sck_r(sck_r),
        .mosi_r(mosi_r),
        .busy_l(busy_l),
        .busy_r(busy_r),
        .dropped_l(dropped_l),
        .dropped_r(dropped_r)
    );

endmodule

`default_nettype wire
